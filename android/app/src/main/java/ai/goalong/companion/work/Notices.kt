package ai.goalong.companion.work

import ai.goalong.companion.MainActivity
import ai.goalong.companion.R
import ai.goalong.companion.block.BlockService
import ai.goalong.companion.block.GuardRefresh
import ai.goalong.companion.block.GuardStore
import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.NoticePlanner
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.Today
import ai.goalong.companion.data.forApp
import ai.goalong.companion.widget.TodayWidget
import ai.goalong.companion.widget.WidgetSnapshot
import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.time.LocalDate
import java.time.ZoneId

/** Réglages des avis, avis déjà faits, alarmes posées, dernière lecture pour le widget. */
class NoticeStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("goalong_notices", Context.MODE_PRIVATE)

    var rangeEnabled: Boolean
        get() = prefs.getBoolean("range", true)
        set(value) = prefs.edit().putBoolean("range", value).apply()

    var quotaEnabled: Boolean
        get() = prefs.getBoolean("quota", true)
        set(value) = prefs.edit().putBoolean("quota", value).apply()

    val anyEnabled get() = rangeEnabled || quotaEnabled

    /** « Plus tard » sur la carte d’Aujourd’hui : elle ne revient pas (les Réglages gardent le bouton). */
    var promptDismissed: Boolean
        get() = prefs.getBoolean("promptDismissed", false)
        set(value) = prefs.edit().putBoolean("promptDismissed", value).apply()

    /** Nombre de demandes de la permission Android : après deux refus, Android ne montre plus la question. */
    var permissionAsks: Int
        get() = prefs.getInt("permissionAsks", 0)
        set(value) = prefs.edit().putInt("permissionAsks", value).apply()

    /** Clés des avis déjà faits (« range|liste|début », « quota|liste|jour »). Gardées 3 jours. */
    fun notified(nowMillis: Long = System.currentTimeMillis()): Set<String> =
        entries("notified").filter { (at, _) -> nowMillis - at < KEEP_MILLIS }.map { it.second }.toSet()

    /** Marque l’avis comme fait. Faux s’il l’était déjà (deux chemins : alarme et lecture). */
    @Synchronized
    fun markNotified(key: String, nowMillis: Long = System.currentTimeMillis()): Boolean {
        val kept = entries("notified").filter { (at, _) -> nowMillis - at < KEEP_MILLIS }
        if (kept.any { it.second == key }) return false
        prefs.edit().putStringSet("notified", (kept + (nowMillis to key)).map { (at, k) -> "$at~$k" }.toSet()).commit()
        return true
    }

    /** Clés des alarmes posées, pour retirer celles d’une plage qui a changé sur le Mac. */
    var scheduled: Set<String>
        get() = prefs.getStringSet("scheduled", emptySet())?.toSet() ?: emptySet()
        set(value) = prefs.edit().putStringSet("scheduled", value).apply()

    var snapshot: WidgetSnapshot?
        get() = WidgetSnapshot.fromJson(prefs.getString("snapshot", null))
        set(value) {
            val e = prefs.edit()
            if (value == null) e.remove("snapshot") else e.putString("snapshot", value.toJson())
            e.apply()
        }

    /** Liaison retirée : avis faits, alarmes et lecture oubliés ; les réglages restent. */
    fun forgetLink() {
        prefs.edit().remove("notified").remove("scheduled").remove("snapshot").apply()
    }

    private fun entries(name: String): List<Pair<Long, String>> =
        (prefs.getStringSet(name, emptySet()) ?: emptySet()).mapNotNull { raw ->
            val i = raw.indexOf('~')
            if (i <= 0) null else raw.substring(0, i).toLongOrNull()?.let { it to raw.substring(i + 1) }
        }

    private companion object {
        const val KEEP_MILLIS = 3 * 86_400_000L
    }
}

/** Avis Android : deux canaux, réglables aussi dans Android. */
object GoalongNotifier {
    const val CHANNEL_RANGES = "ranges"
    const val CHANNEL_QUOTAS = "quotas"
    const val EXTRA_TAB = "ai.goalong.companion.extra.TAB"

    /** Android affiche les avis de Goalong (permission donnée sur Android 13+, avis non coupés). */
    fun allowed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    fun ensureChannels(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_RANGES, "Plages de blocage", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Un avis 5 min avant une plage qui bloque des apps de ce téléphone."
            },
        )
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_QUOTAS, "Quotas", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Un avis quand une liste à quota n’a plus que 5 min."
            },
        )
    }

    fun postRange(context: Context, n: NoticePlanner.RangeNotice, nowMillis: Long = System.currentTimeMillis()) {
        // L’avis n’a plus de sens une fois la plage commencée : Android le retire à son début.
        val timeout = (n.startMillis - nowMillis).coerceAtLeast(60_000L)
        post(
            context, CHANNEL_RANGES, n.key,
            NoticePlanner.rangeTitle(n.listName, n.startMillis, nowMillis = nowMillis),
            NoticePlanner.rangeText(n.endMillis, n.protection, nowMillis = nowMillis),
            whenMillis = n.startMillis, timeoutMillis = timeout,
        )
    }

    fun postQuota(context: Context, n: NoticePlanner.QuotaNotice, nowMillis: Long = System.currentTimeMillis()) {
        // Valable jusqu’à minuit : le quota repart le lendemain.
        val zone = ZoneId.systemDefault()
        val midnight = LocalDate.now(zone).plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
        post(
            context, CHANNEL_QUOTAS, n.key,
            NoticePlanner.quotaTitle(n.listName, n.remainingSeconds), NoticePlanner.QUOTA_TEXT,
            whenMillis = nowMillis, timeoutMillis = (midnight - nowMillis).coerceAtLeast(60_000L),
        )
    }

    private fun post(context: Context, channel: String, key: String, title: String, text: String, whenMillis: Long, timeoutMillis: Long) {
        if (!allowed(context)) return
        ensureChannels(context)
        val open = Intent(context, MainActivity::class.java)
            .putExtra(EXTRA_TAB, "LIMITS")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val content = PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ContextCompat.getColor(context, R.color.goalong_green))
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setWhen(whenMillis)
            .setShowWhen(true)
            .setTimeoutAfter(timeoutMillis)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setContentIntent(content)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(key, 1, notification)
        } catch (e: SecurityException) {
            // Permission retirée entre le contrôle et l’envoi : rien à faire.
        }
    }
}

/** Alarme « 5 min avant » : pose l’avis d’une plage, une seule fois. */
class RangeNoticeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val key = intent.getStringExtra(EXTRA_KEY) ?: return
        val start = intent.getLongExtra(EXTRA_START, 0)
        val now = System.currentTimeMillis()
        val store = NoticeStore(context)
        store.scheduled = store.scheduled - key
        // Coupé entre-temps, plage déjà commencée (alarme très en retard), ou avis déjà fait.
        if (!store.rangeEnabled || start <= now || !GoalongNotifier.allowed(context)) return
        if (!store.markNotified(key, now)) return
        val notice = NoticePlanner.RangeNotice(
            key = key,
            listId = intent.getStringExtra(EXTRA_LIST) ?: "",
            listName = intent.getStringExtra(EXTRA_NAME) ?: "Goalong",
            startMillis = start,
            endMillis = intent.getLongExtra(EXTRA_END, 0).takeIf { it > 0 },
            protection = intent.getStringExtra(EXTRA_PROTECTION) ?: "",
            fireAtMillis = now,
        )
        GoalongNotifier.postRange(context, notice, now)
    }

    companion object {
        const val EXTRA_KEY = "key"
        const val EXTRA_LIST = "listId"
        const val EXTRA_NAME = "name"
        const val EXTRA_START = "start"
        const val EXTRA_END = "end"
        const val EXTRA_PROTECTION = "protection"

        /** Une intention par avis (l’URI la rend unique) : poser de nouveau la même plage remplace l’alarme. */
        fun intent(context: Context, key: String): Intent =
            Intent(context, RangeNoticeReceiver::class.java).setData(Uri.parse("goalong-notice://range/" + Uri.encode(key)))
    }
}

/**
 * Après chaque lecture du Mac (travail de fond toutes les 15 min, ou app ouverte) : garde la lecture pour le
 * widget, pose les alarmes « 5 min avant » et fait les avis de quota. Aucun réseau ici.
 */
object NoticeRefresh {
    /** widget = faux : lecture déjà gardée (réglage changé sans nouvelle lecture du Mac). */
    fun apply(context: Context, today: Today, lists: List<BlockList>?, nowMillis: Long = System.currentTimeMillis(), widget: Boolean = true) {
        val store = NoticeStore(context)
        if (widget) {
            store.snapshot = WidgetSnapshot.from(today, nowMillis)
            TodayWidget.updateAll(context)
            // Lecture fraîche : règles du blocage sur ce téléphone (gardées même si le réglage est coupé, pour l’allumer sans attendre).
            runCatching { GuardRefresh.apply(context, today, lists, nowMillis) }
        }
        // Sans la liste des paquets, on ne sait pas quelles listes touchent ce téléphone : pas d’avis (pas de bruit).
        val known = lists ?: return
        val allowed = GoalongNotifier.allowed(context)
        val plan = NoticePlanner.plan(today, known, nowMillis, store.notified(nowMillis), store.rangeEnabled && allowed, store.quotaEnabled && allowed)
        scheduleRanges(context, store, plan.ranges, nowMillis)
        plan.quotas.forEach { n -> if (store.markNotified(n.key, nowMillis)) GoalongNotifier.postQuota(context, n, nowMillis) }
    }

    private fun scheduleRanges(context: Context, store: NoticeStore, ranges: List<NoticePlanner.RangeNotice>, nowMillis: Long) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val wanted = HashSet<String>()
        for (n in ranges) {
            if (n.fireAtMillis <= nowMillis) {
                // Moins de 5 min avant le début : l’avis part maintenant.
                if (store.markNotified(n.key, nowMillis)) GoalongNotifier.postRange(context, n, nowMillis)
                continue
            }
            wanted += n.key
            val intent = RangeNoticeReceiver.intent(context, n.key)
                .putExtra(RangeNoticeReceiver.EXTRA_KEY, n.key)
                .putExtra(RangeNoticeReceiver.EXTRA_LIST, n.listId)
                .putExtra(RangeNoticeReceiver.EXTRA_NAME, n.listName)
                .putExtra(RangeNoticeReceiver.EXTRA_START, n.startMillis)
                .putExtra(RangeNoticeReceiver.EXTRA_END, n.endMillis ?: 0L)
                .putExtra(RangeNoticeReceiver.EXTRA_PROTECTION, n.protection)
            val pending = PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            // Pas d’alarme exacte (permission spéciale) : Android peut décaler de quelques minutes en veille.
            alarms?.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, n.fireAtMillis, pending)
        }
        // Plage changée ou retirée sur le Mac : son ancienne alarme part.
        (store.scheduled - wanted).forEach { cancelAlarm(context, it) }
        store.scheduled = wanted
    }

    fun cancelAll(context: Context) {
        val store = NoticeStore(context)
        store.scheduled.forEach { cancelAlarm(context, it) }
        store.scheduled = emptySet()
    }

    private fun cancelAlarm(context: Context, key: String) {
        val pending = PendingIntent.getBroadcast(
            context, 0, RangeNoticeReceiver.intent(context, key), PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        ) ?: return
        context.getSystemService(AlarmManager::class.java)?.cancel(pending)
        pending.cancel()
    }

    /** Travail de fond : lit aujourd’hui et les listes, puis apply. Seulement si un avis ou le widget s’en sert. */
    fun fetchAndApply(
        context: Context,
        store: PairingStore = PairingStore(context),
        gate: LinkGate = LinkGate.forApp(context),
    ) {
        val pairing = store.load() ?: return
        if (store.revoked) return
        if (!NoticeStore(context).anyEnabled && !TodayWidget.hasInstances(context) && !GuardStore(context).enabled) return
        try {
            gate.check(pairing.host, pairing.tls)
            val api = GoalongApi(pairing.host, pairing.port, pairing.token, gate, tls = pairing.tls)
            // Jour absent = aujourd’hui du Mac.
            val today = api.today(null)
            val lists = runCatching { api.blockLists() }.getOrNull()
            apply(context, today, lists)
        } catch (e: GoalongApiException) {
            if (e.code == "unauthorized") {
                store.revoked = true
                TodayWidget.updateAll(context)
            }
        } catch (e: RuntimeException) {
            // Réponse illisible : la lecture d’avant reste au widget.
        }
    }

    /** Liaison retirée ou oubliée : plus d’alarme, plus de chiffres au widget. */
    fun forgetLink(context: Context) {
        cancelAll(context)
        NoticeStore(context).forgetLink()
        GuardStore(context).forgetLink()
        BlockService.rulesChanged()
        TodayWidget.updateAll(context)
    }
}
