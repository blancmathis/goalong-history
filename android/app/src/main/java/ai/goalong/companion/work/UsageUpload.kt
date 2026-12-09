package ai.goalong.companion.work

import ai.goalong.companion.data.DeviceIdentity
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.UsageEvent
import ai.goalong.companion.data.UsageReportBuilder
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

/** Accès spécial « Accès aux données d'utilisation ». */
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

/** Lit UsageStatsManager et construit le fichier d'usage. */
class UsageCollector(private val context: Context) {
    fun collect(device: DeviceIdentity, nowMillis: Long = System.currentTimeMillis()): JSONObject {
        val full = collect(device, nowMillis, 2000)
        // Le Mac refuse un corps de plus de 2 Mo (413 tooLarge) : on garde alors les apps les plus utilisées.
        return if (full.toString().length < 1_800_000) full else collect(device, nowMillis, 150)
    }

    private fun collect(device: DeviceIdentity, nowMillis: Long, maxApps: Int): JSONObject {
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
        return builder.build(events, device, maxApps) { pkg ->
            labels.getOrPut(pkg) {
                @Suppress("DEPRECATION")
                runCatching { pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString() }
                    .getOrNull()
            }
        }
    }
}

/** Envoie l'usage du jour au Mac toutes les 15 min (minimum de WorkManager), si le réseau est là. */
class UsageUploadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = upload(applicationContext).let { Result.success() }

    companion object {
        private const val PERIODIC = "goalong-usage-upload"
        private const val NOW = "goalong-usage-upload-now"

        /** Envoi immédiat (bloquant). Retourne null si tout va bien, sinon le message d'erreur. */
        fun upload(context: Context): String? {
            val store = PairingStore(context)
            val pairing = store.load() ?: return null
            if (!store.usageEnabled) return null
            if (!UsageAccess.granted(context)) return "Accès aux données d'utilisation non donné."
            return try {
                val report = UsageCollector(context).collect(DeviceIdentity(store.deviceId, store.deviceName))
                GoalongApi(pairing.host, pairing.port, pairing.token).sendUsage(report)
                store.recordUpload(true, null)
                null
            } catch (e: GoalongApiException) {
                if (e.code == "unauthorized") store.revoked = true
                store.recordUpload(false, e.message)
                e.message
            } catch (e: RuntimeException) {
                val message = "Lecture de l'usage impossible."
                store.recordUpload(false, message)
                message
            }
        }

        private val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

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
