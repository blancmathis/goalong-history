package ai.goalong.companion

import ai.goalong.companion.ui.Format
import ai.goalong.companion.ui.formatCodeInput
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
        assertEquals(null, Format.clock("n'importe quoi", zone, now))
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
