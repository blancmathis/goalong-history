package ai.goalong.companion.data

import ai.goalong.companion.ui.Format
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId

/**
 * Ce que le téléphone doit dire, sans bruit (pur Kotlin, testé sur la JVM) :
 * - un avis ~5 min avant une plage qui touche ce téléphone (comme l’avis discret du Mac) ;
 * - un avis quand le quota d’une liste n’a plus que 5 min ou moins.
 * Un seul avis par plage (liste + heure de début), un seul par liste à quota et par jour.
 */
object NoticePlanner {
    const val LEAD_MILLIS = 5 * 60_000L
    const val QUOTA_THRESHOLD_SECONDS = 5 * 60L

    data class RangeNotice(
        val key: String,
        val listId: String,
        val listName: String,
        val startMillis: Long,
        val endMillis: Long?,
        val protection: String,
        /** Heure de l’avis : début − 5 min. Déjà passée : l’avis part tout de suite (la plage n’a pas commencé). */
        val fireAtMillis: Long,
    )

    data class QuotaNotice(val key: String, val listId: String, val listName: String, val remainingSeconds: Long)

    data class Plan(val ranges: List<RangeNotice>, val quotas: List<QuotaNotice>)

    /**
     * La liste agit sur ce téléphone : « autoriser seulement », ou des paquets Android qui tiennent lieu de ses
     * apps et sites (table du Mac). Une liste qui ne bloque que des apps du Mac ne fait pas d’avis ici : le Mac
     * prévient déjà, et un avis en double serait du bruit.
     */
    fun touchesPhone(list: BlockList?): Boolean =
        list != null && (list.mode == ListMode.ALLOW_ONLY || list.androidPackages.isNotEmpty())

    /** À la minute : une même plage relue avec quelques secondes d’écart reste la même. */
    fun rangeKey(listId: String, startMillis: Long) = "range|$listId|" + startMillis / 60_000
    fun quotaKey(listId: String, day: String) = "quota|$listId|$day"

    fun millis(iso: String?): Long? =
        iso?.let { runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() }

    fun plan(
        today: Today,
        lists: List<BlockList>,
        nowMillis: Long,
        already: Set<String>,
        ranges: Boolean = true,
        quotas: Boolean = true,
    ): Plan {
        val byId = lists.associateBy { it.id }
        val rangeNotices = if (!ranges) emptyList() else today.lists.mapNotNull { l ->
            if (!touchesPhone(byId[l.id])) return@mapNotNull null
            val next = l.nextRange ?: return@mapNotNull null
            val start = millis(next.start) ?: return@mapNotNull null
            // Plage déjà commencée : trop tard pour prévenir.
            if (start <= nowMillis) return@mapNotNull null
            val key = rangeKey(l.id, start)
            if (key in already) return@mapNotNull null
            RangeNotice(key, l.id, l.name, start, millis(next.end), l.protection, start - LEAD_MILLIS)
        }
        val quotaNotices = if (!quotas) emptyList() else today.lists.mapNotNull { l ->
            if (!touchesPhone(byId[l.id])) return@mapNotNull null
            val q = l.quota ?: return@mapNotNull null
            // 0 : déjà épuisé (le blocage le dit). Plus de 5 min : rien à dire encore.
            if (q.remainingSeconds <= 0 || q.remainingSeconds > QUOTA_THRESHOLD_SECONDS) return@mapNotNull null
            // Une plage bloque déjà la liste en ce moment : le quota ne change rien.
            if (l.activeNow && l.pausedUntil == null) return@mapNotNull null
            val key = quotaKey(l.id, today.day)
            if (key in already) return@mapNotNull null
            QuotaNotice(key, l.id, l.name, q.remainingSeconds)
        }
        return Plan(rangeNotices, quotaNotices)
    }

    // ---------- Textes ----------
    fun rangeTitle(name: String, startMillis: Long, zone: ZoneId = ZoneId.systemDefault(), nowMillis: Long = System.currentTimeMillis()): String =
        "« $name » commence à " + clock(startMillis, zone, nowMillis)

    fun rangeText(endMillis: Long?, protection: String, zone: ZoneId = ZoneId.systemDefault(), nowMillis: Long = System.currentTimeMillis()): String {
        val until = endMillis?.let { "Blocage jusqu’à " + clock(it, zone, nowMillis) + "." } ?: "Blocage dans quelques minutes."
        val how = when (protection) {
            Protection.LOCKED -> " Verrouillé : il ne se lève pas."
            Protection.PASSWORD -> " Levée possible avec le mot de passe Goalong."
            else -> ""
        }
        return until + how
    }

    fun quotaTitle(name: String, remainingSeconds: Long): String =
        "« $name » : plus que " + Format.duration(remainingSeconds)

    const val QUOTA_TEXT = "Quota du jour presque épuisé, Mac et téléphones compris."

    private fun clock(millis: Long, zone: ZoneId, nowMillis: Long): String =
        Format.clockAt(millis, zone, Instant.ofEpochMilli(nowMillis).atZone(zone))
}
