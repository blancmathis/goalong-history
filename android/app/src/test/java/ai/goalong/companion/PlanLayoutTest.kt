package ai.goalong.companion

import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.ui.PlanBadge
import ai.goalong.companion.ui.PlanLayout
import ai.goalong.companion.ui.PlanRowKind
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** « À faire » : le plan de GET /v1/plan rangé par état (en cours, aujourd’hui, faites, de côté). */
class PlanLayoutTest {
    private fun sections(json: String) = PlanLayout.sections(GoalongJson.plan(JSONObject(json)))

    @Test fun activeSlotCarriesItsAction() {
        val s = sections("""{"day":"2026-12-09",
          "items":[{"id":"a1","title":"Relire le diff","project":"Goalong","estimateMinutes":45,"status":"open","nextAction":"Ouvrir les captures","doneWhen":"Revue écrite"},
                   {"id":"a2","title":"Préparer la démo","status":"open","nextAction":"Lister les écrans","doneWhen":"Démo prête"}],
          "agenda":[{"id":"s1","title":"Travail profond","start":"14:00","end":"15:30","state":"active","fixed":false,"itemId":"a1"}],
          "processes":[]}""")
        val row = s.now.single()
        assertEquals(PlanRowKind.SLOT, row.kind)
        assertEquals("Relire le diff", row.title)
        assertEquals(840, row.startMinute)
        assertEquals(930, row.endMinute)
        // Le titre de la plage, différent de celui de l’action, reste lisible.
        assertEquals(listOf("Travail profond", "Goalong", "45 min"), row.meta)
        assertEquals("Ouvrir les captures", row.nextAction)
        assertEquals("Revue écrite", row.doneWhen)
        // L’action n’est pas écrite une seconde fois ; l’autre attend dans « Aujourd’hui », sans « Fini quand ».
        val other = s.today.single()
        assertEquals("Préparer la démo", other.title)
        assertEquals(PlanRowKind.ITEM, other.kind)
        assertEquals("Lister les écrans", other.nextAction)
        assertNull(other.doneWhen)
        assertNull(other.startMinute)
    }

    @Test fun slotsGoToTheSectionOfTheirState() {
        val s = sections("""{"day":"2026-12-09","items":[],
          "agenda":[{"id":"u","title":"Appeler","start":"08:00","end":"08:30","state":"unscheduled","fixed":false},
                    {"id":"d","title":"Matin","start":"09:00","end":"11:00","state":"done","fixed":false},
                    {"id":"k","title":"Marche","start":"12:00","end":"12:30","state":"skipped","fixed":false},
                    {"id":"p","title":"Sport","start":"18:00","end":"19:00","state":"planned","fixed":true}],
          "processes":[]}""")
        assertTrue(s.now.isEmpty())
        assertEquals(listOf("Matin"), s.done.map { it.title })
        assertEquals(listOf("Marche"), s.aside.map { it.title })
        assertEquals(listOf("reporté"), s.aside.single().meta)
        // « À replacer » n’a plus d’heure valable : après les plages à l’heure, sans heure.
        assertEquals(listOf("Sport", "Appeler"), s.today.map { it.title })
        assertEquals(1080, s.today[0].startMinute)
        assertNull(s.today[1].startMinute)
        assertEquals(PlanBadge.UNSCHEDULED, s.today[1].badge)
    }

    @Test fun doneSlotDoesNotHideAnOpenAction() {
        val s = sections("""{"day":"2026-12-09",
          "items":[{"id":"a1","title":"Écrire","status":"open"},{"id":"a2","title":"Courses","status":"done"}],
          "agenda":[{"id":"s1","title":"Bloc du matin","start":"09:00","end":"11:00","state":"done","fixed":false,"itemId":"a1"},
                    {"id":"s2","title":"Midi","start":"12:00","end":"12:30","state":"done","fixed":false,"itemId":"a2"}],
          "processes":[]}""")
        // La plage est passée, l’action reste à faire : deux lignes, chacune à sa place.
        assertEquals(listOf("Écrire"), s.today.map { it.title })
        assertEquals(listOf("Bloc du matin", "Courses"), s.done.map { it.title })
        assertEquals(listOf("Midi"), s.done[1].meta)
        assertNull(s.done[1].nextAction)
    }

    @Test fun processesThatWaitForYouComeFirst() {
        val s = sections("""{"day":"2026-12-09","items":[],"agenda":[],
          "processes":[{"id":"r","title":"Build","project":"Goalong","status":"running","question":"ignorée"},
                       {"id":"w","title":"Lot B","status":"waitingForYou","question":"Installer ?"},
                       {"id":"v","title":"Lot C","status":"readyForReview"},
                       {"id":"f","title":"Lot D","status":"failed"},
                       {"id":"q","title":"Lot E","status":"queued"},
                       {"id":"d","title":"Lot F","status":"done"},
                       {"id":"c","title":"Lot G","status":"cancelled"}]}""")
        assertEquals(listOf("Lot B", "Lot C", "Lot D", "Build"), s.now.map { it.title })
        assertEquals(listOf(PlanBadge.WAITING, PlanBadge.REVIEW, PlanBadge.BLOCKED, null), s.now.map { it.badge })
        assertEquals("Installer ?", s.now[0].question)
        // Contrat : « question » seulement si le processus attend une réponse.
        assertNull(s.now[3].question)
        assertEquals(listOf("En parallèle", "Goalong"), s.now[3].meta)
        assertEquals(PlanBadge.QUEUED, s.today.single().badge)
        assertEquals(listOf("Lot F"), s.done.map { it.title })
        assertEquals(listOf("En parallèle", "annulé"), s.aside.single().meta)
        assertTrue(s.now.all { it.kind == PlanRowKind.PROCESS })
    }

    @Test fun progressCountsOnlyActionsThatStillMatter() {
        val s = sections("""{"day":"2026-12-09",
          "items":[{"id":"a1","title":"Un","status":"open"},{"id":"a2","title":"Deux","status":"done"},
                   {"id":"a3","title":"Trois","status":"moved"},{"id":"a4","title":"Quatre","status":"dropped"}],
          "agenda":[],"processes":[]}""")
        assertEquals(1, s.doneItems)
        assertEquals(2, s.countedItems)
        assertEquals(listOf(listOf("reportée"), listOf("abandonnée")), s.aside.map { it.meta })
        assertEquals("1 action faite sur 2", PlanLayout.progressText(1, 2))
        assertEquals("0 action faite sur 2", PlanLayout.progressText(0, 2))
        assertEquals("2 actions faites sur 2", PlanLayout.progressText(2, 2))
    }

    @Test fun emptyPlanAndMissingFields() {
        assertTrue(sections("""{"day":"2026-12-09","items":[],"agenda":[],"processes":[]}""").isEmpty)
        // Champs absents ou vides : pas de plantage, un titre de repli, des clés distinctes.
        val s = sections("""{"day":"2026-12-09","items":[{"title":""},{"title":"  "}],
          "agenda":[{"start":"10:00","end":"11:00","state":"planned","itemId":"inconnu"}],"processes":[{"status":"running"}]}""")
        assertFalse(s.isEmpty)
        assertEquals(listOf("Sans titre", "Sans titre", "Sans titre"), s.today.map { it.title })
        assertEquals(3, s.today.map { it.key }.toSet().size)
        assertEquals("Sans titre", s.now.single().title)
    }
}
