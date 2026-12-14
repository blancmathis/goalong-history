package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.RequestKind
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

class GoalongApiTest {
    private var reply: (TinyHttpServer.Request) -> Response = { Response(200, "{}") }
    private val server = TinyHttpServer { reply(it) }

    @After fun close() = server.close()

    private fun api(token: String? = "jeton-de-test") = GoalongApi("127.0.0.1", server.port, token, TestGates.direct)

    private fun expectError(block: () -> Unit): GoalongApiException {
        try { block() } catch (e: GoalongApiException) { return e }
        fail("GoalongApiException attendue"); throw AssertionError()
    }

    @Test fun pairSendsContractBodyWithoutBearer() {
        reply = { Response(200, """{"deviceToken":"abc_DEF-123","macId":"m1","macName":"MacBook de Mathis","goalongVersion":"0.6.90","linkVersion":1}""") }
        val result = api(token = null).pair("ABCDEFGH", "4f1c2a8e-0000-4000-8000-000000000001", "Pixel 11", "0.1.0")
        assertEquals("abc_DEF-123", result.deviceToken)
        assertEquals("MacBook de Mathis", result.macName)
        val r = server.requests.single()
        assertEquals("POST", r.method)
        assertEquals("/v1/pair", r.path)
        assertNull(r.headers["authorization"])
        val body = JSONObject(r.body)
        assertEquals("ABCDEFGH", body.getString("code"))
        assertEquals("android", body.getString("platform"))
        assertEquals("4f1c2a8e-0000-4000-8000-000000000001", body.getString("deviceId"))
        assertEquals("Pixel 11", body.getString("deviceName"))
        assertEquals("0.1.0", body.getString("appVersion"))
    }

    @Test fun wrongPairCodeIsNotPairedWithAttempts() {
        reply = { Response(401, """{"error":"notPaired","message":"Code faux.","remainingAttempts":3}""") }
        val e = expectError { api(token = null).pair("ABCDEFGH", "d", "Pixel", "0.1.0") }
        assertEquals("notPaired", e.code)
        assertEquals(401, e.httpStatus)
        assertEquals(3, e.remainingAttempts)
        assertEquals("Code faux.", e.message)
    }

    @Test fun postSendsContentLengthAndConnectionClose() {
        reply = { Response(200, """{"accepted":true,"quotas":[]}""") }
        api().sendUsage(JSONObject().put("schema", 1))
        val r = server.requests.single()
        assertEquals(r.body.toByteArray(Charsets.UTF_8).size.toString(), r.headers["content-length"])
        assertNull(r.headers["transfer-encoding"])
    }

    @Test fun statusSendsBearerToken() {
        reply = { Response(200, """{"macName":"Mac","goalongVersion":"0.6.90","linkVersion":1,"now":"2026-12-09T01:02:03+01:00","timeZone":"Europe/Paris","device":{"id":"d1","name":"Pixel","lastSeen":"2026-12-09T01:00:00+01:00"}}""") }
        val status = api().status()
        assertEquals("Bearer jeton-de-test", server.requests.single().headers["authorization"])
        assertEquals("2026-12-09", GoalongApi.macDay(status))
        assertEquals("Pixel", status.device?.name)
    }

    @Test fun todayPassesTheMacDay() {
        reply = { Response(200, """{"day":"2026-12-09","devices":[],"totalActiveSeconds":0,"lists":[]}""") }
        api().today("2026-12-09")
        assertEquals("day=2026-12-09", server.requests.single().query)
        api().today("pas-un-jour")
        assertNull(server.requests[1].query)
    }

    @Test fun pauseAndStopOnceBodies() {
        reply = { Response(200, """{"status":"applied","pausedUntil":"2026-12-09T14:45:00+01:00"}""") }
        val result = api().request(RequestKind.PAUSE_15, "list-1", "test123")
        assertEquals("2026-12-09T14:45:00+01:00", result.pausedUntil)
        val pause = JSONObject(server.requests[0].body)
        assertEquals("pause", pause.getString("kind"))
        assertEquals(15, pause.getInt("minutes"))
        assertEquals("list-1", pause.getString("listId"))
        assertEquals("test123", pause.getString("password"))
        api().request(RequestKind.STOP_ONCE, "list-1", "test123")
        val stop = JSONObject(server.requests[1].body)
        assertEquals("stopOnce", stop.getString("kind"))
        assertFalse(stop.has("minutes"))
    }

    @Test fun wrongPasswordKeepsServerMessageAndAttempts() {
        reply = { Response(403, """{"error":"wrongPassword","message":"Mot de passe incorrect.","remainingAttempts":2}""") }
        val e = expectError { api().request(RequestKind.PAUSE_5, "l", "Test123") }
        assertEquals("wrongPassword", e.code)
        assertEquals(403, e.httpStatus)
        assertEquals("Mot de passe incorrect.", e.message)
        assertEquals(2, e.remainingAttempts)
    }

    @Test fun throttledCarriesRetryAfter() {
        reply = { Response(429, """{"error":"throttled","message":"Trop d’essais.","retryAfterSeconds":42}""") }
        val e = expectError { api().request(RequestKind.PAUSE_5, "l", "x") }
        assertEquals("throttled", e.code)
        assertEquals(42, e.retryAfterSeconds)
    }

    @Test fun retryAfterHeaderIsAFallback() {
        reply = { Response(429, "", mapOf("Retry-After" to "30")) }
        val e = expectError { api().status() }
        assertEquals("throttled", e.code)
        assertEquals(30, e.retryAfterSeconds)
        assertTrue(e.message.isNotBlank())
    }

    @Test fun removedDeviceIsUnauthorized() {
        reply = { Response(401, """{"error":"unauthorized","message":"Appareil inconnu."}""") }
        assertEquals("unauthorized", expectError { api().status() }.code)
    }

    @Test fun removedDeviceIsUnauthorizedOnPostToo() {
        reply = { Response(401, """{"error":"unauthorized","message":"Appareil inconnu."}""") }
        assertEquals("unauthorized", expectError { api().sendUsage(JSONObject().put("schema", 1)) }.code)
    }

    @Test fun missingPlanIsNull() {
        reply = { Response(404, """{"error":"notFound","message":"Pas de plan."}""") }
        assertNull(api().plan("2026-12-09"))
    }

    @Test fun lockedListError() {
        reply = { Response(403, """{"error":"locked","message":"Liste verrouillée."}""") }
        assertEquals("locked", expectError { api().request(RequestKind.STOP_ONCE, "l", "x") }.code)
    }

    @Test fun usageUploadReadsQuotaShares() {
        reply = { Response(200, """{"accepted":true,"quotas":[{"listId":"q1","otherDevicesUsedSeconds":1200,"asOf":"2026-12-09T14:00:00+01:00"}]}""") }
        val report = JSONObject().put("schema", 1)
        val result = api().sendUsage(report)
        assertTrue(result.accepted)
        assertEquals(1200L, result.quotas.single().otherDevicesUsedSeconds)
        assertEquals("/v1/device-usage", server.requests.single().path)
        assertEquals(1, JSONObject(server.requests.single().body).getInt("schema"))
    }

    @Test fun garbageBodyIsABadResponse() {
        reply = { Response(200, "pas du json") }
        assertEquals("badResponse", expectError { api().status() }.code)
    }

    // ---- Journal du contrat, 2026-12-09 05:15Z et 05:26Z ----

    @Test fun everyRequestCarriesTheExactHostJsonTypeAndNeverAnOrigin() {
        reply = { Response(200, """{"deviceToken":"abc","accepted":true,"status":"applied"}""") }
        api().status()
        api().sendUsage(JSONObject().put("schema", 1))
        api().request(RequestKind.PAUSE_5, "l", "test123")
        api(token = null).pair("ABCDEFGH", "d", "Pixel", "0.1.0")
        assertEquals(4, server.requests.size)
        server.requests.forEach { r ->
            assertEquals("Host = hôte:port du QR", "127.0.0.1:" + server.port, r.headers["host"])
            assertNull("jamais d’Origin", r.headers["origin"])
            assertEquals("une requête par connexion", "close", r.headers["connection"]?.lowercase())
            assertNull(r.headers["transfer-encoding"])
            if (r.method == "POST") assertEquals("application/json", r.headers["content-type"])
        }
    }

    @Test fun tooLargeAnswerFromTheMacIsRead() {
        reply = { Response(413, """{"error":"tooLarge","message":"Corps trop grand (8 Ko au plus)."}""") }
        val e = expectError { api().request(RequestKind.PAUSE_5, "l", "x") }
        assertEquals("tooLarge", e.code)
        assertEquals(413, e.httpStatus)
        reply = { Response(413, "") }
        assertEquals("tooLarge", expectError { api().status() }.code)
    }

    @Test fun aBodyOver8KoNeverLeavesThePhone() {
        val e = expectError { api(token = null).pair("ABCDEFGH", "d", "x".repeat(9_000), "0.1.0") }
        assertEquals("tooLarge", e.code)
        assertEquals(0, e.httpStatus)
        assertTrue(server.requests.isEmpty())
    }

    @Test fun aPasswordOver4096BytesNeverLeavesThePhone() {
        // 2049 « é » = 4098 octets UTF-8.
        val e = expectError { api().request(RequestKind.PAUSE_5, "l", "é".repeat(2049)) }
        assertEquals("badRequest", e.code)
        assertTrue(server.requests.isEmpty())
        // 4096 octets passent ; si l’échappement JSON dépasse 8 Ko, le corps ne part pas non plus.
        reply = { Response(200, """{"status":"applied"}""") }
        api().request(RequestKind.STOP_ONCE, "l", "a".repeat(4096))
        assertEquals(1, server.requests.size)
        assertEquals("tooLarge", expectError { api().request(RequestKind.STOP_ONCE, "l", "\"".repeat(4096)) }.code)
        assertEquals(1, server.requests.size)
    }

    @Test fun usageMayGoUpTo2Mo() {
        reply = { Response(200, """{"accepted":true,"quotas":[]}""") }
        api().sendUsage(JSONObject().put("schema", 1).put("pad", "x".repeat(100_000)))
        assertEquals(1, server.requests.size)
        val e = expectError { api().sendUsage(JSONObject().put("schema", 1).put("pad", "x".repeat(GoalongApi.MAX_USAGE_BYTES))) }
        assertEquals("tooLarge", e.code)
        assertEquals(1, server.requests.size)
    }

    @Test fun neverMoreThanTwoConnectionsAtOnce() {
        val live = AtomicInteger()
        val most = AtomicInteger()
        reply = {
            most.accumulateAndGet(live.incrementAndGet()) { a, b -> maxOf(a, b) }
            Thread.sleep(150)
            live.decrementAndGet()
            Response(200, "{}")
        }
        // Écran (3 lectures), envoi de fond et demande de pause en même temps : le Mac ferme la 5e connexion.
        val calls = (1..7).map { thread { api().status() } }
        calls.forEach { it.join(20_000) }
        assertEquals(7, server.requests.size)
        assertTrue("au plus ${GoalongApi.MAX_CONNECTIONS} connexions, vu ${most.get()}", most.get() <= GoalongApi.MAX_CONNECTIONS)
        assertTrue(GoalongApi.MAX_CONNECTIONS < 4)
    }

    @Test fun aLate503MeansTheMacGaveUpAndNothingWasApplied() {
        reply = { Thread.sleep(400); Response(503, """{"error":"disabled","message":"Délai dépassé."}""") }
        val api = GoalongApi("127.0.0.1", server.port, "jeton-de-test", TestGates.direct, busyAfterMs = 200)
        val late = expectError { api.request(RequestKind.PAUSE_5, "l", "test123") }
        assertEquals("busy", late.code)
        assertEquals(503, late.httpStatus)
        assertTrue(late.message.contains("Rien n’a été appliqué"))
        // La demande n’est partie qu’une fois : aucun renvoi caché.
        assertEquals(1, server.requests.size)
        // Un 503 immédiat reste « liaison coupée ».
        reply = { Response(503, """{"error":"disabled","message":"Liaison coupée."}""") }
        assertEquals("disabled", expectError { api.status() }.code)
    }

    @Test fun timedOutFromTheMacMeansNothingWasAppliedWhateverTheDelay() {
        // Journal du contrat 10:55Z : le Mac dit lui-même « timedOut ». Le temps écoulé ne sert plus que de repli.
        reply = { Response(503, """{"error":"timedOut","message":"Le Mac a répondu trop tard : rien n’a été appliqué. Réessayez."}""") }
        val e = expectError { api().request(RequestKind.PAUSE_5, "l", "test123") }
        assertEquals("busy", e.code)
        assertEquals(503, e.httpStatus)
        assertTrue(e.message.contains("Rien n’a été appliqué"))
        assertEquals(1, server.requests.size)
    }

    @Test fun thePhoneWaitsLongerThanTheMac() {
        // Le Mac abandonne à 10 s. Si le téléphone abandonnait avant, un nouvel essai pourrait doubler une pause.
        assertTrue(GoalongApi.READ_TIMEOUT_MS >= 11_000)
    }

    @Test fun closedPortIsUnreachable() {
        val port = server.port
        server.close()
        val e = expectError { GoalongApi("127.0.0.1", port, "t", TestGates.direct, connectTimeoutMs = 1000).status() }
        assertEquals("unreachable", e.code)
        assertEquals(0, e.httpStatus)
    }
}
