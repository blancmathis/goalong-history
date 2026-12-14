package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.Protection
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Demande de modification d’une liste (journal du contrat, 2026-12-09 22:25Z) : ce que le téléphone envoie et lit. */
class ChangeApiTest {
    private var reply: (TinyHttpServer.Request) -> Response = { Response(200, "{}") }
    private val server = TinyHttpServer { reply(it) }
    private val id = "7B0D8024-4D51-4EC6-B43A-D6ED6C843FBC"

    @After fun close() = server.close()

    private fun api() = GoalongApi("127.0.0.1", server.port, "jeton-de-test", TestGates.direct)

    private fun expectError(block: () -> Unit): GoalongApiException {
        try { block() } catch (e: GoalongApiException) { return e }
        fail("GoalongApiException attendue"); throw AssertionError()
    }

    @Test fun addRangeIsSentWithoutAnyPassword() {
        reply = { Response(200, """{"status":"applied","requestId":"$id"}""") }
        val result = api().requestChange("list-1", ListChange.AddRange(listOf(5, 1, 1, 3), "09:00", "18:00", Protection.PASSWORD))
        assertEquals("applied", result.status)
        assertFalse(result.pending)
        val sent = server.requests.single()
        assertEquals("POST", sent.method)
        assertEquals("/v1/requests", sent.path)
        val body = JSONObject(sent.body)
        assertEquals("change", body.getString("kind"))
        assertEquals("list-1", body.getString("listId"))
        // Le mot de passe se tape sur le Mac : le Mac refuse (400) une demande qui en porte un.
        assertFalse(body.has("password"))
        val change = body.getJSONObject("change")
        assertFalse(change.has("password"))
        assertEquals("addRange", change.getString("type"))
        assertEquals("[1,3,5]", change.getJSONArray("weekdays").toString())
        assertEquals("09:00", change.getString("start"))
        assertEquals("18:00", change.getString("end"))
        assertEquals("password", change.getString("protection"))
    }

    @Test fun removeRangeAndQuotaBodies() {
        reply = { Response(200, """{"status":"applied","requestId":"$id"}""") }
        api().requestChange("list-1", ListChange.RemoveRange("9a000000-0000-4000-8000-000000000101"))
        api().requestChange("list-1", ListChange.SetQuota(2700))
        api().requestChange("list-1", ListChange.SetQuota(null))
        val (remove, quota, none) = server.requests.map { JSONObject(it.body).getJSONObject("change") }
        assertEquals("removeRange", remove.getString("type"))
        assertEquals("9a000000-0000-4000-8000-000000000101", remove.getString("rangeId"))
        assertEquals("setQuota", quota.getString("type"))
        assertEquals(2700, quota.getInt("quotaSecondsPerDay"))
        // « null » est écrit : sans la clé, le Mac répond 400.
        assertTrue(none.has("quotaSecondsPerDay") && none.isNull("quotaSecondsPerDay"))
    }

    @Test fun aChangeThatWeakensComesBackPendingWithTheTimeLeft() {
        reply = { Response(202, """{"status":"pending","requestId":"$id","secondsLeft":300}""") }
        val result = api().requestChange("list-1", ListChange.SetQuota(3600))
        assertTrue(result.pending)
        assertEquals(id, result.requestId)
        assertEquals(300, result.secondsLeft)
    }

    @Test fun aPendingAnswerWithoutAnIdIsUnreadable() {
        reply = { Response(202, """{"status":"pending","secondsLeft":300}""") }
        assertEquals("badResponse", expectError { api().requestChange("list-1", ListChange.SetQuota(3600)) }.code)
    }

    @Test fun statusAndCancelUseTheRequestPath() {
        reply = { r ->
            if (r.path.endsWith("/cancel")) {
                Response(200, """{"requestId":"$id","kind":"change","listId":"L","status":"expired","message":"Demande annulée depuis le téléphone. Rien n’a changé."}""")
            } else {
                Response(200, """{"requestId":"$id","kind":"change","listId":"L","status":"pending","secondsLeft":271}""")
            }
        }
        val read = api().changeStatus(id)!!
        assertTrue(read.pending)
        assertEquals(271, read.secondsLeft)
        assertEquals("L", read.listId)
        val cancelled = api().cancelChange(id)!!
        assertEquals("expired", cancelled.status)
        assertEquals("Demande annulée depuis le téléphone. Rien n’a changé.", cancelled.message)
        val (get, post) = server.requests
        assertEquals("GET", get.method)
        assertEquals("/v1/requests/$id", get.path)
        assertEquals("POST", post.method)
        assertEquals("/v1/requests/$id/cancel", post.path)
        assertEquals("{}", post.body)
        assertEquals("application/json", post.headers["content-type"])
    }

    @Test fun aRequestTheMacForgotIsNull() {
        reply = { Response(404, """{"error":"notFound","message":"Demande inconnue sur le Mac : relisez la liste pour connaître son état."}""") }
        assertNull(api().changeStatus(id))
        assertNull(api().cancelChange(id))
    }

    @Test fun anIdThatIsNotAUuidNeverEntersThePath() {
        assertEquals("badRequest", expectError { api().changeStatus("../status") }.code)
        assertEquals("badRequest", expectError { api().cancelChange("$id/../../pair") }.code)
        assertTrue(server.requests.isEmpty())
    }

    @Test fun refusalsKeepTheMacMessageAndTheWait() {
        reply = { Response(403, """{"error":"locked","message":"« Sas de nuit » ne s’affaiblit pas par une demande. Rien n’a changé."}""") }
        val locked = expectError { api().requestChange("l", ListChange.SetQuota(3600)) }
        assertEquals("locked", locked.code)
        assertEquals("« Sas de nuit » ne s’affaiblit pas par une demande. Rien n’a changé.", locked.message)
        reply = { Response(429, """{"error":"throttled","message":"Une autre demande est ouverte sur le Mac.","retryAfterSeconds":212}""") }
        val wait = expectError { api().requestChange("l", ListChange.SetQuota(3600)) }
        assertEquals("throttled", wait.code)
        assertEquals(212, wait.retryAfterSeconds)
    }

    @Test fun eachRangeCarriesItsId() {
        val lists = GoalongJson.blockLists(JSONObject("""{"lists":[{"id":"a","name":"Jeux","mode":"block","protection":"password",
            "ranges":[{"id":"9a000000-0000-4000-8000-000000000501","weekdays":[6,7],"start":"10:00","end":"12:00","protection":"password"},
                      {"weekdays":[3],"start":"20:00","end":"21:00"}],"apps":[],"sites":[]}]}"""))
        assertEquals("9a000000-0000-4000-8000-000000000501", lists.single().ranges[0].id)
        // Mac d’avant le lot M : pas d’identifiant, la plage ne se retire pas d’ici.
        assertNull(lists.single().ranges[1].id)
    }
}
