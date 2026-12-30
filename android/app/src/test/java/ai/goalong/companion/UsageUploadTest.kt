package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.VpnLookup
import ai.goalong.companion.work.UploadOutcome
import ai.goalong.companion.work.UsageUploadWorker
import android.app.AppOpsManager
import android.app.Application
import android.os.Process
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** I5 (plus d’envoi après un 401), I6 (envoyé / rien envoyé / erreur) et B1 dans le travail de fond. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class UsageUploadTest {
    /** Réponse à POST /v1/device-usage. */
    private var reply: (TinyHttpServer.Request) -> Response = { Response(200, """{"accepted":true,"quotas":[]}""") }

    /** Réponse à GET /v1/block-lists (lu avant chaque envoi, pour « listUsage »). */
    private var lists = Response(
        200,
        """{"lists":[{"id":"6f1d2c1e-1111-4a6b-9c3e-0a0000000004","name":"Vidéo","mode":"block","protection":"none","ranges":[],"apps":[],
            "sites":["youtube.com"],"androidPackages":["com.google.android.youtube"],"quotaSecondsPerDay":1800}]}""",
    )
    private val server = TinyHttpServer { if (it.path == "/v1/block-lists") lists else reply(it) }
    private val usageRequests get() = server.requests.filter { it.path == "/v1/device-usage" }
    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val store = PairingStore(context, PlainSealer)
    private val vpn = FakeVpn { it.routeTo(server.port) }
    private val gate = LinkGate(allowDevHosts = false, vpn = vpn)

    @Before fun pair() {
        store.save(Pairing("100.101.102.103", server.port, "jeton", "m1", "Mac", "0.6.90", 1L))
        setUsageAccess(AppOpsManager.MODE_ALLOWED)
    }

    @After fun close() = server.close()

    private fun setUsageAccess(mode: Int) {
        shadowOf(context.getSystemService(AppOpsManager::class.java))
            .setMode(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName, mode)
    }

    private fun upload() = UsageUploadWorker.upload(context, store, gate)

    @Test fun sendsTheUsageWithTheToken() {
        assertEquals(UploadOutcome.Sent, upload())
        assertEquals(listOf("/v1/block-lists", "/v1/device-usage"), server.requests.map { it.path })
        val request = usageRequests.single()
        assertEquals("Bearer jeton", request.headers["authorization"])
        assertTrue(store.lastUploadMillis > 0)
    }

    @Test fun todayCarriesTheListUsageOfTheQuotaListsOfTheMac() {
        assertEquals(UploadOutcome.Sent, upload())
        val days = JSONObject(usageRequests.single().body).getJSONArray("days")
        val today = days.getJSONObject(days.length() - 1)
        val usage = today.getJSONArray("listUsage")
        assertEquals(1, usage.length())
        assertEquals("6f1d2c1e-1111-4a6b-9c3e-0a0000000004", usage.getJSONObject(0).getString("listId"))
        // Aucun évènement d’usage dans ce test : 0 s, mais la liste est bien nommée.
        assertEquals(0L, usage.getJSONObject(0).getLong("seconds"))
    }

    @Test fun ifTheListsCannotBeReadNothingIsSent() {
        lists = Response(503, """{"error":"disabled","message":"La liaison téléphone est coupée sur le Mac."}""")
        assertEquals(UploadOutcome.Failed("La liaison téléphone est coupée sur le Mac."), upload())
        assertTrue(usageRequests.isEmpty())
    }

    @Test fun afterA401TheWorkerStopsReadingAndSending() {
        lists = Response(401, """{"error":"unauthorized","message":"Appareil inconnu."}""")
        assertTrue(upload() is UploadOutcome.Failed)
        assertTrue(store.revoked)
        assertEquals(1, server.requests.size)
        val lookups = vpn.lookups.get()
        // Les passages suivants (toutes les 15 min) ne font plus rien : ni route cherchée, ni jeton envoyé.
        repeat(3) { assertTrue(upload() is UploadOutcome.Skipped) }
        assertEquals(1, server.requests.size)
        assertEquals(lookups, vpn.lookups.get())
        assertEquals(1, vpn.opened.size)
    }

    @Test fun withoutVpnTheWorkerSendsNothingAndSaysTailscaleIsOff() {
        val off = FakeVpn { VpnLookup.NoVpn }
        val outcome = UsageUploadWorker.upload(context, store, LinkGate(allowDevHosts = false, vpn = off))
        assertTrue(outcome is UploadOutcome.Failed)
        assertTrue((outcome as UploadOutcome.Failed).message.startsWith("Tailscale est coupé"))
        assertTrue(store.lastUploadError!!.startsWith("Tailscale est coupé"))
        assertTrue(off.opened.isEmpty())
        assertTrue(server.requests.isEmpty())
        assertFalse(store.revoked)
    }

    @Test fun aTooLargeRefusalIsRetriedOnceWithFewerApps() {
        // 413 : le Mac n’a rien écrit. Un second envoi part, réduit ; pas de boucle.
        reply = { if (usageRequests.size == 1) Response(413, """{"error":"tooLarge","message":"Corps trop grand."}""") else Response(200, """{"accepted":true,"quotas":[]}""") }
        assertEquals(UploadOutcome.Sent, upload())
        assertEquals(2, usageRequests.size)
        assertTrue(usageRequests.all { it.headers["content-type"] == "application/json" })
        // L’envoi réduit garde « listUsage ».
        assertTrue(usageRequests.all { it.body.contains("6f1d2c1e-1111-4a6b-9c3e-0a0000000004") })

        server.requests.clear()
        reply = { Response(413, """{"error":"tooLarge","message":"Corps trop grand."}""") }
        assertTrue(upload() is UploadOutcome.Failed)
        assertEquals(2, usageRequests.size)
        assertEquals("Corps trop grand.", store.lastUploadError)
    }

    @Test fun aDayOutsideTheMacWindowShowsTheMacMessageAndIsNotRetried() {
        // Horloge du téléphone fausse : le Mac refuse les jours hors de « aujourd’hui − 62 à aujourd’hui + 1 » (400).
        val refusal = "Fichier d’usage invalide : jour hors de la fenêtre acceptée."
        reply = { Response(400, JSONObject().put("error", "badRequest").put("message", refusal).toString()) }
        val outcome = upload()
        assertEquals(UploadOutcome.Failed(refusal), outcome)
        assertEquals(1, usageRequests.size)
        assertEquals(refusal, store.lastUploadError)
        assertFalse(store.revoked)
    }

    @Test fun aWriteErrorOnTheMacIsShownAndTheNextRunSendsAgain() {
        reply = { Response(503, """{"error":"disabled","message":"Le Mac n’a pas pu enregistrer l’usage. Réessayez plus tard."}""") }
        assertEquals(UploadOutcome.Failed("Le Mac n’a pas pu enregistrer l’usage. Réessayez plus tard."), upload())
        reply = { Response(200, """{"accepted":true,"quotas":[]}""") }
        assertEquals(UploadOutcome.Sent, upload())
        assertEquals(null, store.lastUploadError)
    }

    @Test fun nothingToSendIsNotReportedAsSent() {
        store.usageEnabled = false
        assertTrue(upload() is UploadOutcome.Skipped)
        store.usageEnabled = true
        setUsageAccess(AppOpsManager.MODE_IGNORED)
        assertTrue(upload() is UploadOutcome.Skipped)
        store.clear()
        assertTrue(upload() is UploadOutcome.Skipped)
        assertTrue(server.requests.isEmpty())
        assertEquals(0, vpn.lookups.get())
    }
}
