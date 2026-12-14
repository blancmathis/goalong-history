package ai.goalong.companion.block

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.BlockRules
import ai.goalong.companion.data.DeviceIdentity
import ai.goalong.companion.data.FolioLayer
import ai.goalong.companion.data.GuardList
import ai.goalong.companion.data.GuardSnapshot
import ai.goalong.companion.data.ListPackages
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.Today
import ai.goalong.companion.data.UsageEvent
import ai.goalong.companion.data.UsageReportBuilder
import ai.goalong.companion.work.UsageAccess
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.telecom.TelecomManager
import android.view.inputmethod.InputMethodManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import java.time.ZoneId

/** Réglage « Bloquer sur ce téléphone » (coupé par défaut) et dernière lecture des règles du Mac. */
class GuardStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("goalong_guard", Context.MODE_PRIVATE)

    var enabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_ENABLED, value).apply()

    var snapshot: GuardSnapshot?
        get() = GuardSnapshot.fromJson(prefs.getString(KEY_SNAPSHOT, null))
        set(value) {
            val e = prefs.edit()
            if (value == null) e.remove(KEY_SNAPSHOT) else e.putString(KEY_SNAPSHOT, value.toJson())
            e.apply()
        }

    /** Liaison retirée : plus de règles (rien n’est bloqué sans Mac). Le réglage reste tel quel. */
    fun forgetLink() = prefs.edit().remove(KEY_SNAPSHOT).apply()

    private companion object {
        const val KEY_ENABLED = "enabled"
        const val KEY_SNAPSHOT = "snapshot"
    }
}

/** Ce que le garde lit sur le téléphone : service actif, Folio, essentiels, temps passé dans les apps. */
object GuardEnv {
    /** Le service d’accessibilité de Goalong est allumé dans les Réglages Android. */
    fun serviceEnabled(context: Context): Boolean {
        val raw = Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        val me = ComponentName(context, BlockService::class.java)
        return raw.split(':').any { ComponentName.unflattenFromString(it) == me }
    }

    fun accessibilitySettingsIntent(): Intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Infos sur l’appli : là où Android 13+ propose « Autoriser les paramètres restreints » (APK hors Play Store). */
    fun appInfoIntent(context: Context): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + context.packageName)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun homePackage(context: Context): String? = runCatching {
        context.packageManager.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName?.takeIf { it != "android" }
    }.getOrNull()

    private fun installed(context: Context, pkg: String): Boolean = runCatching {
        context.packageManager.getPackageInfo(pkg, 0); true
    }.getOrDefault(false)

    fun folioActive(context: Context): Boolean {
        val installed = FolioLayer.PACKAGES.filter { installed(context, it) }.toSet()
        return FolioLayer.active(homePackage(context), installed)
    }

    /** Essentiels fixes + accueils, téléphone par défaut et claviers de cet appareil. */
    fun essentials(context: Context): Set<String> {
        val out = HashSet(BlockRules.ESSENTIALS)
        out += context.packageName
        runCatching {
            context.packageManager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
                .mapTo(out) { it.activityInfo.packageName }
        }
        runCatching { context.getSystemService(TelecomManager::class.java)?.defaultDialerPackage?.let(out::add) }
        out += imePackages(context)
        return out
    }

    /** Claviers : leur fenêtre passe devant l’app sans la remplacer. */
    fun imePackages(context: Context): Set<String> = runCatching {
        context.getSystemService(InputMethodManager::class.java)?.inputMethodList?.map { it.packageName }?.toSet()
    }.getOrNull() ?: emptySet()

    /** Temps de chaque liste à quota sur ce téléphone, aujourd’hui (null : accès à l’usage non donné). */
    fun localUsed(context: Context, packages: Set<String>, nowMillis: Long = System.currentTimeMillis()): Long? {
        if (packages.isEmpty() || !UsageAccess.granted(context)) return null
        return runCatching {
            val builder = UsageReportBuilder(ZoneId.systemDefault(), nowMillis, dayCount = 1)
            val manager = context.getSystemService(UsageStatsManager::class.java) ?: return null
            val raw = manager.queryEvents(builder.queryStartMillis, nowMillis)
            val events = ArrayList<UsageEvent>(1024)
            val e = UsageEvents.Event()
            while (raw.hasNextEvent()) {
                raw.getNextEvent(e)
                events += UsageEvent(e.timeStamp, e.eventType, e.packageName)
            }
            val report = builder.build(events, DeviceIdentity("local", "local"), 1, listOf(ListPackages("q", packages))) { null }
            val days = report.getJSONArray("days")
            val usage = days.getJSONObject(days.length() - 1).getJSONArray("listUsage")
            usage.getJSONObject(0).getLong("seconds")
        }.getOrNull()
    }
}

/** Garde la dernière lecture du Mac pour le garde : appelé à chaque lecture fraîche (app ouverte ou travail de fond). */
object GuardRefresh {
    fun apply(context: Context, today: Today, lists: List<BlockList>?, nowMillis: Long = System.currentTimeMillis()) {
        val store = GuardStore(context)
        // Sans /v1/block-lists cette fois : on garde plages et paquets d’avant, avec l’état du jour neuf.
        val known = lists ?: store.snapshot?.lists?.map { it.asBlockList() } ?: return
        val usageCache = HashMap<Set<String>, Long?>()
        store.snapshot = GuardSnapshot.from(today, known, nowMillis, ZoneId.systemDefault()) { pkgs ->
            if (!store.enabled) null else usageCache.getOrPut(pkgs) { GuardEnv.localUsed(context, pkgs, nowMillis) }
        }
        BlockService.rulesChanged()
    }

    private fun GuardList.asBlockList() = BlockList(id, name, mode, protection, ranges, emptyList(), emptyList(), quotaLimitSeconds, packages.sorted())

    /** Le garde sert-il ? Réglage allumé, liaison vivante. */
    fun wanted(context: Context, store: PairingStore = PairingStore(context)): Boolean =
        GuardStore(context).enabled && store.paired && !store.revoked
}
