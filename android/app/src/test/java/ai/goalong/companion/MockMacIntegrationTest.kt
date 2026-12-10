package ai.goalong.companion

import ai.goalong.companion.data.DeviceIdentity
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.ListPackages
import ai.goalong.companion.data.PairLinks
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.UsageEvent
import ai.goalong.companion.data.UsageEventType
import ai.goalong.companion.data.UsageReportBuilder
import org.junit.After
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.net.ServerSocket
import java.net.Socket
import java.time.ZoneId

/**
 * Parcours complet du client contre le faux Mac (android/tools/mock_mac.py), comme sur le téléphone :
 * lien du QR → appairage → lecture → pause (mot de passe faux puis juste) → envoi d’usage → appareil retiré.
 * Ignoré si python3 manque.
 */
class MockMacIntegrationTest {
    private var process: Process? = null
    private var port = 0
    private val mock = listOf(File("../tools/mock_mac.py"), File("tools/mock_mac.py"), File("android/tools/mock_mac.py")).firstOrNull { it.isFile }

    @Before fun start() {
        assumeTrue("mock_mac.py introuvable", mock != null)
        val python = runCatching { ProcessBuilder("python3", "--version").start().waitFor() == 0 }.getOrDefault(false)
        assumeTrue("python3 absent", python)
        port = ServerSocket(0).use { it.localPort }
        launch()
    }

    private fun launch(vararg extra: String) {
        val command = listOf("python3", mock!!.path, "--port", port.toString(), "--link-host", "100.64.0.1") + extra
        process = ProcessBuilder(command).redirectErrorStream(true).redirectOutput(File.createTempFile("mock-mac", ".log")).start()
        val deadline = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < deadline) {
            if (runCatching { Socket("127.0.0.1", port).close() }.isSuccess) return
            Thread.sleep(100)
        }
        throw AssertionError("le faux Mac n’a pas démarré")
    }

    @After fun stop() { process?.destroy() }

    private val deviceId = "4f1c2a8e-0000-4000-8000-00000000abcd"

    private fun api(token: String? = null) = GoalongApi("127.0.0.1", port, token, TestGates.direct)

    private fun error(block: () -> Unit) = runCatching(block).exceptionOrNull() as GoalongApiException

    /** Requête écrite à la main : pour les en-têtes qu’un vrai client n’envoie pas. Rend toute la réponse (« » si la connexion est fermée sans réponse). */
    private fun raw(method: String, path: String, body: String = "", headers: Map<String, String> = emptyMap()): String {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val all = LinkedHashMap<String, String>()
        all["Host"] = "127.0.0.1:$port"
        if (method == "POST") { all["Content-Type"] = "application/json"; all["Content-Length"] = bytes.size.toString() }
        all["Connection"] = "close"
        all.putAll(headers)
        val head = StringBuilder("$method $path HTTP/1.1\r\n")
        all.forEach { (k, v) -> head.append(k).append(": ").append(v).append("\r\n") }
        head.append("\r\n")
        return Socket("127.0.0.1", port).use { s ->
            s.soTimeout = 8_000
            runCatching {
                s.getOutputStream().apply { write(head.toString().toByteArray(Charsets.UTF_8)); write(bytes); flush() }
                s.getInputStream().readBytes().toString(Charsets.UTF_8)
            }.getOrDefault("")
        }
    }

    private fun statusOf(response: String) = response.substringBefore("\r\n").split(' ').getOrNull(1)?.toIntOrNull()

    private fun pairToken(): String = api().pair("ABCDEFGH", deviceId, "Pixel 11", "0.1.0").deviceToken

    private fun pair(): GoalongApi = api(pairToken())

    private fun usageReport(nowMillis: Long): JSONObject =
        UsageReportBuilder(ZoneId.systemDefault(), nowMillis).build(
            listOf(
                UsageEvent(nowMillis - 20 * 60_000, UsageEventType.SCREEN_INTERACTIVE, null),
                UsageEvent(nowMillis - 19 * 60_000, UsageEventType.ACTIVITY_RESUMED, "com.example.app"),
            ),
            DeviceIdentity(deviceId, "Pixel 11"),
        ) { "Exemple" }

    // ---- Journal du contrat, 2026-12-09 05:15Z et 05:26Z ----

    @Test fun hostOriginAndContentTypeRefusalsDoNotCountAsAWrongCode() {
        val wrongCode = """{"code":"ZZZZZZZZ","deviceId":"$deviceId","deviceName":"Pixel","platform":"android","appVersion":"0.1.0"}"""
        val badHost = raw("POST", "/v1/pair", wrongCode, mapOf("Host" to "localhost:$port"))
        assertEquals(400, statusOf(badHost))
        assertTrue(badHost.contains("badRequest"))
        assertEquals(400, statusOf(raw("POST", "/v1/pair", wrongCode, mapOf("Host" to "127.0.0.1"))))
        assertEquals(400, statusOf(raw("POST", "/v1/pair", wrongCode, mapOf("Origin" to "http://127.0.0.1:$port"))))
        assertEquals(400, statusOf(raw("POST", "/v1/pair", wrongCode, mapOf("Content-Type" to "text/plain"))))
        assertEquals(400, statusOf(raw("GET", "/v1/status", headers = mapOf("Origin" to "null"))))
        // « ; charset=utf-8 » est accepté : ce code faux, lui, compte.
        assertEquals(401, statusOf(raw("POST", "/v1/pair", wrongCode, mapOf("Content-Type" to "application/json; charset=utf-8"))))
        // Un seul code faux compté jusqu’ici : il reste 3 essais après celui-ci, et le bon code passe encore.
        assertEquals(3, error { api().pair("YYYYYYYY", deviceId, "Pixel", "0.1.0") }.remainingAttempts)
        assertNotNull(pair().status().device)
    }

    @Test fun bodiesOver8KoAreRefusedExceptUsage() {
        val big = """{"code":"ZZZZZZZZ","pad":"${"x".repeat(9_000)}"}"""
        val refused = raw("POST", "/v1/pair", big)
        assertEquals(413, statusOf(refused))
        assertTrue(refused.contains("tooLarge"))
        // En-têtes de plus de 16 Ko : 413 aussi.
        assertEquals(413, statusOf(raw("GET", "/v1/status", headers = mapOf("X-Pad" to "x".repeat(17_000)))))
        // Ces refus ne comptent pas comme un code faux.
        assertEquals(4, error { api().pair("YYYYYYYY", deviceId, "Pixel", "0.1.0") }.remainingAttempts)
        // L’usage, lui, peut dépasser 8 Ko (2 Mo au plus).
        val paired = pair()
        val report = usageReport(System.currentTimeMillis()).put("pad", "x".repeat(50_000))
        assertTrue(paired.sendUsage(report).accepted)
    }

    @Test fun usageOutsideThe62DayWindowIsRefusedAndNothingIsWritten() {
        val paired = pair()
        val now = System.currentTimeMillis()
        val day = 86_400_000L
        // Horloge du téléphone en retard de 80 jours : tous les jours envoyés sont trop vieux.
        val old = error { paired.sendUsage(usageReport(now - 80 * day)) }
        assertEquals("badRequest", old.code)
        assertTrue(old.message, old.message.startsWith("Fichier d’usage invalide"))
        // En avance de 3 jours : des jours après « aujourd’hui + 1 ».
        assertEquals("badRequest", error { paired.sendUsage(usageReport(now + 3 * day)) }.code)
        assertEquals("{}", raw("GET", "/__mock/usage").substringAfter("\r\n\r\n").trim())
        assertTrue(paired.sendUsage(usageReport(now)).accepted)
        assertTrue(raw("GET", "/__mock/usage").contains(deviceId))
    }

    @Test fun fiveWrongPasswordsLockThisPhoneFor24HoursUntilItIsLinkedAgain() {
        val paired = pair()
        val list = paired.today(null).lists.first { it.isPassword && it.blockingNow }
        for (left in 4 downTo 1) {
            val e = error { paired.request(RequestKind.PAUSE_5, list.id, "Test123") }
            assertEquals("wrongPassword", e.code)
            assertEquals(left, e.remainingAttempts)
        }
        val fifth = error { paired.request(RequestKind.PAUSE_5, list.id, "Test123") }
        assertEquals("throttled", fifth.code)
        assertEquals(429, fifth.httpStatus)
        assertTrue("jusqu’à 24 h", fifth.retryAfterSeconds!! in 86_000..86_400)
        // Même le bon mot de passe attend, et rien n’est appliqué.
        val good = error { paired.request(RequestKind.PAUSE_5, list.id, "test123") }
        assertEquals("throttled", good.code)
        assertTrue(good.retryAfterSeconds!! in 86_000..86_400)
        assertEquals(null, paired.today(null).lists.first { it.id == list.id }.pausedUntil)

        // Relier de nouveau le téléphone sur le Mac remet ce compteur à zéro.
        val code = JSONObject(raw("POST", "/__mock/new-code", "{}").substringAfter("\r\n\r\n")).getString("code")
        val again = api(api().pair(code, deviceId, "Pixel 11", "0.1.0").deviceToken)
        assertEquals("unauthorized", error { paired.status() }.code)
        assertNotNull(again.request(RequestKind.PAUSE_5, list.id, "test123").pausedUntil)
    }

    @Test fun theFifthConnectionFromOneAddressIsClosedWithoutAnAnswer() {
        val idle = (1..4).map { Socket("127.0.0.1", port) }
        try {
            Thread.sleep(300)
            assertEquals("fermée sans réponse", "", raw("GET", "/v1/status"))
        } finally {
            idle.forEach { it.close() }
        }
        // Les connexions rendues, le Mac répond de nouveau (401 : pas de jeton).
        val deadline = System.currentTimeMillis() + 5_000
        var status: Int? = null
        while (status == null && System.currentTimeMillis() < deadline) {
            status = statusOf(raw("GET", "/v1/status"))
            if (status == null) Thread.sleep(100)
        }
        assertEquals(401, status)
    }

    @Test fun aRequestTheMacLeftWaitingAnswers503AndAppliesNothing() {
        // Faux Mac relancé avec une attente (le vrai Mac : 10 s) sur /v1/requests.
        process?.destroy()
        process?.waitFor()
        launch("--stall-requests", "0.6")
        val token = pairToken()
        val paired = api(token)
        val list = paired.today(null).lists.first { it.isPassword && it.blockingNow }
        // Le Mac dit « timedOut » : reconnu à son code, sans attendre le délai de repli (9 s).
        val e = error { paired.request(RequestKind.PAUSE_5, list.id, "test123") }
        assertEquals("busy", e.code)
        assertEquals(null, paired.today(null).lists.first { it.id == list.id }.pausedUntil)
    }

    @Test fun anOlderMacAnswers503DisabledLateAndThePhoneStillReadsNothingApplied() {
        process?.destroy()
        process?.waitFor()
        launch("--stall-requests", "0.6", "--old-mac")
        val token = pairToken()
        val paired = api(token)
        val list = paired.today(null).lists.first { it.isPassword && it.blockingNow }
        val slow = GoalongApi("127.0.0.1", port, token, TestGates.direct, busyAfterMs = 400)
        val e = error { slow.request(RequestKind.PAUSE_5, list.id, "test123") }
        assertEquals("busy", e.code)
        assertEquals(null, paired.today(null).lists.first { it.id == list.id }.pausedUntil)
    }

    // ---- Journal du contrat, 2026-12-09 22:25Z : demande de modification d’une liste ----

    private fun relaunch(vararg extra: String) {
        process?.destroy()
        process?.waitFor()
        launch(*extra)
    }

    /** « Jeux » : protégée par mot de passe, pas de blocage en cours. L’affaiblir ouvre une demande sur le Mac. */
    private fun games(api: GoalongApi) = api.blockLists().first { it.name == "Jeux" }

    /** La réponse du membre dans la fenêtre du Mac. */
    private fun onTheMac(how: String) = assertEquals(200, statusOf(raw("POST", "/__mock/change/$how", "{}")))

    @Test fun aChangeThatHardensIsAppliedAtOnceAndOneThatWeakensWaitsForTheMac() {
        val paired = pair()
        val before = games(paired)
        assertTrue("chaque plage a son id", before.ranges.all { it.id != null })

        // Renforcer : appliqué tout de suite.
        assertEquals("applied", paired.requestChange(before.id, ListChange.AddRange(listOf(1, 2), "08:00", "09:00")).status)
        assertEquals(before.ranges.size + 1, games(paired).ranges.size)
        // La même demande renvoyée (réponse perdue) : rien à changer, pas de doublon.
        assertEquals("applied", paired.requestChange(before.id, ListChange.AddRange(listOf(2, 1), "08:00", "09:00")).status)
        assertEquals(before.ranges.size + 1, games(paired).ranges.size)
        assertEquals("applied", paired.requestChange(before.id, ListChange.SetQuota(1800)).status)
        assertEquals(1800L, games(paired).quotaSecondsPerDay)

        // Affaiblir : en attente sur le Mac. Rien ne change avant « Accepter ».
        val asked = paired.requestChange(before.id, ListChange.SetQuota(3600))
        assertTrue(asked.pending)
        assertEquals(300, asked.secondsLeft)
        assertEquals(1800L, games(paired).quotaSecondsPerDay)
        val read = paired.changeStatus(asked.requestId)!!
        assertTrue(read.pending)
        assertTrue(read.secondsLeft!! in 295..300)
        // Une fenêtre à la fois.
        val busy = error { paired.requestChange(before.id, ListChange.RemoveRange(before.ranges.first().id!!)) }
        assertEquals("throttled", busy.code)
        assertTrue(busy.retryAfterSeconds!! in 1..300)

        onTheMac("accept")
        val done = paired.changeStatus(asked.requestId)!!
        assertEquals("applied", done.status)
        assertNull(done.message)
        assertEquals(3600L, games(paired).quotaSecondsPerDay)
    }

    @Test fun declinedAndCancelledRequestsChangeNothing() {
        relaunch("--ask-cooldown", "0")
        val paired = pair()
        val list = games(paired)
        val rangeId = list.ranges.first { it.protection == "password" }.id!!

        val first = paired.requestChange(list.id, ListChange.RemoveRange(rangeId))
        assertTrue(first.pending)
        onTheMac("decline")
        val declined = paired.changeStatus(first.requestId)!!
        assertEquals("declined", declined.status)
        assertEquals("Refusé sur le Mac. Rien n’a changé.", declined.message)

        val second = paired.requestChange(list.id, ListChange.RemoveRange(rangeId))
        val cancelled = paired.cancelChange(second.requestId)!!
        assertEquals("expired", cancelled.status)
        assertTrue(cancelled.message!!.contains("annulée"))
        // Une demande finie reste telle quelle.
        assertEquals("expired", paired.cancelChange(second.requestId)!!.status)
        assertEquals("declined", paired.cancelChange(first.requestId)!!.status)
        assertEquals(list.ranges.size, games(paired).ranges.size)

        // Accepté sur le Mac mais pas appliqué : un état à part, avec son message.
        val third = paired.requestChange(list.id, ListChange.RemoveRange(rangeId))
        onTheMac("fail")
        val failed = paired.changeStatus(third.requestId)!!
        assertEquals("failed", failed.status)
        assertNotNull(failed.message)
        assertEquals(list.ranges.size, games(paired).ranges.size)

        assertNull("demande inconnue : 404", paired.changeStatus("00000000-0000-4000-8000-000000000000"))
        // Appareil retiré : ses demandes sont oubliées, son jeton ne passe plus.
        raw("POST", "/__mock/revoke", "{}")
        assertEquals("unauthorized", error { paired.changeStatus(first.requestId) }.code)
    }

    @Test fun anUnansweredRequestExpiresAndTheMacAsksToWaitBeforeTheNextOne() {
        relaunch("--ask-seconds", "1", "--ask-cooldown", "30")
        val paired = pair()
        val list = games(paired)
        val asked = paired.requestChange(list.id, ListChange.SetQuota(7200))
        assertTrue(asked.pending)
        Thread.sleep(1_300)
        val expired = paired.changeStatus(asked.requestId)!!
        assertEquals("expired", expired.status)
        assertNotNull(expired.message)
        val wait = error { paired.requestChange(list.id, ListChange.SetQuota(7200)) }
        assertEquals("throttled", wait.code)
        assertEquals(429, wait.httpStatus)
        assertTrue(wait.retryAfterSeconds!! in 1..30)
        // Ce qui renforce n’ouvre pas de fenêtre : il passe pendant l’attente.
        assertEquals("applied", paired.requestChange(list.id, ListChange.SetQuota(600)).status)
        assertEquals(600L, games(paired).quotaSecondsPerDay)
    }

    @Test fun lockedListsRunningBlocksAndPasswordsAreRefusedWithoutAWindow() {
        val token = pairToken()
        val paired = api(token)
        val lists = paired.blockLists()
        val night = lists.first { it.protection == "locked" }
        val lockedRange = error { paired.requestChange(night.id, ListChange.RemoveRange(night.ranges.first().id!!)) }
        assertEquals("locked", lockedRange.code)
        assertEquals(403, lockedRange.httpStatus)
        // Renforcer une liste verrouillée reste permis.
        assertEquals("applied", paired.requestChange(night.id, ListChange.AddRange(listOf(7), "12:00", "13:00")).status)

        // Blocage en cours : la liste ne s’affaiblit pas par ce chemin.
        val social = lists.first { it.name == "Réseaux sociaux" }
        assertEquals("locked", error { paired.requestChange(social.id, ListChange.SetQuota(7200)) }.code)
        assertEquals(3600L, paired.blockLists().first { it.id == social.id }.quotaSecondsPerDay)

        // Un mot de passe envoyé avec « change » : 400, même pour un changement qui renforce.
        val withPassword = """{"kind":"change","listId":"${social.id}","password":"test123","change":{"type":"setQuota","quotaSecondsPerDay":60}}"""
        val refused = raw("POST", "/v1/requests", withPassword, mapOf("Authorization" to "Bearer $token"))
        assertEquals(400, statusOf(refused))
        assertEquals(3600L, paired.blockLists().first { it.id == social.id }.quotaSecondsPerDay)

        // Une plage « Verrouillé » se crée sur le Mac seulement ; une plage inconnue : 404.
        assertEquals("badRequest", error { paired.requestChange(social.id, ListChange.AddRange(listOf(1), "09:00", "10:00", "locked")) }.code)
        assertEquals("notFound", error { paired.requestChange(social.id, ListChange.RemoveRange("00000000-0000-4000-8000-000000000000")) }.code)
        // Rien ne protège la plage : retirée tout de suite, sans fenêtre.
        val games = games(paired)
        val free = games.ranges.first { it.protection == "none" }
        assertEquals("applied", paired.requestChange(games.id, ListChange.RemoveRange(free.id!!)).status)
        assertEquals(games.ranges.size - 1, games(paired).ranges.size)
    }

    @Test fun fullPhoneFlow() {
        // Le QR du Mac donne l’adresse Tailscale ; ici le faux Mac écoute en boucle locale (build debug).
        val link = PairLinks.parse("goalong-link://pair?v=1&host=127.0.0.1&port=$port&code=abcd-efgh&mac=MacBook%20de%20test", allowDevHosts = true)
        assertNotNull(link)
        val deviceId = "4f1c2a8e-0000-4000-8000-00000000abcd"

        val wrong = runCatching { GoalongApi(link!!.host, link.port, gate = TestGates.direct).pair("ZZZZZZZZ", deviceId, "Pixel", "0.1.0") }.exceptionOrNull() as GoalongApiException
        assertEquals("notPaired", wrong.code)
        assertEquals(4, wrong.remainingAttempts)

        val paired = GoalongApi(link!!.host, link.port, gate = TestGates.direct).pair(link.code, deviceId, "Pixel 11", "0.1.0")
        assertEquals("MacBook de test", paired.macName)
        val api = GoalongApi(link.host, link.port, paired.deviceToken, TestGates.direct)

        val status = api.status()
        assertEquals(deviceId, status.device?.id)
        val day = GoalongApi.macDay(status)
        val today = api.today(day)
        assertEquals(day, today.day)
        assertTrue(today.lists.isNotEmpty())
        assertTrue(api.blockLists().any { it.ranges.any { r -> r.overnight } })
        val plan = api.plan(day)
        assertNotNull(plan)
        assertTrue(plan!!.agenda.first().endMinute > plan.agenda.first().startMinute)

        val list = today.lists.first { it.isPassword && it.blockingNow }
        val bad = runCatching { api.request(RequestKind.PAUSE_5, list.id, "Test123") }.exceptionOrNull() as GoalongApiException
        assertEquals("wrongPassword", bad.code)
        val ok = api.request(RequestKind.PAUSE_5, list.id, "test123")
        assertNotNull(ok.pausedUntil)
        val after = api.today(day).lists.first { it.id == list.id }
        assertTrue("activeNow reste vrai pendant la pause", after.activeNow)
        assertEquals(false, after.blockingNow)
        // Contrat (journal 00:40Z) : une liste qui ne bloque pas est refusée (400) avant tout essai de mot de passe.
        val locked = today.lists.first { it.isLocked }
        assertEquals("badRequest", (runCatching { api.request(RequestKind.STOP_ONCE, locked.id, "test123") }.exceptionOrNull() as GoalongApiException).code)

        val now = System.currentTimeMillis()
        // Quota commun : les listes à quota du Mac et leurs paquets Android → « listUsage » du jour.
        val quotaLists = ListPackages.from(api.blockLists())
        assertEquals(setOf("Réseaux sociaux", "Vidéo"), api.blockLists().filter { l -> quotaLists.any { it.listId == l.id } }.map { it.name }.toSet())
        val report = UsageReportBuilder(ZoneId.systemDefault(), now).build(
            listOf(
                UsageEvent(now - 20 * 60_000, UsageEventType.SCREEN_INTERACTIVE, null),
                UsageEvent(now - 19 * 60_000, UsageEventType.ACTIVITY_RESUMED, "com.example.app"),
                UsageEvent(now - 10 * 60_000, UsageEventType.ACTIVITY_RESUMED, "com.google.android.youtube"),
            ),
            DeviceIdentity(deviceId, "Pixel 11"),
            lists = quotaLists,
        ) { "Exemple" }
        val days = report.getJSONArray("days")
        val listUsage = days.getJSONObject(days.length() - 1).getJSONArray("listUsage")
        assertEquals(2, listUsage.length())
        val video = (0 until listUsage.length()).map { listUsage.getJSONObject(it) }.first { it.getString("listId").endsWith("04") }
        assertTrue(video.getLong("seconds") in 1..600)
        val upload = api.sendUsage(report)
        assertTrue(upload.accepted)
        assertTrue(upload.quotas.isNotEmpty())
        assertTrue(api.today(day).devices.any { it.id == deviceId })

        // Appareil retiré sur le Mac → 401.
        java.net.URL("http://127.0.0.1:$port/__mock/revoke").openConnection().let { it as java.net.HttpURLConnection }.run {
            requestMethod = "POST"; doOutput = true; outputStream.use { it.write("{}".toByteArray()) }; responseCode; disconnect()
        }
        assertEquals("unauthorized", (runCatching { api.status() }.exceptionOrNull() as GoalongApiException).code)
    }
}
