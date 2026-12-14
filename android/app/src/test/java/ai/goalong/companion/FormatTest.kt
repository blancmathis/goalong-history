package ai.goalong.companion

import ai.goalong.companion.ui.Format
import ai.goalong.companion.ui.formatCodeInput
import ai.goalong.companion.ui.modeText
import ai.goalong.companion.ui.protectionText
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

class FormatTest {
    @Test fun durations() {
        assertEquals("0 min", Format.duration(0))
        assertEquals("45 min", Format.duration(2700))
        assertEquals("1 h", Format.duration(3600))
        assertEquals("1 h 01", Format.duration(3660))
        assertEquals("3 h 12", Format.duration(11520))
    }

    @Test fun weekdays() {
        assertEquals("lun.–ven.", Format.weekdays(listOf(1, 2, 3, 4, 5)))
        assertEquals("week-end", Format.weekdays(listOf(7, 6)))
        assertEquals("tous les jours", Format.weekdays((1..7).toList()))
        assertEquals("lun., mer.", Format.weekdays(listOf(3, 1)))
    }

    @Test fun clockRelativeToToday() {
        val zone = ZoneId.of("Europe/Paris")
        val now = ZonedDateTime.of(2026, 12, 9, 12, 0, 0, 0, zone)
        assertEquals("14:45", Format.clock("2026-12-09T14:45:00+01:00", zone, now))
        assertEquals("14:45", Format.clock("2026-12-09T13:45:00Z", zone, now))
        assertEquals("demain 07:00", Format.clock("2026-12-10T07:00:00+01:00", zone, now))
        assertEquals(null, Format.clock("n’importe quoi", zone, now))
    }

    @Test fun waits() {
        assertEquals("1\u00A0s", Format.wait(1))
        assertEquals("42\u00A0s", Format.wait(42))
        assertEquals("1\u00A0min", Format.wait(60))
        assertEquals("2\u00A0min", Format.wait(61))
        assertEquals("1\u00A0h", Format.wait(3600))
        assertEquals("23\u00A0h\u00A058", Format.wait(86_280))
        assertEquals("24\u00A0h", Format.wait(86_400))
    }

    @Test fun retryInSaysWhenForLongWaits() {
        val zone = ZoneId.of("Europe/Paris")
        val now = ZonedDateTime.of(2026, 12, 9, 14, 34, 0, 0, zone)
        assertEquals("Réessayez dans 42\u00A0s.", Format.retryIn(42, now.plusSeconds(42).toInstant().toEpochMilli(), zone, now))
        assertEquals("Réessayez dans 12\u00A0min.", Format.retryIn(720, null, zone, now))
        // 5 mots de passe faux : jusqu’à 24 h d’attente.
        assertEquals(
            "Réessayez dans 23\u00A0h\u00A058 (demain 14:32).",
            Format.retryIn(86_280, now.plusSeconds(86_280).toInstant().toEpochMilli(), zone, now),
        )
        assertEquals("Réessayez dans 2\u00A0h (16:34).", Format.retryIn(7200, now.plusSeconds(7200).toInstant().toEpochMilli(), zone, now))
    }

    @Test fun limitDescriptionsFollowTheContent() {
        // Revue (détail 05, 11) : pas de « Bloque des apps et des sites » pour une limite d’un seul site.
        assertEquals("Bloque un site", modeText("block", apps = 0, sites = 1))
        assertEquals("Bloque des sites", modeText("block", apps = 0, sites = 2))
        assertEquals("Bloque une app", modeText("block", apps = 1, sites = 0))
        assertEquals("Bloque des apps et des sites", modeText("block", apps = 1, sites = 2))
        assertEquals("Bloque des apps et des sites", modeText("block"))
        assertEquals("Bloque tous les sites", modeText("block", apps = 0, sites = 1, allSites = true))
        assertEquals("Autorise seulement quelques apps et sites", modeText("allowOnly", apps = 2, sites = 1))
        assertEquals("Autorise seulement quelques apps", modeText("allowOnly", apps = 2, sites = 0))
        assertEquals("Se lève avec le mot de passe", protectionText("password"))
        assertEquals("Verrouillée", protectionText("locked"))
        assertEquals("Sans protection", protectionText("none"))
    }

    @Test fun dayTitleAndMinutes() {
        assertEquals("Mercredi 9 décembre", Format.dayTitle("2026-12-09"))
        assertEquals("09:05", Format.minuteOfDay(545))
    }

    @Test fun codeInput() {
        assertEquals("ABCD-EFGH", formatCodeInput("abcdefgh"))
        assertEquals("ABCD-EFGH", formatCodeInput("ab cd-ef gh 99"))
        assertEquals("ABC", formatCodeInput("a0b1cOI"))
    }
}
