package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.ListToday
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.PairLink
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.VpnLookup
import ai.goalong.companion.ui.AppViewModel
import android.app.Application
import android.os.Looper
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** I2, I3, I4 de la revue : l’appairage ne plante pas et dit toujours ce qui s’est passé. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AppViewModelTest {
    private var reply: (TinyHttpServer.Request) -> Response = {
        Response(200, """{"deviceToken":"abc_DEF-123","macId":"m1","macName":"MacBook de test","goalongVersion":"0.6.90","linkVersion":1}""")
    }
    private val server = TinyHttpServer { reply(it) }
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val gate = LinkGate(allowDevHosts = true, vpn = { VpnLookup.NoVpn })

    @After fun close() = server.close()

    /** Fait tourner le fil principal jusqu’à la fin de l’appel réseau. */
    private fun await(done: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 15_000
        while (!done()) {
            assertTrue("délai dépassé", System.currentTimeMillis() < deadline)
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(20)
        }
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun link() = PairLink("127.0.0.1", server.port, "ABCDEFGH", "MacBook de test")

    @Test fun keystoreFailureAfterAnAcceptedPairingShowsAMessage() {
        val vm = AppViewModel(app, PairingStore(app, BrokenSealer), gate)
        vm.confirmPair(link())
        await { server.requests.isNotEmpty() && !vm.state.value.pairBusy }
        assertEquals("Enregistrement impossible. Créez un nouveau code sur le Mac.", vm.state.value.pairError)
        assertNull(vm.state.value.pairing)
        assertEquals("/v1/pair", server.requests.single().path)
        // Rien n’est écrit : au prochain lancement, le téléphone n’est pas relié.
        assertNull(PairingStore(app, PlainSealer).load())
        // L’écran reste utilisable : un nouvel essai repart.
        vm.confirmPair(link())
        await { server.requests.size == 2 && !vm.state.value.pairBusy }
    }

    @Test fun deviceNameIsCleanedAndCutTo100() {
        Settings.Global.putString(app.contentResolver, Settings.Global.DEVICE_NAME, "Pixel\u0007 " + "x".repeat(300))
        val vm = AppViewModel(app, PairingStore(app, BrokenSealer), gate)
        vm.confirmPair(link())
        await { server.requests.isNotEmpty() && !vm.state.value.pairBusy }
        val name = JSONObject(server.requests.single().body).getString("deviceName")
        assertEquals(100, name.length)
        assertTrue(name.startsWith("Pixel x"))
    }

    @Test fun badRequestShowsTheMacMessage() {
        reply = { Response(400, """{"error":"badRequest","message":"Nom d’appareil trop long."}""") }
        val vm = AppViewModel(app, PairingStore(app, PlainSealer), gate)
        vm.confirmPair(link())
        await { server.requests.isNotEmpty() && !vm.state.value.pairBusy }
        assertEquals("Nom d’appareil trop long.", vm.state.value.pairError)
    }

    private val socials = ListToday("l1", "Réseaux sociaux", "block", "password", true, null, null, null, null)

    private fun linkedStore() = PairingStore(app, PlainSealer).apply {
        save(Pairing("127.0.0.1", server.port, "jeton", "m1", "MacBook de test", "0.6.90", 1L))
    }

    private fun requestsSent() = server.requests.count { it.path == "/v1/requests" }

    @Test fun fiveWrongPasswordsShowTheWaitAndNothingLeavesBeforeItsEnd() {
        // Journal 05:26Z : 5 mots de passe faux par 24 h et par appareil, puis 429 jusqu’à 24 h.
        reply = { Response(429, """{"error":"throttled","message":"Trop d’essais. Réessayez dans 86400 s.","retryAfterSeconds":86400}""") }
        val store = linkedStore()
        val vm = AppViewModel(app, store, gate)
        vm.openRequest(socials, RequestKind.PAUSE_5)
        vm.submitRequest("Test123")
        await { vm.state.value.dialog?.error != null && vm.state.value.dialog?.busy == false }

        val dialog = vm.state.value.dialog!!
        val retryAt = dialog.retryAtMillis!!
        assertTrue("attente d’environ 24 h", retryAt - System.currentTimeMillis() in 86_000_000L..86_400_000L)
        // Le message du Mac porte une durée figée : l’app écrit la sienne, tenue à jour.
        assertEquals(AppViewModel.THROTTLED_TEXT, dialog.error)
        assertEquals(retryAt, vm.state.value.requestRetryAtMillis)
        assertEquals(retryAt, store.requestRetryAtMillis)
        assertEquals(1, requestsSent())

        // Même le bon mot de passe attend : rien ne part, ni de ce dialogue, ni d’un autre.
        vm.submitRequest("test123")
        vm.dismissRequest()
        vm.openRequest(socials, RequestKind.STOP_ONCE)
        assertEquals(retryAt, vm.state.value.dialog?.retryAtMillis)
        assertEquals(AppViewModel.THROTTLED_TEXT, vm.state.value.dialog?.error)
        vm.submitRequest("test123")
        shadowOf(Looper.getMainLooper()).idle()
        Thread.sleep(200)
        assertEquals(1, requestsSent())

        // L’app relancée connaît encore l’attente.
        assertEquals(retryAt, AppViewModel(app, store, gate).state.value.requestRetryAtMillis)

        // Relier de nouveau le téléphone remet le compteur à zéro sur le Mac : l’attente tombe.
        store.save(store.load()!!)
        assertEquals(0L, store.requestRetryAtMillis)
        assertNull(AppViewModel(app, store, gate).state.value.requestRetryAtMillis)
    }

    @Test fun anAbsurdWaitIsCutTo24Hours() {
        reply = { Response(429, """{"error":"throttled","message":"Trop d’essais.","retryAfterSeconds":999999999}""") }
        val vm = AppViewModel(app, linkedStore(), gate)
        vm.openRequest(socials, RequestKind.PAUSE_15)
        vm.submitRequest("x")
        await { vm.state.value.dialog?.error != null && vm.state.value.dialog?.busy == false }
        assertTrue(vm.state.value.requestRetryAtMillis!! - System.currentTimeMillis() <= 86_400_000L)
    }

    @Test fun aWrongPasswordDoesNotBlockTheNextTry() {
        reply = { Response(403, """{"error":"wrongPassword","message":"Mot de passe faux. Attention aux majuscules.","remainingAttempts":4}""") }
        val store = linkedStore()
        val vm = AppViewModel(app, store, gate)
        vm.openRequest(socials, RequestKind.PAUSE_5)
        vm.submitRequest("Test123")
        await { vm.state.value.dialog?.error != null && vm.state.value.dialog?.busy == false }
        assertEquals("Mot de passe faux. Attention aux majuscules. Essais restants : 4.", vm.state.value.dialog?.error)
        assertNull(vm.state.value.requestRetryAtMillis)
        assertEquals(0L, store.requestRetryAtMillis)

        reply = { r -> if (r.path == "/v1/requests") Response(200, """{"status":"applied","pausedUntil":"2026-12-09T14:45:00+01:00"}""") else Response(200, "{}") }
        vm.submitRequest("test123")
        await { vm.state.value.dialog == null }
        assertEquals(2, requestsSent())
    }

    @Test fun aFailedRelinkWhileAlreadyLinkedKeepsTheDialogAndShowsTheError() {
        val store = PairingStore(app, PlainSealer)
        val old = Pairing("100.111.37.125", 47731, "ancien-jeton", "m0", "Ancien Mac", "0.6.90", 1L)
        store.save(old)
        reply = { Response(401, """{"error":"notPaired","message":"Code faux.","remainingAttempts":3}""") }
        val vm = AppViewModel(app, store, gate)
        assertEquals("Ancien Mac", vm.state.value.pairing?.macName)

        vm.onLink("ceci n’est pas un lien")
        assertNull(vm.state.value.pairError)
        assertNotNull("le refus s’affiche en bas de l’écran", vm.state.value.message)
        vm.consumeMessage()

        vm.onLink("goalong-link://pair?v=1&host=127.0.0.1&port=${server.port}&code=ABCDEFGH&mac=Autre%20Mac")
        val pending = vm.state.value.pendingLink
        assertNotNull(pending)
        vm.confirmPair(pending!!)
        await { server.requests.isNotEmpty() && !vm.state.value.pairBusy }
        assertEquals("Code faux. Essais restants : 3.", vm.state.value.pairError)
        assertNotNull("le dialogue reste ouvert avec l’erreur", vm.state.value.pendingLink)
        assertEquals("ancien-jeton", store.load()?.token)
        assertEquals("Ancien Mac", vm.state.value.pairing?.macName)
    }
}
