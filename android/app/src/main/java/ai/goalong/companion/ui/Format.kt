package ai.goalong.companion.ui

import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Textes en français : durées, heures, jours. Pur Kotlin : testé sur la JVM. */
object Format {
    private val FR = Locale.FRENCH
    private val HM = DateTimeFormatter.ofPattern("HH:mm", FR)
    private val DAY_MONTH = DateTimeFormatter.ofPattern("d MMM", FR)
    private val DAY_TITLE = DateTimeFormatter.ofPattern("EEEE d MMMM", FR)
    private val SHORT_DAYS = listOf("lun.", "mar.", "mer.", "jeu.", "ven.", "sam.", "dim.")

    /** 0 → « 0 min », 2700 → « 45 min », 3600 → « 1 h », 11520 → « 3 h 12 ». */
    fun duration(seconds: Long): String {
        val minutes = (seconds.coerceAtLeast(0) + 30) / 60
        if (minutes < 60) return "$minutes min"
        val h = minutes / 60
        val m = minutes % 60
        return if (m == 0L) "$h h" else "$h h " + m.toString().padStart(2, '0')
    }

    fun parse(iso: String?): ZonedDateTime? =
        iso?.let { runCatching { OffsetDateTime.parse(it).toZonedDateTime() }.getOrNull() }

    /** « 14:30 » aujourd’hui, « demain 08:00 », sinon « 12 déc. 08:00 », dans le fuseau du téléphone. */
    fun clock(iso: String?, zone: ZoneId = ZoneId.systemDefault(), now: ZonedDateTime = ZonedDateTime.now(zone)): String? {
        val t = parse(iso)?.withZoneSameInstant(zone) ?: return null
        return relative(t, now)
    }

    /** Comme clock, pour une heure en millisecondes. */
    fun clockAt(millis: Long, zone: ZoneId = ZoneId.systemDefault(), now: ZonedDateTime = ZonedDateTime.now(zone)): String =
        relative(Instant.ofEpochMilli(millis).atZone(zone), now)

    private fun relative(t: ZonedDateTime, now: ZonedDateTime): String {
        val day = t.toLocalDate()
        val today = now.toLocalDate()
        return when (day) {
            today -> t.format(HM)
            today.plusDays(1) -> "demain " + t.format(HM)
            today.minusDays(1) -> "hier " + t.format(HM)
            else -> t.format(DAY_MONTH) + " " + t.format(HM)
        }
    }

    /** Attente, arrondie vers le haut : 42 → « 42 s », 61 → « 2 min », 86 280 → « 23 h 58 », 86 400 → « 24 h ». */
    fun wait(seconds: Long): String {
        val s = seconds.coerceAtLeast(0)
        if (s < 60) return "$s\u00A0s"
        val minutes = (s + 59) / 60
        if (minutes < 60) return "$minutes\u00A0min"
        val h = minutes / 60
        val m = minutes % 60
        return if (m == 0L) "$h\u00A0h" else "$h\u00A0h\u00A0" + m.toString().padStart(2, '0')
    }

    /** « Réessayez dans 42 s. » ; pour une heure ou plus, l’heure du nouvel essai en plus : « … 23 h 58 (demain 14:32). » */
    fun retryIn(
        waitSeconds: Long,
        retryAtMillis: Long?,
        zone: ZoneId = ZoneId.systemDefault(),
        now: ZonedDateTime = ZonedDateTime.now(zone),
    ): String {
        val at = retryAtMillis?.takeIf { waitSeconds >= 3600 }?.let { clockAt(it, zone, now) }
        return "Réessayez dans " + wait(waitSeconds) + (at?.let { " ($it)." } ?: ".")
    }

    /** « 2026-12-09 » → « Mercredi 9 décembre ». */
    fun dayTitle(day: String?): String {
        val d = day?.let { runCatching { LocalDate.parse(it) }.getOrNull() } ?: return "Aujourd’hui"
        return d.format(DAY_TITLE).replaceFirstChar { it.titlecase(FR) }
    }

    fun minuteOfDay(minute: Int): String {
        val m = minute.coerceIn(0, 1440)
        return (m / 60).toString().padStart(2, '0') + ":" + (m % 60).toString().padStart(2, '0')
    }

    /** Jours ISO (1 = lundi) : « tous les jours », « lun.–ven. », « week-end », « lun., mer. ». */
    fun weekdays(days: List<Int>): String {
        val set = days.filter { it in 1..7 }.toSortedSet()
        if (set.isEmpty()) return "aucun jour"
        if (set.size == 7) return "tous les jours"
        if (set == sortedSetOf(6, 7)) return "week-end"
        val list = set.toList()
        val contiguous = list.zipWithNext().all { (a, b) -> b == a + 1 }
        if (contiguous && list.size >= 3) return SHORT_DAYS[list.first() - 1] + "–" + SHORT_DAYS[list.last() - 1]
        return list.joinToString(", ") { SHORT_DAYS[it - 1] }
    }

    /** « à l’instant », « il y a 5 min », « il y a 2 h », sinon l’heure. */
    fun ago(millis: Long, nowMillis: Long = System.currentTimeMillis()): String {
        val s = (nowMillis - millis) / 1000
        return when {
            s < 60 -> "à l’instant"
            s < 3600 -> "il y a " + (s / 60) + " min"
            s < 86_400 -> "il y a " + (s / 3600) + " h"
            else -> "il y a " + (s / 86_400) + " j"
        }
    }
}
