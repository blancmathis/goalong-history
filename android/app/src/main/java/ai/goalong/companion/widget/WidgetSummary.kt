package ai.goalong.companion.widget

import ai.goalong.companion.data.NoticePlanner
import ai.goalong.companion.data.Today
import ai.goalong.companion.ui.Format
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId

/** Ce que le widget garde de la dernière lecture du Mac (JSON dans les préférences). Pur Kotlin. */
data class WidgetSnapshot(
    val day: String,
    val updatedMillis: Long,
    val totalActiveSeconds: Long,
    /** Plages à venir (nom, début, fin), triées : à l’affichage, la première encore à venir. */
    val ranges: List<UpcomingRange>,
    /** La liste à quota qui a le moins de temps restant. */
    val quota: QuotaLeft?,
) {
    data class UpcomingRange(val name: String, val startMillis: Long, val endMillis: Long?)
    data class QuotaLeft(val name: String, val remainingSeconds: Long)

    fun toJson(): String = JSONObject()
        .put("day", day)
        .put("updated", updatedMillis)
        .put("total", totalActiveSeconds)
        .put("ranges", JSONArray().apply {
            ranges.forEach { r -> put(JSONObject().put("name", r.name).put("start", r.startMillis).apply { r.endMillis?.let { put("end", it) } }) }
        })
        .apply { quota?.let { put("quota", JSONObject().put("name", it.name).put("remaining", it.remainingSeconds)) } }
        .toString()

    companion object {
        fun fromJson(raw: String?): WidgetSnapshot? = raw?.let {
            runCatching {
                val o = JSONObject(it)
                val r = o.optJSONArray("ranges") ?: JSONArray()
                WidgetSnapshot(
                    day = o.getString("day"),
                    updatedMillis = o.getLong("updated"),
                    totalActiveSeconds = o.getLong("total"),
                    ranges = (0 until r.length()).map { i ->
                        val x = r.getJSONObject(i)
                        UpcomingRange(x.getString("name"), x.getLong("start"), if (x.has("end")) x.getLong("end") else null)
                    },
                    quota = o.optJSONObject("quota")?.let { q -> QuotaLeft(q.getString("name"), q.getLong("remaining")) },
                )
            }.getOrNull()
        }

        fun from(today: Today, nowMillis: Long): WidgetSnapshot {
            val ranges = today.lists.mapNotNull { l ->
                val next = l.nextRange ?: return@mapNotNull null
                val start = NoticePlanner.millis(next.start) ?: return@mapNotNull null
                if (start <= nowMillis) null else UpcomingRange(l.name, start, NoticePlanner.millis(next.end))
            }.sortedBy { it.startMillis }
            val quota = today.lists.filter { it.quota != null }
                .minByOrNull { it.quota!!.remainingSeconds }
                ?.let { QuotaLeft(it.name, it.quota!!.remainingSeconds.coerceAtLeast(0)) }
            return WidgetSnapshot(today.day, nowMillis, today.totalActiveSeconds, ranges, quota)
        }
    }
}

/** Les textes du widget, prêts à poser. null = ligne cachée. */
data class WidgetText(
    val updated: String?,
    val total: String?,
    val totalLabel: String?,
    val next: String?,
    val quota: String?,
    /** Message à la place des chiffres (pas relié, retiré, rien reçu). */
    val message: String?,
) {
    companion object {
        const val NOT_PAIRED = "Reliez ce téléphone au Mac dans l’app Goalong."
        const val REVOKED = "Ce téléphone a été retiré sur le Mac. Ouvrez Goalong pour le relier."
        const val WAITING = "En attente du Mac. Ouvrez Goalong pour actualiser."

        fun of(snapshot: WidgetSnapshot?, paired: Boolean, revoked: Boolean, nowMillis: Long, zone: ZoneId = ZoneId.systemDefault()): WidgetText {
            if (!paired) return WidgetText(null, null, null, null, null, NOT_PAIRED)
            if (revoked) return WidgetText(null, null, null, null, null, REVOKED)
            if (snapshot == null) return WidgetText(null, null, null, null, null, WAITING)
            val now = Instant.ofEpochMilli(nowMillis).atZone(zone)
            val updatedAt = Instant.ofEpochMilli(snapshot.updatedMillis).atZone(zone)
            // Données d’un autre jour : les chiffres ne veulent plus rien dire.
            if (updatedAt.toLocalDate() != now.toLocalDate()) {
                return WidgetText("Lu " + Format.clockAt(snapshot.updatedMillis, zone, now), null, null, null, null,
                    "Pas encore de données aujourd’hui. Ouvrez Goalong pour actualiser.")
            }
            val next = snapshot.ranges.firstOrNull { it.startMillis > nowMillis }
                ?.let { "Prochaine plage " + Format.clockAt(it.startMillis, zone, now) + " · " + it.name }
                ?: "Aucune autre plage aujourd’hui"
            val quota = snapshot.quota?.let {
                if (it.remainingSeconds <= 0) "Quota épuisé · " + it.name
                else "Quota : reste " + Format.duration(it.remainingSeconds) + " · " + it.name
            }
            return WidgetText(
                updated = "lu à " + Format.clockAt(snapshot.updatedMillis, zone, now),
                total = Format.duration(snapshot.totalActiveSeconds),
                totalLabel = "d’écran aujourd’hui",
                next = next,
                quota = quota,
                message = null,
            )
        }
    }
}
