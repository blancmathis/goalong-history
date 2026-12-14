package ai.goalong.companion

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.ChangeStatus
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.WeeklyRange
import ai.goalong.companion.ui.ChangeText
import ai.goalong.companion.ui.ChangeTicket
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Règles et textes de « Demander une modification » (lot N). */
class ChangeTextTest {
    private val games = BlockList(
        id = "l5", name = "Jeux", mode = "block", protection = Protection.PASSWORD,
        ranges = listOf(
            WeeklyRange(listOf(6, 7), "10:00", "12:00", Protection.PASSWORD, "r1"),
            WeeklyRange(listOf(3), "22:00", "01:00", Protection.NONE, "r2"),
        ),
        apps = emptyList(), sites = emptyList(), quotaSecondsPerDay = 2700,
    )

    @Test fun typedDigitsBecomeAClock() {
        assertEquals("09:00", ChangeText.clock("0900"))
        assertEquals("23:59", ChangeText.clock("2359"))
        assertNull(ChangeText.clock("900"))
        assertNull(ChangeText.clock("0960"))
        assertNull(ChangeText.clock("2500"))
        assertNull(ChangeText.clock("09:0"))
        // « 24:00 » : pour la fin seulement.
        assertNull(ChangeText.clock("2400"))
        assertEquals("24:00", ChangeText.clock("2400", end = true))
        assertNull(ChangeText.clock("2401", end = true))
    }

    @Test fun aNewRangeNeedsADayAndTwoDifferentHours() {
        assertEquals("Choisissez au moins un jour.", ChangeText.rangeProblem(emptySet(), "0900", "1800"))
        assertNotNull(ChangeText.rangeProblem(setOf(1), "09", "1800"))
        assertEquals("Début : une heure de 00:00 à 23:59.", ChangeText.rangeProblem(setOf(1), "2400", "1800"))
        assertEquals("Fin : une heure de 00:00 à 24:00.", ChangeText.rangeProblem(setOf(1), "0900", "1875"))
        // Début = fin voudrait dire 24 h : refusé ici, « 00:00 à 24:00 » le dit sans erreur possible.
        assertNotNull(ChangeText.rangeProblem(setOf(1), "0900", "0900"))
        assertNull(ChangeText.rangeProblem(setOf(1), "0000", "2400"))
        assertNull(ChangeText.addRange(setOf(1), "0900", "0900", Protection.NONE))

        val change = ChangeText.addRange(setOf(5, 1, 3), "2230", "0700", Protection.PASSWORD)!!
        assertEquals(listOf(1, 3, 5), change.weekdays)
        assertEquals("22:30", change.start)
        assertEquals("07:00", change.end)
        assertEquals(Protection.PASSWORD, change.protection)
        // « Verrouillé » se crée sur le Mac seulement : jamais envoyé d’ici.
        assertEquals(Protection.NONE, ChangeText.addRange(setOf(1), "0900", "1000", Protection.LOCKED)!!.protection)
    }

    @Test fun theChangeIsSaidInPlainWords() {
        assertEquals("Retirer la plage week-end · 10:00–12:00", ChangeText.summary(ListChange.RemoveRange("r1"), games))
        assertEquals("Retirer la plage mer. · 22:00–01:00 le lendemain", ChangeText.summary(ListChange.RemoveRange("r2"), games))
        assertEquals("Retirer une plage", ChangeText.summary(ListChange.RemoveRange("r1"), null))
        assertEquals(
            "Ajouter la plage lun.–ven. · 09:00–18:00 (avec mot de passe)",
            ChangeText.summary(ListChange.AddRange(listOf(1, 2, 3, 4, 5), "09:00", "18:00", Protection.PASSWORD), games),
        )
        assertEquals("Quota du jour : 1 h au lieu de 45 min", ChangeText.summary(ListChange.SetQuota(3600), games))
        assertEquals("Quota du jour : 30 min", ChangeText.summary(ListChange.SetQuota(1800), games.copy(quotaSecondsPerDay = null)))
        assertEquals("Retirer le quota du jour", ChangeText.summary(ListChange.SetQuota(null), games))
    }

    @Test fun quotaStepsAndBounds() {
        assertEquals(50, ChangeText.nextQuota(45, up = true))
        assertEquals(40, ChangeText.nextQuota(45, up = false))
        assertEquals(50, ChangeText.nextQuota(47, up = true))
        assertEquals(45, ChangeText.nextQuota(47, up = false))
        assertEquals(75, ChangeText.nextQuota(60, up = true))
        assertEquals(55, ChangeText.nextQuota(60, up = false))
        assertEquals(210, ChangeText.nextQuota(180, up = true))
        assertEquals(165, ChangeText.nextQuota(180, up = false))
        assertEquals(5, ChangeText.nextQuota(5, up = false))
        assertEquals(720, ChangeText.nextQuota(720, up = true))
    }

    @Test fun moreAllowedTimeWeakensAndLessHardens() {
        assertTrue(ChangeText.quotaWeakens(2700, 60))
        assertFalse(ChangeText.quotaWeakens(2700, 30))
        assertFalse(ChangeText.quotaWeakens(2700, 45))
        // Créer un quota donne du temps permis : il affaiblit.
        assertTrue(ChangeText.quotaWeakens(null, 30))
        assertTrue(ChangeText.quotaHint(2700, 60, guarded = true).contains("vous validerez sur votre Mac"))
        assertTrue(ChangeText.quotaHint(2700, 30, guarded = true).contains("appliqué tout de suite"))
        assertEquals("C’est le quota actuel.", ChangeText.quotaHint(2700, 45, guarded = true))
        assertTrue(ChangeText.quotaHint(2700, 60, guarded = false).contains("si rien ne protège"))
        // Liste à plage verrouillée : plus de temps permis ne passe pas par une demande ; moins, si.
        assertTrue(ChangeText.quotaHint(2700, 60, guarded = true, locked = true).contains("impossible par une demande"))
        assertTrue(ChangeText.quotaHint(null, 30, guarded = false, locked = true).contains("impossible par une demande"))
        assertTrue(ChangeText.quotaHint(2700, 30, guarded = true, locked = true).contains("appliqué tout de suite"))
        assertFalse(ChangeText.hasLockedRange(games))
        assertTrue(ChangeText.hasLockedRange(games.copy(ranges = games.ranges + WeeklyRange(listOf(1), "22:30", "07:00", Protection.LOCKED, "r9"))))
        assertTrue(ChangeText.guarded(games))
        assertFalse(ChangeText.guarded(games.copy(protection = Protection.NONE, ranges = games.ranges.drop(1))))
    }

    @Test fun removingAPasswordRangeIsValidatedOnTheMac() {
        assertTrue(ChangeText.removeNeedsMac(games.ranges[0], games.protection))
        assertTrue(ChangeText.removeHint(games.ranges[0], games.protection).contains("vous validerez sur votre Mac"))
        assertFalse(ChangeText.removeNeedsMac(games.ranges[1], games.protection))
        assertTrue(ChangeText.removeHint(games.ranges[1], games.protection).contains("retirée tout de suite"))
        // Plage sans protection écrite (Mac plus ancien) : celle de la liste compte.
        assertTrue(ChangeText.removeNeedsMac(WeeklyRange(listOf(1), "09:00", "10:00", null, "r3"), Protection.PASSWORD))
    }

    @Test fun timeLeftOfTheMacWindow() {
        assertEquals("5\u00A0min", ChangeText.countdown(300))
        assertEquals("4\u00A0min\u00A032\u00A0s", ChangeText.countdown(272))
        assertEquals("1\u00A0min\u00A005\u00A0s", ChangeText.countdown(65))
        assertEquals("32\u00A0s", ChangeText.countdown(32))
        assertEquals("0\u00A0s", ChangeText.countdown(-4))
    }

    @Test fun everyEndOfARequestHasItsOwnWords() {
        fun ticket(status: String, asked: Boolean = true, cancelled: Boolean = false, message: String? = null) =
            ChangeTicket("l5", "Jeux", "Retirer la plage week-end · 10:00–12:00", "id", status, askedOnMac = asked, cancelled = cancelled, message = message)
        assertEquals("En attente sur votre Mac", ChangeText.ticketTitle(ticket(ChangeStatus.PENDING)))
        assertTrue(ChangeText.ticketText(ticket(ChangeStatus.PENDING)).startsWith("Validez sur votre Mac"))
        assertEquals("Acceptée sur votre Mac", ChangeText.ticketTitle(ticket(ChangeStatus.APPLIED)))
        assertEquals("Appliquée tout de suite", ChangeText.ticketTitle(ticket(ChangeStatus.APPLIED, asked = false)))
        assertEquals("Refusée sur votre Mac", ChangeText.ticketTitle(ticket(ChangeStatus.DECLINED)))
        assertEquals("Demande expirée", ChangeText.ticketTitle(ticket(ChangeStatus.EXPIRED)))
        assertEquals("Demande annulée", ChangeText.ticketTitle(ticket(ChangeStatus.EXPIRED, cancelled = true)))
        assertEquals("Acceptée, mais pas appliquée", ChangeText.ticketTitle(ticket(ChangeStatus.FAILED)))
        assertEquals("Demande introuvable sur le Mac", ChangeText.ticketTitle(ticket(ChangeText.LOST)))
        // Le texte du Mac est montré tel quel ; sans lui, un texte de repli.
        assertEquals("Refusé sur le Mac. Rien n’a changé.", ChangeText.ticketText(ticket(ChangeStatus.DECLINED, message = "Refusé sur le Mac. Rien n’a changé.")))
        assertTrue(ChangeText.ticketText(ticket(ChangeStatus.EXPIRED)).contains("Rien n’a changé"))
        assertTrue(ChangeText.ticketText(ticket(ChangeStatus.FAILED)).contains("Rien n’a changé"))
    }
}
