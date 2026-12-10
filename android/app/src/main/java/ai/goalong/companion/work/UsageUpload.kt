package ai.goalong.companion.work

import ai.goalong.companion.block.GuardStore
import ai.goalong.companion.data.DeviceIdentity
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.ListPackages
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.forApp
import ai.goalong.companion.data.UsageEvent
import ai.goalong.companion.data.UsageReportBuilder
import ai.goalong.companion.widget.TodayWidget
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Process
import android.provider.Settings
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.time.ZoneId
import java.util.concurrent.TimeUnit

/** Accès spécial « Accès aux données d’utilisation ». */
object UsageAccess {
    fun granted(context: Context): Boolean {
        val ops = context.getSystemService(AppOpsManager::class.java) ?: return false
        @Suppress("DEPRECATION")
        val mode = ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun settingsIntent(context: Context): Intent =
        Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, Uri.parse("package:" + context.packageName))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun fallbackIntent(): Intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
}

/** Lit UsageStatsManager et construit le fichier d’usage. */
class UsageCollector(private val context: Context) {
    /** `lists` : les listes à quota du Mac, pour « listUsage » du jour. */
    fun collect(device: DeviceIdentity, lists: List<ListPackages> = emptyList(), nowMillis: Long = System.currentTimeMillis()): JSONObject {
        val full = collect(device, lists, nowMillis, 2000)
        // Le Mac refuse un corps de plus de 2 Mo (413 tooLarge) : on garde alors les apps les plus utilisées.
        // Taille comptée en octets UTF-8, comme le Mac.
        return if (full.toString().toByteArray(Charsets.UTF_8).size < 1_800_000) full else collect(device, lists, nowMillis, SMALL_APPS)
    }

    /** Envoi réduit aux apps les plus utilisées : après un refus « trop grand » (413) du Mac. « listUsage » reste entier. */
    fun collectSmall(device: DeviceIdentity, lists: List<ListPackages> = emptyList(), nowMillis: Long = System.currentTimeMillis()): JSONObject =
        collect(device, lists, nowMillis, SMALL_APPS)

    private companion object {
        const val SMALL_APPS = 150
    }

    private fun collect(device: DeviceIdentity, lists: List<ListPackages>, nowMillis: Long, maxApps: Int): JSONObject {
        val builder = UsageReportBuilder(ZoneId.systemDefault(), nowMillis)
        val manager = context.getSystemService(UsageStatsManager::class.java)
        val events = ArrayList<UsageEvent>(4096)
        val raw = manager.queryEvents(builder.queryStartMillis, nowMillis)
        val e = UsageEvents.Event()
        while (raw.hasNextEvent()) {
            raw.getNextEvent(e)
            events += UsageEvent(e.timeStamp, e.eventType, e.packageName)
        }
        val pm = context.packageManager
        val labels = HashMap<String, String?>()
        return builder.build(events, device, maxApps, lists) { pkg ->
            labels.getOrPut(pkg) {
                @Suppress("DEPRECATION")
                runCatching { pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString() }
                    .getOrNull()
            }
        }
    }
}

/** Ce qu’un envoi a fait : envoyé, rien envoyé (avec la raison), ou erreur. */
sealed interface UploadOutcome {
    data object Sent : UploadOutcome
    data class Skipped(val reason: String) : UploadOutcome
    data class Failed(val message: String) : UploadOutcome
}

/** Envoie l’usage du jour au Mac toutes les 15 min (minimum de WorkManager), si le réseau est là. */
class UsageUploadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val store = PairingStore(applicationContext)
        upload(applicationContext, store)
        // Après l’envoi (le quota compte alors ce téléphone) : avis et widget, s’ils servent.
        NoticeRefresh.fetchAndApply(applicationContext, store)
        // Appareil retiré sur le Mac (401) : plus d’envoi toutes les 15 min. Le travail repart à l’appairage.
        if (store.revoked) cancel(applicationContext)
        return Result.success()
    }

    companion object {
        private const val PERIODIC = "goalong-usage-upload"
        private const val NOW = "goalong-usage-upload-now"

        /** Envoi immédiat (bloquant). Ne lit l’usage et n’ouvre le réseau que si l’envoi peut partir. */
        fun upload(
            context: Context,
            store: PairingStore = PairingStore(context),
            gate: LinkGate = LinkGate.forApp(context),
        ): UploadOutcome {
            val pairing = store.load() ?: return UploadOutcome.Skipped("Rien envoyé : ce téléphone n’est pas relié à un Mac.")
            // Après un 401, le jeton est mort : ni lecture de l’usage, ni envoi du jeton.
            if (store.revoked) return UploadOutcome.Skipped("Rien envoyé : ce téléphone a été retiré sur le Mac.")
            if (!store.usageEnabled) return UploadOutcome.Skipped("Rien envoyé : « Envoyer au Mac » est coupé.")
            if (!UsageAccess.granted(context)) {
                return UploadOutcome.Skipped("Rien envoyé : Android n’a pas encore donné à Goalong l’accès aux données d’utilisation.")
            }
            return try {
                // Tailscale coupé : on s’arrête avant de lire 8 jours d’évènements.
                gate.check(pairing.host, pairing.tls)
                val collector = UsageCollector(context)
                val device = DeviceIdentity(store.deviceId, store.deviceName)
                val api = GoalongApi(pairing.host, pairing.port, pairing.token, gate, tls = pairing.tls)
                // Quota commun : les listes à quota du Mac et leurs paquets Android, lus à chaque envoi (une
                // liste changée sur le Mac compte dès l’envoi suivant). Si cette lecture échoue, rien ne part.
                val lists = ListPackages.from(api.blockLists())
                try {
                    api.sendUsage(collector.collect(device, lists))
                } catch (e: GoalongApiException) {
                    // 413 : le Mac n’a rien écrit. Un seul nouvel essai, avec les apps les plus utilisées seulement.
                    if (e.code != GoalongApi.TOO_LARGE) throw e
                    api.sendUsage(collector.collectSmall(device, lists))
                }
                store.recordUpload(true, null)
                UploadOutcome.Sent
            } catch (e: GoalongApiException) {
                if (e.code == "unauthorized") store.revoked = true
                store.recordUpload(false, e.message)
                UploadOutcome.Failed(e.message)
            } catch (e: RuntimeException) {
                val message = "Lecture de l’usage impossible."
                store.recordUpload(false, message)
                UploadOutcome.Failed(message)
            }
        }

        private val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        /**
         * Le travail de fond sert s’il y a une liaison vivante et au moins un usage : envoi de l’usage, un avis
         * (plage, quota) ou un widget posé.
         */
        fun wanted(context: Context, store: PairingStore = PairingStore(context)): Boolean =
            store.paired && !store.revoked &&
                (store.usageEnabled || NoticeStore(context).anyEnabled || TodayWidget.hasInstances(context) || GuardStore(context).enabled)

        /** Lance ou arrête le travail toutes les 15 min selon wanted. */
        fun sync(context: Context, store: PairingStore = PairingStore(context)) {
            if (wanted(context, store)) schedule(context) else cancel(context)
        }

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<UsageUploadWorker>(15, TimeUnit.MINUTES).setConstraints(constraints).build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.KEEP, request)
        }

        fun runSoon(context: Context) {
            val request = OneTimeWorkRequestBuilder<UsageUploadWorker>().setConstraints(constraints).build()
            WorkManager.getInstance(context).enqueueUniqueWork(NOW, ExistingWorkPolicy.REPLACE, request)
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(PERIODIC)
            WorkManager.getInstance(context).cancelUniqueWork(NOW)
        }
    }
}
