package ai.goalong.companion

import ai.goalong.companion.data.DeviceIdentity
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.PairLinks
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.UsageEvent
import ai.goalong.companion.data.UsageEventType
import ai.goalong.companion.data.UsageReportBuilder
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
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
 * lien du QR → appairage → lecture → pause (mot de passe faux puis juste) → envoi d'usage → appareil retiré.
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
        process = ProcessBuilder("python3", mock!!.path, "--port", port.toString(), "--link-host", "100.64.0.1")
            .redirectErrorStream(true).redirectOutput(File.createTempFile("mock-mac", ".log")).start()
        val deadline = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < deadline) {
            if (runCatching { Socket("127.0.0.1", port).close() }.isSuccess) return
            Thread.sleep(100)
        }
        throw AssertionError("le faux Mac n'a pas démarré")
    }

    @After fun stop() { process?.destroy() }

    @Test fun fullPhoneFlow() {
        // Le QR du Mac donne l'adresse Tailscale ; ici le faux Mac écoute en boucle locale (build debug).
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
        val report = UsageReportBuilder(ZoneId.systemDefault(), now).build(
            listOf(
                UsageEvent(now - 20 * 60_000, UsageEventType.SCREEN_INTERACTIVE, null),
                UsageEvent(now - 19 * 60_000, UsageEventType.ACTIVITY_RESUMED, "com.example.app"),
            ),
            DeviceIdentity(deviceId, "Pixel 11"),
        ) { "Exemple" }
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
