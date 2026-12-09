package ai.goalong.companion.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

/** Un évènement d'UsageStatsManager, réduit à ce qu'il faut (testable sur la JVM). */
data class UsageEvent(val timeMillis: Long, val type: Int, val pkg: String?)

/** Types d'évènements d'android.app.usage.UsageEvents.Event (valeurs publiques stables). */
object UsageEventType {
    const val ACTIVITY_RESUMED = 1
    const val ACTIVITY_PAUSED = 2
    const val SCREEN_INTERACTIVE = 15
    const val SCREEN_NON_INTERACTIVE = 16
    const val KEYGUARD_SHOWN = 17
    const val KEYGUARD_HIDDEN = 18
    const val ACTIVITY_STOPPED = 23
    const val DEVICE_SHUTDOWN = 26
    const val DEVICE_STARTUP = 27
}

data class DeviceIdentity(val id: String, val name: String, val platform: String = "android")

/** Une liste à quota du Mac et les paquets Android dont le temps au premier plan compte pour elle. */
data class ListPackages(val listId: String, val packages: Set<String>) {
    companion object {
        private val UUID = Regex("""^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$""")

        /**
         * Les listes dont ce téléphone compte le temps : mode « block », un quota par jour, et au moins un
         * paquet Android (`androidPackages` de GET /v1/block-lists). Une liste « autoriser seulement »
         * n'est pas comptée : son temps n'est pas la somme de quelques apps. Le Mac refuse tout l'envoi pour
         * un `listId` qui n'est pas un uuid, ou donné deux fois : ils sont écartés ici.
         */
        fun from(lists: List<BlockList>): List<ListPackages> = lists
            .filter { it.mode == ListMode.BLOCK && it.quotaSecondsPerDay != null && it.androidPackages.isNotEmpty() && UUID.matches(it.id) }
            .distinctBy { it.id.lowercase() }
            .take(500)
            .map { ListPackages(it.id, it.androidPackages.toSet()) }
    }
}

/**
 * Construit le fichier d'usage (contrat 1 de r59, schéma 1) : aujourd'hui et les 7 jours d'avant,
 * jour local du téléphone. Temps d'écran, déverrouillages, heures, apps au premier plan.
 * « sites » et « notifications » restent vides (non lus). « listUsage » du jour (journal du contrat,
 * 10:55Z) : par liste à quota, la somme du temps au premier plan de ses paquets Android. Le temps d'un site
 * dans le navigateur n'y est pas. Le Mac compte ce téléphone une seule fois, même s'il est aussi lu par
 * Folio (adb) : même nom d'appareil = même téléphone, la plus haute des deux valeurs compte.
 */
class UsageReportBuilder(private val zone: ZoneId, private val nowMillis: Long, private val dayCount: Int = 8) {
    init {
        // Le Mac refuse tout l'envoi (400) si un jour sort de sa fenêtre : aujourd'hui − 62 à aujourd'hui + 1.
        require(dayCount in 1..MAC_PAST_DAYS + 1) { "dayCount hors de la fenêtre du Mac" }
    }

    private val today: LocalDate = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    val windowStartMillis: Long = today.minusDays((dayCount - 1).toLong()).atStartOfDay(zone).toInstant().toEpochMilli()

    /** Début de la lecture : 6 h avant la fenêtre, pour connaître l'état (écran, app) à son début. */
    val queryStartMillis: Long get() = windowStartMillis - 6 * 3600_000L

    private class Day {
        var screen = 0.0
        var pickups = 0
        var unlocks = 0
        var screenOns = 0
        val hours = DoubleArray(24)
        val appHours = DoubleArray(24)
        val apps = HashMap<String, Double>()
        val opens = HashMap<String, Int>()
    }

    fun build(
        events: List<UsageEvent>,
        device: DeviceIdentity,
        maxApps: Int = 2000,
        lists: List<ListPackages> = emptyList(),
        label: (String) -> String?,
    ): JSONObject {
        val days = LinkedHashMap<LocalDate, Day>()
        for (i in dayCount - 1 downTo 0) days[today.minusDays(i.toLong())] = Day()
        val sorted = events.filter { it.timeMillis <= nowMillis }.sortedBy { it.timeMillis }

        var fg: String? = null
        var fgStart = 0L
        var lastPkg: String? = null
        var lastEnd = 0L
        var screenOnSince: Long? = null
        var screenKnown = false

        fun closeApp(t: Long) {
            val p = fg ?: return
            split(fgStart, t) { d, h, s -> days[d]?.let { it.apps[p] = (it.apps[p] ?: 0.0) + s; it.appHours[h] += s } }
            lastPkg = p; lastEnd = t; fg = null
        }
        fun closeScreen(t: Long) {
            val start = screenOnSince ?: return
            split(start, t) { d, h, s -> days[d]?.let { it.screen += s; it.hours[h] += s } }
            screenOnSince = null
        }

        var lastEventTime: Long? = null
        for (e in sorted) {
            val t = e.timeMillis
            val previous = lastEventTime ?: t
            lastEventTime = t
            when (e.type) {
                UsageEventType.ACTIVITY_RESUMED -> {
                    val p = e.pkg ?: continue
                    if (fg == p) continue
                    closeApp(t)
                    val sameAsBefore = p == lastPkg && t - lastEnd < 3_000
                    if (!sameAsBefore) dayOf(t)?.let { days[it] }?.let { it.opens[p] = (it.opens[p] ?: 0) + 1 }
                    fg = p; fgStart = t
                }
                UsageEventType.ACTIVITY_PAUSED, UsageEventType.ACTIVITY_STOPPED -> if (e.pkg != null && e.pkg == fg) closeApp(t)
                UsageEventType.SCREEN_INTERACTIVE -> {
                    screenKnown = true
                    if (screenOnSince == null) screenOnSince = t
                    dayOf(t)?.let { days[it] }?.let { it.screenOns++ }
                }
                UsageEventType.SCREEN_NON_INTERACTIVE, UsageEventType.DEVICE_SHUTDOWN -> {
                    if (!screenKnown && screenOnSince == null) screenOnSince = queryStartMillis
                    screenKnown = true
                    closeScreen(t)
                    closeApp(t); lastPkg = null
                }
                UsageEventType.DEVICE_STARTUP -> {
                    // Redémarrage sans DEVICE_SHUTDOWN (panne, batterie vide) : l'app et l'écran restés « ouverts »
                    // se ferment au dernier évènement connu. Le temps éteint n'est pas compté.
                    closeApp(previous); lastPkg = null
                    closeScreen(previous)
                    screenKnown = true
                }
                UsageEventType.KEYGUARD_SHOWN -> { closeApp(t); lastPkg = null }
                UsageEventType.KEYGUARD_HIDDEN -> dayOf(t)?.let { days[it] }?.let { it.unlocks++ }
            }
        }
        closeApp(nowMillis)
        closeScreen(nowMillis)

        // Jours couverts : si les évènements ne remontent pas avant la fenêtre, un jour antérieur au premier
        // évènement serait faux (et remplacerait un bon jour sur le Mac) : il n'est pas envoyé.
        val earliest = sorted.firstOrNull()?.timeMillis
        val anyUnlock = days.values.any { it.unlocks > 0 }
        val anyScreen = days.values.any { it.screen > 0 }
        val out = JSONArray()
        for ((date, d) in days) {
            val dayStart = date.atStartOfDay(zone).toInstant().toEpochMilli()
            val covered = date == today || (earliest != null && (earliest < windowStartMillis || dayStart >= earliest))
            if (!covered) continue
            val hours = if (anyScreen) d.hours else d.appHours
            val screen = if (anyScreen) d.screen else d.apps.values.sum()
            val pickups = if (anyUnlock) d.unlocks else d.screenOns
            val apps = JSONArray()
            d.apps.entries.filter { it.value >= 1.0 && PACKAGE.matches(it.key) }
                .sortedWith(compareByDescending<Map.Entry<String, Double>> { it.value }.thenBy { it.key })
                .take(maxApps.coerceIn(1, 2000))
                .forEach { (p, s) ->
                    val app = JSONObject().put("package", p).put("seconds", Math.round(s)).put("opens", d.opens[p] ?: 0)
                    cleanText(label(p), 200)?.let { app.put("label", it) }
                    apps.put(app)
                }
            val hourArray = JSONArray()
            for (h in 0 until 24) {
                val s = Math.round(hours[h]).coerceAtMost(3600)
                if (s > 0) hourArray.put(JSONObject().put("hour", h).put("seconds", s))
            }
            out.put(
                JSONObject()
                    .put("day", date.toString())
                    .put("screenOnSeconds", Math.round(screen).coerceAtMost(MAX_DAY_SECONDS))
                    .put("pickups", pickups.coerceAtMost(100_000))
                    .put("hours", hourArray)
                    .put("apps", apps)
                    .put("sites", JSONArray())
                    .put("notifications", JSONArray())
                    .put("listUsage", if (date == today) listUsage(d.apps, lists) else JSONArray()),
            )
        }
        return JSONObject()
            .put("schema", 1)
            .put(
                "device",
                JSONObject().put("id", device.id).put("name", cleanText(device.name, 100) ?: "Android").put("platform", device.platform),
            )
            .put("generatedAt", ISO_SECONDS.format(OffsetDateTime.ofInstant(Instant.ofEpochMilli(nowMillis), zone)))
            .put("timeZone", zone.id)
            .put("days", out)
    }

    /** Par liste : le temps au premier plan de ses paquets ce jour-là (toutes les apps du jour, pas seulement celles envoyées). */
    private fun listUsage(apps: Map<String, Double>, lists: List<ListPackages>): JSONArray {
        val out = JSONArray()
        for (list in lists) {
            val seconds = list.packages.sumOf { apps[it] ?: 0.0 }
            out.put(JSONObject().put("listId", list.listId).put("seconds", Math.round(seconds).coerceAtMost(MAX_DAY_SECONDS)))
        }
        return out
    }

    private fun dayOf(t: Long): LocalDate? = Instant.ofEpochMilli(t).atZone(zone).toLocalDate().takeIf { t >= windowStartMillis }

    /** Coupe [start, end) aux limites d'heure locales ; rappelle avec (jour, heure, secondes). */
    private inline fun split(start: Long, end: Long, add: (LocalDate, Int, Double) -> Unit) {
        var from = maxOf(start, windowStartMillis)
        val to = minOf(end, nowMillis)
        while (from < to) {
            val z: ZonedDateTime = Instant.ofEpochMilli(from).atZone(zone)
            val nextHour = z.truncatedTo(ChronoUnit.HOURS).plusHours(1).toInstant().toEpochMilli()
            val stop = minOf(nextHour, to)
            add(z.toLocalDate(), z.hour, (stop - from) / 1000.0)
            from = stop
        }
    }

    companion object {
        /** Le Mac accepte les jours de aujourd'hui − 62 à aujourd'hui + 1 (contrat, journal 05:26Z). */
        const val MAC_PAST_DAYS = 62

        const val MAX_DAY_SECONDS = 90_000L
        private val ISO_SECONDS = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ssXXX")
        private val PACKAGE = Regex("""^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$""")
        private val DEVICE_ID = Regex("""^[a-z0-9._-]{1,64}$""")

        fun isValidDeviceId(id: String) = DEVICE_ID.matches(id)

        fun cleanText(raw: String?, max: Int): String? =
            raw?.filter { !it.isISOControl() }?.trim()?.take(max)?.takeIf { it.isNotEmpty() }
    }
}
