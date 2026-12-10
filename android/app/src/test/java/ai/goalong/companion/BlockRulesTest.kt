package ai.goalong.companion

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.BlockReason
import ai.goalong.companion.data.BlockRules
import ai.goalong.companion.data.FolioLayer
import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.GuardList
import ai.goalong.companion.data.GuardSnapshot
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.WeeklyRange
import ai.goalong.companion.ui.BlockInfo
import ai.goalong.companion.ui.BlockText
import ai.goalong.companion.ui.GuardText
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

class BlockRulesTest {
    private val zone = ZoneId.of("Europe/Paris")
    // Mercredi 9 décembre 2026.
    private fun at(h: Int, m: Int = 0, day: Int = 9): Long = LocalDateTime.of(2026, 12, day, h, m).atZone(zone).toInstant().toEpochMilli()

    private val tiktok = "com.zhiliaoapp.musically"
    private val insta = "com.instagram.android"

    private fun list(
        id: String = "l1",
        mode: String = ListMode.BLOCK,
        protection: String = Protection.PASSWORD,
        ranges: List<WeeklyRange> = listOf(WeeklyRange(listOf(1, 2, 3, 4, 5), "09:00", "18:00")),
        packages: Set<String> = setOf(tiktok, insta),
        macActive: Boolean = false,
        macUntil: Long? = null,
        paused: Long? = null,
        quota: Long? = null,
        remaining: Long? = null,
        localAtFetch: Long? = null,
    ) = GuardList(id, "Réseaux sociaux", mode, protection, ranges, packages, macActive, macUntil, paused, quota, remaining, localAtFetch)

    private fun snap(vararg lists: GuardList, fetchedAt: Long = at(8)) = GuardSnapshot(fetchedAt, "2026-12-09", zone.id, lists.toList())

    @Test fun plageEnCoursBloqueLesPaquetsDeLaListe() {
        val d = BlockRules.decide(snap(list()), tiktok, at(10))
        assertNotNull(d)
        assertEquals(BlockReason.RANGE, d!!.reason)
        assertEquals(at(18), d.untilMillis)
        assertEquals(Protection.PASSWORD, d.protection)
    }

    @Test fun horsPlageOuAutreAppRienNEstBloque() {
        assertNull(BlockRules.decide(snap(list()), tiktok, at(8, 59)))
        assertNull(BlockRules.decide(snap(list()), tiktok, at(18)))
        assertNull(BlockRules.decide(snap(list()), "com.android.chrome", at(10)))
        // Samedi 12 : pas dans les jours.
        assertNull(BlockRules.decide(snap(list()), tiktok, at(10, day = 12)))
    }

    @Test fun plageDeNuitFinitLeLendemain() {
        val nuit = list(ranges = listOf(WeeklyRange(listOf(3), "22:30", "07:00", Protection.LOCKED)))
        assertEquals(at(7, day = 10), BlockRules.decide(snap(nuit), tiktok, at(23))!!.untilMillis)
        // Jeudi 06:00 : la plage du mercredi soir court encore.
        val d = BlockRules.decide(snap(nuit), tiktok, at(6, day = 10))
        assertEquals(Protection.LOCKED, d!!.protection)
        assertNull(BlockRules.decide(snap(nuit), tiktok, at(22)))
    }

    @Test fun finA24hEtPlageDeVingtQuatreHeures() {
        val soir = list(ranges = listOf(WeeklyRange(listOf(3), "20:00", "24:00")))
        assertEquals(at(0, day = 10), BlockRules.decide(snap(soir), tiktok, at(23, 59))!!.untilMillis)
        val jour = list(ranges = listOf(WeeklyRange(listOf(3), "00:00", "00:00")))
        assertNotNull(BlockRules.decide(snap(jour), tiktok, at(13)))
    }

    @Test fun pauseEnCoursLaisseLAppJusquaSaFin() {
        val l = list(paused = at(10, 15))
        assertNull(BlockRules.decide(snap(l), tiktok, at(10, 5)))
        assertNotNull(BlockRules.decide(snap(l), tiktok, at(10, 15)))
    }

    @Test fun blocageLanceSurLeMacSuitSonHeureDeFin() {
        val l = list(ranges = emptyList(), macActive = true, macUntil = at(11))
        assertEquals(BlockReason.MAC, BlockRules.decide(snap(l), tiktok, at(10))!!.reason)
        assertNull(BlockRules.decide(snap(l), tiktok, at(11)))
    }

    @Test fun blocageDuMacSansHeureDeFinNEstCruQueTrenteMinutes() {
        val l = list(ranges = emptyList(), macActive = true)
        assertNotNull(BlockRules.decide(snap(l, fetchedAt = at(10)), tiktok, at(10, 29)))
        assertNull(BlockRules.decide(snap(l, fetchedAt = at(10)), tiktok, at(10, 31)))
    }

    @Test fun quotaEpuiseParLeTempsPasseDepuisLaLecture() {
        val l = list(ranges = emptyList(), protection = Protection.NONE, quota = 1800, remaining = 300, localAtFetch = 600)
        // 4 min de plus sur ce téléphone : il reste 1 min.
        assertNull(BlockRules.decide(snap(l), tiktok, at(10)) { 840 })
        val d = BlockRules.decide(snap(l), tiktok, at(10)) { 900 }
        assertEquals(BlockReason.QUOTA, d!!.reason)
        assertEquals(at(0, day = 10), d.untilMillis)
        // Le lendemain : quota neuf.
        assertNull(BlockRules.decide(snap(l), tiktok, at(10, day = 10)) { 900 })
    }

    @Test fun quotaDejaEpuiseSelonLeMacSansAccesAlUsage() {
        val l = list(ranges = emptyList(), quota = 1800, remaining = 0)
        assertEquals(BlockReason.QUOTA, BlockRules.decide(snap(l), insta, at(10))!!.reason)
        assertEquals(1500L, BlockRules.quotaRemaining(l.copy(quotaRemainingAtFetch = null), 300))
    }

    @Test fun autoriserSeulementCouvreLesAutresAppsMaisJamaisLesEssentiels() {
        val l = list(mode = ListMode.ALLOW_ONLY, packages = setOf("com.slack"))
        assertNotNull(BlockRules.decide(snap(l), tiktok, at(10)))
        assertNull(BlockRules.decide(snap(l), "com.slack", at(10)))
        assertNull(BlockRules.decide(snap(l), "com.android.settings", at(10)))
        assertNull(BlockRules.decide(snap(l), "com.google.android.dialer", at(10)))
        assertNull(BlockRules.decide(snap(l), "ai.goalong.companion", at(10)))
        assertNull(BlockRules.decide(snap(l), "com.mon.clavier", at(10), essentials = BlockRules.ESSENTIALS + "com.mon.clavier"))
    }

    @Test fun laListeLaPlusVerrouilleeGagne() {
        val mdp = list(id = "a", protection = Protection.PASSWORD)
        val verrou = list(id = "b", protection = Protection.LOCKED)
        assertEquals("b", BlockRules.decide(snap(mdp, verrou), tiktok, at(10))!!.listId)
    }

    @Test fun sansLectureOuSansPaquetRienNEstBloque() {
        assertNull(BlockRules.decide(null, tiktok, at(10)))
        assertNull(BlockRules.decide(snap(list(packages = emptySet())), tiktok, at(10)))
        assertNull(BlockRules.decide(snap(list()), null, at(10)))
    }

    @Test fun lectureDuMacJointeEtRelueTelleQuelle() {
        val today = GoalongJson.today(JSONObject("""
          {"day":"2026-12-09","totalActiveSeconds":0,"devices":[],
           "lists":[{"id":"l1","name":"Réseaux sociaux","mode":"block","protection":"password","activeNow":true,"activeUntil":"2026-12-09T18:00:00+01:00",
                     "quota":{"limitSeconds":3600,"usedSecondsTotal":2100,"remainingSeconds":1500},"pausedUntil":"2026-12-09T10:15:00+01:00"}]}
        """))
        val lists = listOf(BlockList("l1", "Réseaux sociaux", "block", "password",
            listOf(WeeklyRange(listOf(1, 2, 3, 4, 5), "09:00", "18:00", "password", "r1")), emptyList(), emptyList(), 3600, listOf(tiktok)))
        val s = GuardSnapshot.from(today, lists, at(10), zone) { 120 }
        val l = s.lists.single()
        assertEquals(1500L, l.quotaRemainingAtFetch)
        assertEquals(120L, l.localUsedAtFetch)
        assertEquals(at(10, 15), l.pausedUntilMillis)
        assertEquals(at(18), l.macActiveUntilMillis)
        assertTrue(l.macActive)
        assertEquals(s, GuardSnapshot.fromJson(s.toJson()))
        assertNull(GuardSnapshot.fromJson("{pas du json"))
    }

    @Test fun folioNeCompteQueSIlEstLEcranDAccueil() {
        assertTrue(FolioLayer.active("com.mccal.folio.dev", setOf("com.mccal.folio.dev")))
        assertFalse(FolioLayer.active("com.google.android.apps.nexuslauncher", setOf("com.mccal.folio.dev")))
        assertFalse(FolioLayer.active(null, emptySet()))
    }

    @Test fun textesDeLEcranDeBlocage() {
        val i = BlockInfo("TikTok", "l1", "Réseaux sociaux", ListMode.BLOCK, Protection.PASSWORD, BlockReason.RANGE, at(18))
        assertEquals("TikTok est bloquée", BlockText.title(i))
        assertEquals("Jusqu’à 18:00.", BlockText.until(i, at(10), zone))
        assertEquals("Jusqu’à demain 07:00.", BlockText.until(i.copy(untilMillis = at(7, day = 10)), at(23), zone))
        assertTrue(BlockText.protection(i).contains("mot de passe"))
        assertTrue(BlockText.protection(i.copy(protection = Protection.LOCKED)).contains("verrouillée"))
        assertTrue(BlockText.until(i.copy(reason = BlockReason.QUOTA), at(10), zone).contains("épuisé"))
        assertEquals("Jusqu’à la fin du blocage sur le Mac.", BlockText.until(i.copy(reason = BlockReason.MAC, untilMillis = null), at(10), zone))
        assertTrue(BlockText.title(i.copy(mode = ListMode.ALLOW_ONLY)).contains("n’est pas permise"))
        assertEquals("Actif. 2 listes du Mac s’appliquent à ce téléphone.", GuardText.active(2))
        // Au « vous », jamais de « tu ».
        listOf(BlockText.protection(i), GuardText.DISCLOSURE, GuardText.RESTRICTED, GuardText.FOLIO).forEach {
            assertFalse(it, Regex("\\b(tu|ton|ta|tes)\\b").containsMatchIn(it))
        }
    }
}
