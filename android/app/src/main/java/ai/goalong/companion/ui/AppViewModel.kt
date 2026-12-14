package ai.goalong.companion.ui

import ai.goalong.companion.BuildConfig
import ai.goalong.companion.block.BlockService
import ai.goalong.companion.block.GuardEnv
import ai.goalong.companion.block.GuardRefresh
import ai.goalong.companion.block.GuardStore
import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.ChangeRequest
import ai.goalong.companion.data.ChangeStatus
import ai.goalong.companion.data.DayPlan
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.ListToday
import ai.goalong.companion.data.MacStatus
import ai.goalong.companion.data.PairLink
import ai.goalong.companion.data.PairLinks
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.StoredChange
import ai.goalong.companion.data.Today
import ai.goalong.companion.data.UsageReportBuilder
import ai.goalong.companion.data.forApp
import ai.goalong.companion.work.UploadOutcome
import ai.goalong.companion.work.UsageAccess
import ai.goalong.companion.work.UsageUploadWorker
import ai.goalong.companion.work.GoalongNotifier
import ai.goalong.companion.work.NoticeRefresh
import ai.goalong.companion.work.NoticeStore
import ai.goalong.companion.widget.TodayWidget
import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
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
    /** Le plan seul n’a pas pu être lu (le reste oui) : message à montrer dans « À faire ». */
    val planError: String? = null,
    val refreshing: Boolean = false,
    val error: String? = null,
    /** Code de la dernière erreur de lecture : « unreachable », « vpnOff », « disabled », « throttled »… */
    val errorCode: String? = null,
    /** Après un 429 : pas de nouvel essai avant cette heure. */
    val errorRetryAtMillis: Long? = null,
    val revoked: Boolean = false,
    val lastRefreshMillis: Long? = null,
    val usageEnabled: Boolean = true,
    val usageAccess: Boolean = false,
    val lastUploadMillis: Long = 0,
    val lastUploadError: String? = null,
    val uploadBusy: Boolean = false,
    val dialog: RequestDialog? = null,
    /** Après « trop d’essais » (429) sur une pause : aucun nouvel essai avant cette heure, pour toutes les listes. */
    val requestRetryAtMillis: Long? = null,
    val message: String? = null,
    /** Écran « Demander une modification » ouvert pour une liste. */
    val change: ChangeScreen? = null,
    /** Dernière demande de modification : en attente sur le Mac, ou finie et pas encore écartée. */
    val ticket: ChangeTicket? = null,
    /** Après un 429 sur une demande de modification : le Mac ne rouvre pas de fenêtre avant cette heure. */
    val changeRetryAtMillis: Long? = null,
    /** Avis « 5 min avant une plage ». */
    val rangeNotices: Boolean = true,
    /** Avis « quota presque épuisé ». */
    val quotaNotices: Boolean = true,
    /** Android affiche les avis de Goalong (permission Android 13+ donnée, avis non coupés). */
    val notificationsAllowed: Boolean = true,
    /** « Plus tard » touché sur la carte « Être prévenu ? » d’Aujourd’hui. */
    val noticePromptDismissed: Boolean = false,
    /** Réglage « Bloquer sur ce téléphone » (coupé par défaut). */
    val guardEnabled: Boolean = false,
    /** Le service d’accessibilité de Goalong est allumé dans les Réglages Android. */
    val guardService: Boolean = false,
    /** Folio est l’écran d’accueil : il applique déjà les limites, Goalong ne bloque pas en plus. */
    val folioActive: Boolean = false,
) {
    /** Un avis est voulu mais Android ne l’affichera pas. */
    val noticesBlocked: Boolean get() = (rangeNotices || quotaNotices) && !notificationsAllowed
    /** La dernière lecture a échoué : ce qui est affiché date de la lecture d’avant. */
    val stale: Boolean get() = error != null && !revoked && today != null
}

class AppViewModel @JvmOverloads constructor(
    app: Application,
    private val store: PairingStore = PairingStore(app),
    private val gate: LinkGate = LinkGate.forApp(app),
    /** Demande en attente : son état est relu à ce rythme (contrat : toutes les 2 à 5 s). */
    private val changePollMillis: Long = 3_000,
) : AndroidViewModel(app) {
    private val notices = NoticeStore(app)
    private val guard = GuardStore(app)
    private val _state = MutableStateFlow(
        UiState(
            pairing = store.load(),
            revoked = store.revoked,
            // Demande laissée en attente quand l’app a été fermée : son suivi reprend à l’ouverture.
            ticket = store.pendingChange?.let {
                ChangeTicket(it.listId, it.listName, it.summary, it.requestId, ChangeStatus.PENDING, it.deadlineMillis, askedOnMac = true)
            },
        ),
    )
    val state: StateFlow<UiState> = _state.asStateFlow()

    init { readLocal() }

    private var refreshAgain = false

    private fun api(p: Pairing) = GoalongApi(p.host, p.port, p.token, gate, tls = p.tls)

    fun onResume() {
        readLocal()
        if (_state.value.pairing == null) return
        refresh()
        if (_state.value.ticket?.pending == true) followChange(now = true)
        // Accès à l’usage tout juste donné, ou dernier envoi ancien : envoyer sans attendre les 15 min.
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
            requestRetryAtMillis = requestWait(),
            rangeNotices = notices.rangeEnabled,
            quotaNotices = notices.quotaEnabled,
            notificationsAllowed = GoalongNotifier.allowed(getApplication()),
            noticePromptDismissed = notices.promptDismissed,
            guardEnabled = guard.enabled,
            guardService = GuardEnv.serviceEnabled(getApplication()),
            folioActive = GuardEnv.folioActive(getApplication()),
        )
    }

    /** Heure du prochain essai permis après un 429 de /v1/requests, ou null si rien n’est à attendre. */
    private fun requestWait(): Long? = store.requestRetryAtMillis.takeIf { it > System.currentTimeMillis() }

    fun selectTab(tab: Tab) = _state.update { it.copy(tab = tab) }
    fun consumeMessage() = _state.update { it.copy(message = null) }

    // ---------- Relier ----------
    fun onLink(raw: String) {
        val link = PairLinks.parse(raw, allowDevHosts = BuildConfig.DEBUG)
        val invalid = "Ce QR code n’est pas un lien Goalong valide (il faut le QR « Tailscale » ou « Wi-Fi » affiché par Goalong sur le Mac)."
        _state.update {
            when {
                link != null -> it.copy(pendingLink = link, pairError = null)
                // Déjà relié : l’écran « Relier » n’est pas affiché, le message passe en bas de l’écran.
                it.pairing != null -> it.copy(message = invalid)
                else -> it.copy(pairError = invalid)
            }
        }
    }

    fun onScanError(detail: String?) = _state.update {
        it.copy(pairError = "Le scanner n’a pas pu s’ouvrir. Tapez l’adresse et le code à la main." + (detail?.let { d -> " ($d)" } ?: ""))
    }

    fun onPasteMissing() = _state.update {
        it.copy(pairError = "Aucun lien Goalong copié. Copiez le lien affiché sous le QR sur le Mac, ou tapez l’adresse et le code.")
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
                    // Contrat : nom de 100 signes au plus, sinon le Mac répond 400.
                    val name = UsageReportBuilder.cleanText(store.deviceName, 100) ?: "Android"
                    GoalongApi(link.host, link.port, gate = gate, tls = link.tls).pair(link.code, store.deviceId, name, BuildConfig.VERSION_NAME)
                }
                val pairing = Pairing(
                    host = link.host,
                    port = link.port,
                    token = result.deviceToken,
                    macId = result.macId,
                    macName = result.macName,
                    goalongVersion = result.goalongVersion,
                    pairedAtMillis = System.currentTimeMillis(),
                    tls = link.tls,
                )
                try {
                    withContext(Dispatchers.IO) { store.save(pairing) }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Le Mac a accepté, mais le jeton n’a pas pu être rangé (Keystore) : le code est déjà consommé.
                    _state.update { it.copy(pairBusy = false, pairError = "Enregistrement impossible. Créez un nouveau code sur le Mac.") }
                    return@launch
                }
                _state.update {
                    UiState(pairing = pairing, message = "Relié à « " + result.macName + " ».")
                }
                readLocal()
                if (UsageUploadWorker.wanted(getApplication(), store)) {
                    UsageUploadWorker.schedule(getApplication())
                    UsageUploadWorker.runSoon(getApplication())
                }
                refresh()
            } catch (e: GoalongApiException) {
                val text = when (e.code) {
                    "notPaired" -> e.message + (e.remainingAttempts?.let { " Essais restants : $it." } ?: " Créez un nouveau code sur le Mac si besoin.")
                    // Pas encore de jeton : un 401 sans détail veut dire « code refusé », pas « appareil retiré ».
                    "unauthorized" -> "Code refusé : il est faux ou a expiré (10 min). Créez un nouveau code sur le Mac."
                    "notFound" -> "Ce Mac ne connaît pas la liaison téléphone. Mettez Goalong à jour sur le Mac."
                    "unreachable" -> e.message + " Vérifiez que le Mac est allumé et que « Liaison téléphone » est activée dans Goalong."
                    // badRequest et le reste : le message du Mac dit ce qui ne va pas.
                    else -> e.message
                }
                _state.update { it.copy(pairBusy = false, pairError = text) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(pairBusy = false, pairError = "Réponse illisible du Mac. Réessayez.") }
            }
        }
    }

    // ---------- Données ----------
    fun refresh() {
        val pairing = _state.value.pairing ?: return
        // Déjà en cours : on relira une fois à la fin (une pause vient peut-être d’être acceptée).
        if (_state.value.refreshing) { refreshAgain = true; return }
        // Après « trop de demandes » (429), on attend l’heure donnée par le Mac.
        _state.value.errorRetryAtMillis?.let { if (System.currentTimeMillis() < it) return }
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
                if (store.revoked) {
                    store.revoked = false
                    runCatching { UsageUploadWorker.sync(getApplication(), store) }
                }
                // Widget à jour et avis (alarmes « 5 min avant », quota) dès que l’app lit le Mac.
                runCatching { NoticeRefresh.apply(getApplication(), loaded.today, loaded.lists) }
                _state.update {
                    it.copy(
                        refreshing = false,
                        error = null,
                        errorCode = null,
                        errorRetryAtMillis = null,
                        revoked = false,
                        status = loaded.status,
                        today = loaded.today,
                        blockLists = loaded.lists ?: it.blockLists,
                        plan = loaded.plan.getOrNull() ?: if (loaded.plan.isSuccess) null else it.plan,
                        planLoaded = loaded.plan.isSuccess || it.planLoaded,
                        planError = loaded.plan.exceptionOrNull()?.let { e -> (e as? GoalongApiException)?.message ?: "Réponse illisible du Mac." },
                        lastRefreshMillis = System.currentTimeMillis(),
                    )
                }
            } catch (e: GoalongApiException) {
                val revoked = e.code == "unauthorized"
                if (revoked) markRevoked()
                val retryAt = e.retryAfterSeconds?.takeIf { it > 0 }?.let { System.currentTimeMillis() + it * 1000L }
                _state.update {
                    it.copy(refreshing = false, error = e.message, errorCode = e.code, errorRetryAtMillis = retryAt, revoked = revoked || it.revoked)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(refreshing = false, error = "Réponse illisible du Mac.", errorCode = "badResponse", errorRetryAtMillis = null) }
            }
            if (refreshAgain) {
                refreshAgain = false
                refresh()
            }
        }
    }

    /** 401 : le Mac a retiré ce téléphone. Plus aucun envoi d’usage avec ce jeton. */
    private fun markRevoked() {
        store.revoked = true
        store.pendingChange = null
        runCatching { UsageUploadWorker.cancel(getApplication()) }
        runCatching { NoticeRefresh.cancelAll(getApplication()); TodayWidget.updateAll(getApplication()) }
    }

    private data class Loaded(val status: MacStatus, val today: Today, val lists: List<BlockList>?, val plan: Result<DayPlan?>)

    // ---------- Pause / Arrêter cette fois ----------
    fun openRequest(list: ListToday, kind: RequestKind) {
        // Attente en cours : le dialogue s’ouvre sur l’attente, « Valider » reste bloqué.
        val wait = requestWait()
        _state.update {
            it.copy(
                dialog = RequestDialog(list, kind, error = wait?.let { THROTTLED_TEXT }, retryAtMillis = wait),
                requestRetryAtMillis = wait,
            )
        }
    }
    fun dismissRequest() = _state.update { it.copy(dialog = null) }

    fun submitRequest(password: String) {
        val pairing = _state.value.pairing ?: return
        val dialog = _state.value.dialog ?: return
        if (dialog.busy || password.isEmpty()) return
        // Le Mac refuserait (429), même avec le bon mot de passe : rien ne part avant l’heure donnée.
        if (requestWait() != null) return
        _state.update { it.copy(dialog = dialog.copy(busy = true, error = null)) }
        viewModelScope.launch {
            try {
                val result = withContext(Dispatchers.IO) { api(pairing).request(dialog.kind, dialog.list.id, password) }
                val until = Format.clock(result.pausedUntil)
                val text = when (dialog.kind) {
                    RequestKind.STOP_ONCE -> "« " + dialog.list.name + " » est levée pour cette fois."
                    else -> "« " + dialog.list.name + " » en pause" + (until?.let { " jusqu’à $it" } ?: "") + "."
                }
                store.requestRetryAtMillis = 0
                _state.update { it.copy(dialog = null, message = text, requestRetryAtMillis = null) }
                refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e !is GoalongApiException) {
                    _state.update { it.copy(dialog = it.dialog?.copy(busy = false, error = "Réponse illisible du Mac. Réessayez.")) }
                    return@launch
                }
                if (e.code == "unauthorized") markRevoked()
                // Contrat : l’attente va jusqu’à 24 h (5 mots de passe faux par 24 h et par appareil).
                val retryAt = e.retryAfterSeconds?.takeIf { it > 0 }
                    ?.let { System.currentTimeMillis() + it.coerceAtMost(MAX_WAIT_SECONDS) * 1000L }
                val throttled = e.code == "throttled" && retryAt != null
                if (throttled) store.requestRetryAtMillis = retryAt ?: 0
                val text = when {
                    e.code == "wrongPassword" && e.remainingAttempts != null && !e.message.contains("essai") ->
                        e.message + " Essais restants : " + e.remainingAttempts + "."
                    // Le message du Mac porte sa propre durée, vite fausse : l’attente est écrite en dessous, à jour.
                    throttled -> THROTTLED_TEXT
                    else -> e.message
                }
                _state.update {
                    it.copy(
                        dialog = it.dialog?.copy(busy = false, error = text, retryAtMillis = retryAt),
                        requestRetryAtMillis = if (throttled) retryAt else it.requestRetryAtMillis,
                        revoked = it.revoked || e.code == "unauthorized",
                    )
                }
                // Pas de réponse lue : la liste derrière le dialogue dit si la pause est prise ou non.
                if (e.code == "unreachable" || e.code == GoalongApi.BUSY) refresh()
            }
        }
    }

    // ---------- Demander une modification ----------
    private var followJob: Job? = null

    fun openChange(listId: String) {
        val name = _state.value.blockLists.firstOrNull { it.id == listId }?.name ?: return
        _state.update {
            it.copy(change = ChangeScreen(listId, name), changeRetryAtMillis = it.changeRetryAtMillis?.takeIf { t -> t > System.currentTimeMillis() })
        }
    }

    /** Une modification appliquée n’a plus rien à dire une fois l’écran quitté ; un refus ou une attente restent affichés. */
    fun closeChange() = _state.update {
        it.copy(change = null, ticket = it.ticket?.takeIf { t -> t.status != ChangeStatus.APPLIED })
    }

    fun dismissTicket() = _state.update { if (it.ticket?.pending == true) it else it.copy(ticket = null) }

    /**
     * Envoie la demande. Le Mac décide : 200 = appliqué tout de suite (le changement renforce, ou rien ne
     * protège ce qu’il affaiblit) ; 202 = en attente, à valider sur le Mac. Jamais de mot de passe ici.
     */
    fun submitChange(change: ListChange) {
        val s = _state.value
        val pairing = s.pairing ?: return
        val screen = s.change ?: return
        // Une demande à la fois : le Mac n’ouvre qu’une fenêtre.
        if (screen.busy || s.ticket?.pending == true) return
        val summary = ChangeText.summary(change, s.blockLists.firstOrNull { it.id == screen.listId })
        _state.update { it.copy(change = screen.copy(busy = true, error = null)) }
        viewModelScope.launch {
            try {
                val result = withContext(Dispatchers.IO) { api(pairing).requestChange(screen.listId, change) }
                val deadline = if (result.pending) {
                    System.currentTimeMillis() + (result.secondsLeft ?: ChangeStatus.WINDOW_SECONDS) * 1000L
                } else {
                    null
                }
                val ticket = ChangeTicket(
                    listId = screen.listId,
                    listName = screen.listName,
                    summary = summary,
                    requestId = result.requestId.takeIf { it.isNotEmpty() },
                    status = result.status,
                    deadlineMillis = deadline,
                    message = result.message,
                    askedOnMac = result.pending,
                )
                store.pendingChange = if (deadline != null) StoredChange(result.requestId, screen.listId, screen.listName, summary, deadline) else null
                _state.update {
                    it.copy(change = it.change?.let { c -> c.copy(busy = false, error = null, sent = c.sent + 1) }, ticket = ticket, changeRetryAtMillis = null)
                }
                if (result.pending) followChange() else refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e !is GoalongApiException) {
                    _state.update { it.copy(change = it.change?.copy(busy = false, error = "Réponse illisible du Mac. Regardez la limite avant de redemander.")) }
                    refresh()
                    return@launch
                }
                if (e.code == "unauthorized") { dropAfterRevoke(); return@launch }
                // Une autre demande est ouverte, une demande vient d’être refusée, ou 6 fenêtres dans l’heure.
                val retryAt = e.retryAfterSeconds?.takeIf { it > 0 && e.code == "throttled" }
                    ?.let { System.currentTimeMillis() + it.coerceAtMost(MAX_WAIT_SECONDS) * 1000L }
                val text = when (e.code) {
                    "unreachable" -> e.message + " La demande n’est peut-être pas arrivée : regardez la limite avant de redemander."
                    else -> e.message
                }
                _state.update {
                    it.copy(change = it.change?.copy(busy = false, error = text), changeRetryAtMillis = retryAt ?: it.changeRetryAtMillis)
                }
                // Réponse non lue, ou liste / plage inconnue du Mac : la liste relue dit où on en est.
                if (e.code == "unreachable" || e.code == "notFound" || e.code == GoalongApi.BUSY) refresh()
            }
        }
    }

    /** Relit l’état de la demande en attente jusqu’à sa fin. Elle n’en dépend pas : le Mac garde sa fenêtre 300 s. */
    private fun followChange(now: Boolean = false) {
        if (followJob?.isActive == true) return
        followJob = viewModelScope.launch {
            var wait = if (now) 0L else changePollMillis
            while (true) {
                val s = _state.value
                val pairing = s.pairing ?: break
                val id = s.ticket?.takeIf { it.pending }?.requestId ?: break
                val read = withContext(Dispatchers.IO) {
                    delay(wait)
                    runCatching { api(pairing).changeStatus(id) }
                }
                wait = changePollMillis
                // Finie ou remplacée pendant la lecture : ce résultat ne compte plus.
                val current = _state.value.ticket
                if (current?.requestId != id || !current.pending) break
                // Annulation en cours : sa réponse dira l’état.
                if (current.cancelling) continue
                val failure = read.exceptionOrNull()
                if (failure == null) {
                    onChangeRead(read.getOrNull())
                    continue
                }
                if (failure is CancellationException) throw failure
                val refused = failure as? GoalongApiException
                if (refused?.code == "unauthorized") { dropAfterRevoke(); break }
                // Mac muet : sa fenêtre reste ouverte, on relit. Délai passé depuis un moment : le suivi s’arrête.
                val late = current.deadlineMillis?.let { System.currentTimeMillis() > it + FOLLOW_GRACE_MILLIS } ?: true
                _state.update { it.copy(ticket = it.ticket?.copy(readError = refused?.message ?: "Réponse illisible du Mac.", stalled = late)) }
                if (late) break
            }
        }
    }

    /** read = null : le Mac ne connaît plus la demande (404). */
    private fun onChangeRead(read: ChangeRequest?, cancelled: Boolean = false) {
        if (read != null && read.pending) {
            val deadline = read.secondsLeft?.let { System.currentTimeMillis() + it * 1000L }
            _state.update {
                it.copy(ticket = it.ticket?.let { t -> t.copy(deadlineMillis = deadline ?: t.deadlineMillis, cancelling = false, readError = null, stalled = false) })
            }
            return
        }
        store.pendingChange = null
        _state.update {
            it.copy(
                ticket = it.ticket?.copy(
                    status = read?.status?.takeIf { s -> s.isNotEmpty() } ?: ChangeText.LOST,
                    deadlineMillis = null,
                    message = read?.message,
                    cancelling = false,
                    cancelled = cancelled && read?.status == ChangeStatus.EXPIRED,
                    readError = null,
                    stalled = false,
                ),
            )
        }
        // Acceptée, refusée, expirée ou inconnue : la liste relue dit ce qu’il en est.
        refresh()
    }

    fun cancelChange() {
        val pairing = _state.value.pairing ?: return
        val ticket = _state.value.ticket?.takeIf { it.pending && !it.cancelling } ?: return
        val id = ticket.requestId ?: return
        _state.update { it.copy(ticket = ticket.copy(cancelling = true, readError = null)) }
        viewModelScope.launch {
            try {
                val read = withContext(Dispatchers.IO) { api(pairing).cancelChange(id) }
                if (_state.value.ticket?.requestId == id) onChangeRead(read, cancelled = true)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                val api = e as? GoalongApiException
                if (api?.code == "unauthorized") { dropAfterRevoke(); return@launch }
                _state.update {
                    it.copy(
                        ticket = it.ticket?.copy(
                            cancelling = false,
                            readError = (api?.message ?: "Réponse illisible du Mac.") + " La demande n’est pas annulée : sa fenêtre reste ouverte sur le Mac.",
                        ),
                    )
                }
                followChange()
            }
        }
    }

    /** « Relire » : le suivi s’était arrêté (délai passé, Mac muet). */
    fun recheckChange() {
        _state.update { it.copy(ticket = it.ticket?.copy(readError = null, stalled = false)) }
        followChange(now = true)
    }

    private fun dropAfterRevoke() {
        markRevoked()
        _state.update { it.copy(revoked = true, change = null, ticket = null) }
    }

    companion object {
        const val THROTTLED_TEXT = "Trop d’essais. Même le bon mot de passe doit attendre."
        private const val MAX_WAIT_SECONDS = 24 * 3600

        /** Après la fin de la fenêtre du Mac, le suivi d’une demande dont l’état ne se lit pas s’arrête. */
        private const val FOLLOW_GRACE_MILLIS = 30_000L
    }

    // ---------- Réglages ----------
    fun unpair() {
        forget()
        _state.value = UiState(message = "Liaison retirée de ce téléphone.")
        readLocal()
    }

    /** Appareil retiré sur le Mac : une seule étape, on oublie l’ancienne liaison et l’écran « Relier » s’ouvre. */
    fun relink() {
        forget()
        _state.value = UiState()
        readLocal()
    }

    private fun forget() {
        runCatching { UsageUploadWorker.cancel(getApplication()) }
        store.clear()
        runCatching { NoticeRefresh.forgetLink(getApplication()) }
    }

    // ---------- Bloquer sur ce téléphone ----------
    fun setGuardEnabled(enabled: Boolean) {
        guard.enabled = enabled
        val s = _state.value
        // Règles tout de suite, sans attendre la prochaine lecture (le travail de fond les relit ensuite).
        if (enabled && s.today != null && s.pairing != null && !s.revoked) {
            runCatching { GuardRefresh.apply(getApplication(), s.today, s.blockLists.takeIf { it.isNotEmpty() }) }
        }
        BlockService.rulesChanged()
        runCatching { UsageUploadWorker.sync(getApplication(), store) }
        readLocal()
    }

    /** Écran de blocage › « Demander sur le Mac » : Limites, où la pause passe par le mot de passe vérifié sur le Mac. */
    fun askMac(listId: String) {
        val name = _state.value.today?.lists?.firstOrNull { it.id == listId }?.name
            ?: _state.value.blockLists.firstOrNull { it.id == listId }?.name
        _state.update {
            it.copy(
                tab = Tab.LIMITS,
                message = name?.let { n -> "Choisissez une pause pour « $n » : le Mac vérifie votre mot de passe." },
            )
        }
    }

    fun setUsageEnabled(enabled: Boolean) {
        store.usageEnabled = enabled
        // Les avis et le widget peuvent garder le travail de fond, même envoi coupé.
        runCatching { UsageUploadWorker.sync(getApplication(), store) }
        if (enabled && _state.value.pairing != null) UsageUploadWorker.runSoon(getApplication())
        readLocal()
    }

    // ---------- Avis ----------
    fun setRangeNotices(enabled: Boolean) {
        notices.rangeEnabled = enabled
        afterNoticeChange()
    }

    fun setQuotaNotices(enabled: Boolean) {
        notices.quotaEnabled = enabled
        afterNoticeChange()
    }

    fun dismissNoticePrompt() {
        notices.promptDismissed = true
        readLocal()
    }

    /** Vrai si Android peut encore montrer sa question ; faux : il faut ouvrir les réglages des avis de l’app. */
    fun canAskNotificationPermission(): Boolean = notices.permissionAsks < 2

    fun noteNotificationPermissionAsked() { notices.permissionAsks = notices.permissionAsks + 1 }

    /** Réponse d’Android à la demande de permission, ou retour des réglages : relire et poser les avis. */
    fun onNotificationPermission() {
        readLocal()
        afterNoticeChange()
    }

    private fun afterNoticeChange() {
        readLocal()
        runCatching { UsageUploadWorker.sync(getApplication(), store) }
        // Posé ou retiré tout de suite avec la dernière lecture (sans attendre 15 min).
        val s = _state.value
        if (s.pairing != null && s.today != null && !s.revoked) {
            runCatching { NoticeRefresh.apply(getApplication(), s.today, s.blockLists.takeIf { it.isNotEmpty() }, widget = false) }
        }
    }

    fun sendUsageNow() {
        if (_state.value.uploadBusy) return
        _state.update { it.copy(uploadBusy = true) }
        viewModelScope.launch {
            val outcome = withContext(Dispatchers.IO) { UsageUploadWorker.upload(getApplication(), store, gate) }
            readLocal()
            val text = when (outcome) {
                UploadOutcome.Sent -> "Usage du téléphone envoyé au Mac."
                is UploadOutcome.Skipped -> outcome.reason
                is UploadOutcome.Failed -> outcome.message
            }
            _state.update { it.copy(uploadBusy = false, message = text) }
        }
    }
}
