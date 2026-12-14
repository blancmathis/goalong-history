package ai.goalong.companion.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

/**
 * Une liste du Mac, telle que le garde du téléphone l’applique (lot Q). Tirée de /v1/block-lists (plages,
 * paquets Android) et de /v1/today (blocage en cours, pause, quota) à la dernière lecture.
 */
data class GuardList(
    val id: String,
    val name: String,
    val mode: String,
    /** Verrou du blocage en cours selon le Mac (sinon de la prochaine plage, sinon le plus fort de la liste). */
    val protection: String,
    val ranges: List<WeeklyRange>,
    /** block : paquets bloqués. allowOnly : paquets permis (avec les essentiels du téléphone). */
    val packages: Set<String>,
    /** Le Mac disait « bloque en ce moment » à la lecture (plage, blocage lancé à la main, engagement…). */
    val macActive: Boolean = false,
    val macActiveUntilMillis: Long? = null,
    val pausedUntilMillis: Long? = null,
    /** Temps permis par jour, en secondes (null : pas de quota). */
    val quotaLimitSeconds: Long? = null,
    /** Reste du quota commun selon le Mac, à la lecture. */
    val quotaRemainingAtFetch: Long? = null,
    /** Temps de ces paquets sur ce téléphone, aujourd’hui, à la lecture (null : accès à l’usage non donné). */
    val localUsedAtFetch: Long? = null,
)

/** Dernière lecture du Mac gardée sur le téléphone : le garde marche aussi sans réseau (plages lues en local). */
data class GuardSnapshot(
    val fetchedAtMillis: Long,
    /** Jour de la lecture (fuseau du téléphone) : un autre jour remet les quotas à zéro. */
    val day: String,
    val zone: String,
    val lists: List<GuardList>,
) {
    fun toJson(): String = JSONObject()
        .put("v", 1)
        .put("fetchedAt", fetchedAtMillis)
        .put("day", day)
        .put("zone", zone)
        .put("lists", JSONArray().also { a -> lists.forEach { a.put(listJson(it)) } })
        .toString()

    companion object {
        fun fromJson(raw: String?): GuardSnapshot? = raw?.let {
            runCatching {
                val o = JSONObject(it)
                val lists = o.getJSONArray("lists")
                GuardSnapshot(
                    fetchedAtMillis = o.getLong("fetchedAt"),
                    day = o.getString("day"),
                    zone = o.getString("zone"),
                    lists = (0 until lists.length()).map { i -> listFrom(lists.getJSONObject(i)) },
                )
            }.getOrNull()
        }

        /**
         * Joint les deux lectures. Une liste absente de /v1/block-lists n’a ni plages ni paquets : rien à
         * appliquer ici. localUsed : temps de ces paquets ce jour sur ce téléphone (null si inconnu).
         */
        fun from(
            today: Today,
            lists: List<BlockList>,
            nowMillis: Long,
            zone: ZoneId,
            localUsed: (Set<String>) -> Long? = { null },
        ): GuardSnapshot {
            val todayById = today.lists.associateBy { it.id }
            val guard = lists.map { l ->
                val t = todayById[l.id]
                val packages = l.androidPackages.toSet()
                GuardList(
                    id = l.id,
                    name = l.name,
                    mode = l.mode,
                    protection = t?.protection ?: l.protection,
                    ranges = l.ranges,
                    packages = packages,
                    macActive = t?.activeNow == true,
                    macActiveUntilMillis = NoticePlanner.millis(t?.activeUntil),
                    pausedUntilMillis = NoticePlanner.millis(t?.pausedUntil),
                    quotaLimitSeconds = t?.quota?.limitSeconds ?: l.quotaSecondsPerDay,
                    quotaRemainingAtFetch = t?.quota?.remainingSeconds,
                    localUsedAtFetch = if (l.mode == ListMode.BLOCK && t?.quota != null && packages.isNotEmpty()) localUsed(packages) else null,
                )
            }
            return GuardSnapshot(nowMillis, Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate().toString(), zone.id, guard)
        }

        private fun listJson(l: GuardList): JSONObject = JSONObject()
            .put("id", l.id).put("name", l.name).put("mode", l.mode).put("protection", l.protection)
            .put("packages", JSONArray(l.packages.sorted()))
            .put("ranges", JSONArray().also { a ->
                l.ranges.forEach { r ->
                    a.put(JSONObject().put("weekdays", JSONArray(r.weekdays)).put("start", r.start).put("end", r.end)
                        .putOpt("protection", r.protection).putOpt("id", r.id))
                }
            })
            .put("macActive", l.macActive)
            .putOpt("macActiveUntil", l.macActiveUntilMillis)
            .putOpt("pausedUntil", l.pausedUntilMillis)
            .putOpt("quotaLimit", l.quotaLimitSeconds)
            .putOpt("quotaRemaining", l.quotaRemainingAtFetch)
            .putOpt("localUsed", l.localUsedAtFetch)

        private fun JSONObject.optLongOrNull(key: String): Long? = if (has(key) && !isNull(key)) getLong(key) else null
        private fun JSONObject.optStringOrNull(key: String): String? = if (has(key) && !isNull(key)) getString(key) else null

        private fun listFrom(o: JSONObject): GuardList {
            val pk = o.getJSONArray("packages")
            val rg = o.getJSONArray("ranges")
            return GuardList(
                id = o.getString("id"),
                name = o.getString("name"),
                mode = o.getString("mode"),
                protection = o.getString("protection"),
                packages = (0 until pk.length()).map { pk.getString(it) }.toSet(),
                ranges = (0 until rg.length()).map { i ->
                    val r = rg.getJSONObject(i)
                    val wd = r.getJSONArray("weekdays")
                    WeeklyRange((0 until wd.length()).map { wd.getInt(it) }, r.getString("start"), r.getString("end"), r.optStringOrNull("protection"), r.optStringOrNull("id"))
                },
                macActive = o.optBoolean("macActive", false),
                macActiveUntilMillis = o.optLongOrNull("macActiveUntil"),
                pausedUntilMillis = o.optLongOrNull("pausedUntil"),
                quotaLimitSeconds = o.optLongOrNull("quotaLimit"),
                quotaRemainingAtFetch = o.optLongOrNull("quotaRemaining"),
                localUsedAtFetch = o.optLongOrNull("localUsed"),
            )
        }
    }
}

/** Pourquoi une app est couverte. */
enum class BlockReason { RANGE, QUOTA, MAC }

/** Décision du garde pour l’app au premier plan. untilMillis : fin connue du blocage (null : inconnue). */
data class BlockDecision(
    val listId: String,
    val listName: String,
    val mode: String,
    val protection: String,
    val reason: BlockReason,
    val untilMillis: Long?,
)

/**
 * Règles du garde (pur Kotlin, testé sur la JVM). Ce que le Mac a dit à la dernière lecture, plus ce que le
 * téléphone sait seul : les plages (heures locales), la fin d’une pause, le temps passé depuis dans les apps.
 */
object BlockRules {
    /** « Bloque en ce moment » du Mac sans heure de fin : cru 30 min après la lecture, pas plus (donnée vieille). */
    const val MAC_FRESH_MILLIS = 30 * 60_000L

    /** Jamais couverts, quelle que soit la liste : l’app Goalong et le système. */
    val NEVER = setOf("ai.goalong.companion", "android", "com.android.systemui")

    /**
     * Toujours permis par une liste « autoriser seulement » : de quoi appeler, régler le téléphone, taper,
     * revenir à l’accueil. Complété au lancement par l’accueil, le téléphone et les claviers de l’appareil.
     */
    val ESSENTIALS = NEVER + setOf(
        "com.android.settings", "com.google.android.settings.intelligence",
        "com.android.phone", "com.android.server.telecom", "com.google.android.dialer", "com.android.dialer",
        "com.android.emergency", "com.google.android.apps.safetyhub",
        "com.android.permissioncontroller", "com.google.android.permissioncontroller",
        "com.android.packageinstaller", "com.google.android.packageinstaller",
        "com.android.launcher3", "com.google.android.apps.nexuslauncher",
    )

    private fun strength(protection: String) = when (protection) {
        Protection.LOCKED -> 2
        Protection.PASSWORD -> 1
        else -> 0
    }

    /**
     * La liste qui couvre pkg maintenant, ou null. Plusieurs listes : la plus verrouillée gagne (lever une liste
     * « Mot de passe » ne servirait à rien si une liste « Verrouillé » couvre aussi l’app).
     * localUsedNow : temps de ces paquets sur ce téléphone aujourd’hui (null : inconnu).
     */
    fun decide(
        snapshot: GuardSnapshot?,
        pkg: String?,
        nowMillis: Long,
        essentials: Set<String> = ESSENTIALS,
        localUsedNow: (GuardList) -> Long? = { null },
    ): BlockDecision? {
        if (snapshot == null || pkg.isNullOrBlank() || pkg in NEVER) return null
        val zone = runCatching { ZoneId.of(snapshot.zone) }.getOrDefault(ZoneId.systemDefault())
        return snapshot.lists.mapNotNull { l ->
            val covers = when (l.mode) {
                ListMode.BLOCK -> pkg in l.packages
                ListMode.ALLOW_ONLY -> pkg !in l.packages && pkg !in essentials
                else -> false
            }
            if (!covers) null else active(snapshot, l, nowMillis, zone, localUsedNow)
        }.maxWithOrNull(compareBy<BlockDecision> { strength(it.protection) }.thenBy { it.untilMillis ?: Long.MAX_VALUE })
    }

    /** La liste bloque maintenant (quelle que soit l’app), ou null. */
    fun active(snapshot: GuardSnapshot, l: GuardList, nowMillis: Long, zone: ZoneId, localUsedNow: (GuardList) -> Long? = { null }): BlockDecision? {
        if (l.pausedUntilMillis != null && nowMillis < l.pausedUntilMillis) return null
        var reason: BlockReason? = null
        var until: Long? = null
        var protection = l.protection
        // 1. Plage en cours, calculée ici : vraie même sans réseau.
        for (r in l.ranges) {
            val w = rangeWindow(r, nowMillis, zone) ?: continue
            if (reason == null || w.second > (until ?: 0)) {
                reason = BlockReason.RANGE
                until = w.second
                r.protection?.let { protection = it }
            }
        }
        // 2. Ce que le Mac disait (blocage lancé sur le Mac, engagement…).
        if (reason == null && l.macActive) {
            val fresh = l.macActiveUntilMillis?.let { nowMillis < it } ?: (nowMillis - snapshot.fetchedAtMillis in 0 until MAC_FRESH_MILLIS)
            if (fresh) { reason = BlockReason.MAC; until = l.macActiveUntilMillis }
        }
        // 3. Quota épuisé (listes « bloquer » seulement), le même jour que la lecture.
        if (reason == null && l.mode == ListMode.BLOCK && l.quotaLimitSeconds != null) {
            val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
            if (today.toString() == snapshot.day && quotaRemaining(l, localUsedNow(l)) <= 0) {
                reason = BlockReason.QUOTA
                until = today.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            }
        }
        val why = reason ?: return null
        return BlockDecision(l.id, l.name, l.mode, protection, why, until)
    }

    /**
     * Reste du quota maintenant : reste dit par le Mac à la lecture, moins le temps passé depuis sur ce téléphone.
     * Sans reste du Mac : temps permis moins le temps de ce téléphone seul.
     */
    fun quotaRemaining(l: GuardList, localNow: Long?): Long {
        val limit = l.quotaLimitSeconds ?: return Long.MAX_VALUE
        val since = if (localNow != null && l.localUsedAtFetch != null) (localNow - l.localUsedAtFetch).coerceAtLeast(0) else 0
        l.quotaRemainingAtFetch?.let { return it - since }
        return if (localNow != null) limit - localNow else Long.MAX_VALUE
    }

    /** Fenêtre [début, fin) de la plage qui contient now, ou null. Jours ISO, heures « HH:MM », end <= start = finit le lendemain. */
    fun rangeWindow(r: WeeklyRange, nowMillis: Long, zone: ZoneId): Pair<Long, Long>? {
        val start = clock(r.start) ?: return null
        val endRaw = if (r.end == "24:00") null else clock(r.end) ?: return null
        val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
        for (d in listOf(today, today.minusDays(1))) {
            if (d.dayOfWeek.value !in r.weekdays) continue
            val s = d.atTime(start).atZone(zone).toInstant().toEpochMilli()
            val e = when {
                endRaw == null -> d.plusDays(1).atStartOfDay(zone)
                endRaw <= start -> d.plusDays(1).atTime(endRaw).atZone(zone)
                else -> d.atTime(endRaw).atZone(zone)
            }.toInstant().toEpochMilli()
            if (nowMillis in s until e) return s to e
        }
        return null
    }

    private fun clock(hhmm: String): LocalTime? = runCatching {
        val (h, m) = hhmm.split(':').map { it.toInt() }
        LocalTime.of(h, m)
    }.getOrNull()

    /** Jour local du téléphone, pour comparer à GuardSnapshot.day. */
    fun day(nowMillis: Long, zone: ZoneId): LocalDate = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
}

/**
 * Folio (lanceur de Mathis, « Temps d’écran géré par Goalong ») applique déjà les limites quand il est l’écran
 * d’accueil : Goalong ne bloque pas en plus (deux écrans l’un sur l’autre). Folio installé sans être l’accueil
 * ne garde rien : Goalong bloque.
 */
object FolioLayer {
    val PACKAGES = setOf("com.mccal.folio.dev")

    fun active(homePackage: String?, installed: Set<String>): Boolean =
        homePackage != null && homePackage in PACKAGES && homePackage in installed
}
