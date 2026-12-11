package ai.goalong.companion

import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.ui.passwordFieldLabel
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Lot MP : chaque blocage du téléphone demande le même mot de passe que sur le Mac (le nommé, sinon le général). */
class PasswordNamesTest {
    private val today = """
    {"day":"2026-12-11","totalActiveSeconds":0,"devices":[],
     "lists":[
       {"id":"a","name":"Réseaux","mode":"block","protection":"password","activeNow":true,
        "passwordId":"6F1C","passwordName":"Soirée","passwordIds":["6F1C"]},
       {"id":"b","name":"Travail","mode":"block","protection":"password","activeNow":true,
        "passwordId":"general","passwordIds":["general"]},
       {"id":"c","name":"Mixte","mode":"block","protection":"password","activeNow":true,
        "passwordIds":["general","6F1C"]},
       {"id":"d","name":"Ancien Mac","mode":"block","protection":"password","activeNow":true}
     ]}
    """

    @Test fun todayCarriesTheNamedPasswordOfTheRunningBlock() {
        val (a, b, c, d) = GoalongJson.today(JSONObject(today)).lists
        assertEquals("6F1C", a.passwordId)
        assertEquals("Soirée", a.passwordName)
        assertEquals("Mot de passe « Soirée »", passwordFieldLabel(a))
        assertEquals("general", b.passwordId)
        assertNull(b.passwordName)
        assertEquals("Mot de passe Goalong", passwordFieldLabel(b))
        assertFalse(a.twoPasswordsNow)
        assertFalse(b.twoPasswordsNow)
        assertTrue("deux mots de passe en cours : levée sur le Mac", c.twoPasswordsNow)
        assertFalse("un Mac ancien n’envoie rien : un seul champ, le général", d.twoPasswordsNow)
        assertEquals("Mot de passe Goalong", passwordFieldLabel(d))
    }

    @Test fun aBlankNameFallsBackToTheGeneralLabel() {
        val list = GoalongJson.listToday(JSONObject("""{"id":"a","name":"R","mode":"block","protection":"password",
            "activeNow":true,"passwordId":"6F1C","passwordName":"  "}"""))
        assertNull(list.passwordName)
        assertEquals("Mot de passe Goalong", passwordFieldLabel(list))
    }

    @Test fun blockListsNameThePasswordOfEachRange() {
        val json = """{"lists":[{"id":"a","name":"Réseaux","mode":"block","protection":"password","apps":[],"sites":[],
            "passwordIds":["general","6F1C"],
            "ranges":[{"weekdays":[1],"start":"09:00","end":"12:00","lock":"password","passwordId":"general"},
                      {"weekdays":[1],"start":"20:00","end":"23:00","lock":"password","passwordId":"6F1C","passwordName":"Soirée"},
                      {"weekdays":[2],"start":"09:00","end":"10:00"}]}]}"""
        val list = GoalongJson.blockLists(JSONObject(json)).single()
        assertEquals(listOf("general", "6F1C"), list.passwordIds)
        val (morning, evening, plain) = list.ranges
        assertEquals("general", morning.passwordId)
        assertNull(morning.passwordName)
        assertEquals("Soirée", evening.passwordName)
        assertNull(plain.passwordId)
    }
}
