package ai.goalong.companion.ui

import ai.goalong.companion.BuildConfig
import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.DayPlan
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.ListToday
import ai.goalong.companion.data.MacStatus
import ai.goalong.companion.data.PairLink
import ai.goalong.companion.data.PairLinks
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.Today
import ai.goalong.companion.work.UsageAccess
import ai.goalong.companion.work.UsageUploadWorker
import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class Tab { TODAY, LIMITS, PLAN, SETTINGS }

data class RequestDialog(
    val list: ListToday,
    val kind: RequestKind,
    val busy: Boolean = false,
    val error: String? = null,
    val retryAtMillis: Long? = null,
)

data class UiState(
    val pairing: Pairing? = null,
    val tab: Tab = Tab.TODAY,
    val pendingLink: PairLink? = null,
    val pairBusy: Boolean = false,
    val pairError: String? = null,
    val status: MacStatus? = null,
    val today: Today? = null,
    val blockLists: List<BlockList> = emptyList(),
    val plan: DayPlan? = null,
    val planLoaded: Boolean = false,
    val refreshing: Boolean = false,
    val error: String? = null,
    val revoked: Boolean = false,
    val lastRefreshMillis: Long? = null,
    val usageEnabled: Boolean = true,
    val usageAccess: Boolean = false,
    val lastUploadMillis: Long = 0,
    val lastUploadError: String? = null,
    val uploadBusy: Boolean = false,
    val dialog: RequestDialog? = null,
    val message: String? = null,
)

class AppViewModel(app: Application) : AndroidViewModel(app) {
    private val store = PairingStore(app)
    private val _state = MutableStateFlow(UiState(pairing = store.load(), revoked = store.revoked))
    val state: StateFlow<UiState> = _state.asStateFlow()

    init { readLocal() }

    private fun api(p: Pairing) = GoalongApi(p.host, p.port, p.token)

    fun onResume() {
        readLocal()
        if (_state.value.pairing == null) return
        refresh()
        // Accès à l'usage tout juste donné, ou dernier envoi ancien : envoyer sans attendre les 15 min.
        val s = _state.value
        if (s.usageEnabled && s.usageAccess && System.currentTimeMillis() - s.lastUploadMillis > 5 * 60_000L) {
            UsageUploadWorker.runSoon(getApplication())
        }
    }

    private fun readLocal() = _state.update {
        it.copy(
            usageEnabled = store.usageEnabled,
            usageAccess = UsageAccess.granted(getApplication()),
            lastUploadMillis = store.lastUploadMillis,
            lastUploadError = store.lastUploadError,
            revoked = store.revoked,
        )
    }

    fun selectTab(tab: Tab) = _state.update { it.copy(tab = tab) }
    fun consumeMessage() = _state.update { it.copy(message = null) }

    // ---------- Relier ----------
    fun onLink(raw: String) {
        val link = PairLinks.parse(raw, allowDevHosts = BuildConfig.DEBUG)
        _state.update {
            if (link == null) it.copy(pairError = "Ce QR code n'est pas un lien Goalong valide (il faut l'adresse Tailscale du Mac).")
            else it.copy(pendingLink = link, pairError = null)
        }
    }

    fun onScanError(detail: String?) = _state.update {
        it.copy(pairError = "Le scanner n'a pas pu s'ouvrir. Tape l'adresse et le code à la main." + (detail?.let { d -> " ($d)" } ?: ""))
    }

    fun onPasteMissing() = _state.update {
        it.copy(pairError = "Aucun lien Goalong copié. Copie le lien affiché sous le QR sur le Mac, ou tape l'adresse et le code.")
    }

    fun cancelLink() = _state.update { it.copy(pendingLink = null, pairError = null) }

    fun manualPair(address: String, code: String) {
        PairLinks.manual(address, code, allowDevHosts = BuildConfig.DEBUG).fold(
            onSuccess = { confirmPair(it) },
            onFailure = { e -> _state.update { it.copy(pairError = e.message) } },
        )
    }

    fun confirmPair(link: PairLink) {
        if (_state.value.pairBusy) return
        _state.update { it.copy(pairBusy = true, pairError = null) }
        viewModelScope.launch {
            try {
                val result = withContext(Dispatchers.IO) {
                    GoalongApi(link.host, link.port).pair(link.code, store.deviceId, store.deviceName, BuildConfig.VERSION_NAME)
                }
                val pairing = Pairing(
                    host = link.host,
                    port = link.port,
                    token = result.deviceToken,
                    macId = result.macId,
                    macName = result.macName,
                    goalongVersion = result.goalongVersion,
                    pairedAtMillis = System.currentTimeMillis(),
                )
                withContext(Dispatchers.IO) { store.save(pairing) }
                _state.update {
                    UiState(pairing = pairing, message = "Relié à « " + result.macName + " ».")
                }
                readLocal()
                if (store.usageEnabled) {
                    UsageUploadWorker.schedule(getApplication())
                    UsageUploadWorker.runSoon(getApplication())
                }
                refresh()
            } catch (e: GoalongApiException) {
                val text = when (e.code) {
                    "notPaired" -> e.message + (e.remainingAttempts?.let { " Essais restants : $it." } ?: " Crée un nouveau code sur le Mac si besoin.")
                    "notFound", "badRequest" -> "Code refusé : il est faux ou a expiré (10 min). Crée un nouveau code sur le Mac."
                    else -> e.message
                }
                _state.update { it.copy(pairBusy = false, pairError = text) }
            }
        }
    }

    // ---------- Données ----------
    fun refresh() {
        val pairing = _state.value.pairing ?: return
        if (_state.value.refreshing) return
        _state.update { it.copy(refreshing = true) }
        viewModelScope.launch {
            try {
                val api = api(pairing)
                val loaded = withContext(Dispatchers.IO) {
                    val status = api.status()
                    val day = GoalongApi.macDay(status)
                    coroutineScope {
                        val today = async { api.today(day) }
                        val lists = async { runCatching { api.blockLists() }.getOrNull() }
                        val plan = async { runCatching { api.plan(day) } }
                        Loaded(status, today.await(), lists.await(), plan.await())
                    }
                }
                if (store.revoked) store.revoked = false
                _state.update {
                    it.copy(
                        refreshing = false,
                        error = null,
                        revoked = false,
                        status = loaded.status,
                        today = loaded.today,
                        blockLists = loaded.lists ?: it.blockLists,
                        plan = loaded.plan.getOrNull() ?: if (loaded.plan.isSuccess) null else it.plan,
                        planLoaded = loaded.plan.isSuccess || it.planLoaded,
                        lastRefreshMillis = System.currentTimeMillis(),
                    )
                }
            } catch (e: GoalongApiException) {
                val revoked = e.code == "unauthorized"
                if (revoked) store.revoked = true
                _state.update { it.copy(refreshing = false, error = e.message, revoked = revoked || it.revoked) }
            }
        }
    }

    private data class Loaded(val status: MacStatus, val today: Today, val lists: List<BlockList>?, val plan: Result<DayPlan?>)

    // ---------- Pause / Arrêter cette fois ----------
    fun openRequest(list: ListToday, kind: RequestKind) = _state.update { it.copy(dialog = RequestDialog(list, kind)) }
    fun dismissRequest() = _state.update { it.copy(dialog = null) }

    fun submitRequest(password: String) {
        val pairing = _state.value.pairing ?: return
        val dialog = _state.value.dialog ?: return
        if (dialog.busy || password.isEmpty()) return
        _state.update { it.copy(dialog = dialog.copy(busy = true, error = null)) }
        viewModelScope.launch {
            try {
                val result = withContext(Dispatchers.IO) { api(pairing).request(dialog.kind, dialog.list.id, password) }
                val until = Format.clock(result.pausedUntil)
                val text = when (dialog.kind) {
                    RequestKind.STOP_ONCE -> "« " + dialog.list.name + " » est levée pour cette fois."
                    else -> "« " + dialog.list.name + " » en pause" + (until?.let { " jusqu'à $it" } ?: "") + "."
                }
                _state.update { it.copy(dialog = null, message = text) }
                refresh()
            } catch (e: GoalongApiException) {
                if (e.code == "unauthorized") store.revoked = true
                val retryAt = e.retryAfterSeconds?.takeIf { it > 0 }?.let { System.currentTimeMillis() + it * 1000L }
                val text = when {
                    e.code == "wrongPassword" && e.remainingAttempts != null && !e.message.contains("essai") ->
                        e.message + " Essais restants : " + e.remainingAttempts + "."
                    else -> e.message
                }
                _state.update {
                    it.copy(
                        dialog = it.dialog?.copy(busy = false, error = text, retryAtMillis = retryAt),
                        revoked = it.revoked || e.code == "unauthorized",
                    )
                }
            }
        }
    }

    // ---------- Réglages ----------
    fun unpair() {
        UsageUploadWorker.cancel(getApplication())
        store.clear()
        _state.value = UiState(message = "Liaison retirée de ce téléphone.")
        readLocal()
    }

    fun setUsageEnabled(enabled: Boolean) {
        store.usageEnabled = enabled
        if (enabled && _state.value.pairing != null) {
            UsageUploadWorker.schedule(getApplication())
            UsageUploadWorker.runSoon(getApplication())
        } else {
            UsageUploadWorker.cancel(getApplication())
        }
        readLocal()
    }

    fun sendUsageNow() {
        if (_state.value.uploadBusy) return
        _state.update { it.copy(uploadBusy = true) }
        viewModelScope.launch {
            val error = withContext(Dispatchers.IO) { UsageUploadWorker.upload(getApplication()) }
            readLocal()
            _state.update { it.copy(uploadBusy = false, message = error ?: "Usage du téléphone envoyé au Mac.") }
        }
    }
}
