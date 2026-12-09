package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.LinkGate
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

/** I2, I3, I4 de la revue : l'appairage ne plante pas et dit toujours ce qui s'est passé. */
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

    /** Fait tourner le fil principal jusqu'à la fin de l'appel réseau. */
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
        assertEquals("Enregistrement impossible. Crée un nouveau code sur le Mac.", vm.state.value.pairError)
        assertNull(vm.state.value.pairing)
        assertEquals("/v1/pair", server.requests.single().path)
        // Rien n'est écrit : au prochain lancement, le téléphone n'est pas relié.
        assertNull(PairingStore(app, PlainSealer).load())
        // L'écran reste utilisable : un nouvel essai repart.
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
        reply = { Response(400, """{"error":"badRequest","message":"Nom d'appareil trop long."}""") }
        val vm = AppViewModel(app, PairingStore(app, PlainSealer), gate)
        vm.confirmPair(link())
        await { server.requests.isNotEmpty() && !vm.state.value.pairBusy }
        assertEquals("Nom d'appareil trop long.", vm.state.value.pairError)
    }

    @Test fun aFailedRelinkWhileAlreadyLinkedKeepsTheDialogAndShowsTheError() {
        val store = PairingStore(app, PlainSealer)
        val old = Pairing("100.111.37.125", 47731, "ancien-jeton", "m0", "Ancien Mac", "0.6.90", 1L)
        store.save(old)
        reply = { Response(401, """{"error":"notPaired","message":"Code faux.","remainingAttempts":3}""") }
        val vm = AppViewModel(app, store, gate)
        assertEquals("Ancien Mac", vm.state.value.pairing?.macName)

        vm.onLink("ceci n'est pas un lien")
        assertNull(vm.state.value.pairError)
        assertNotNull("le refus s'affiche en bas de l'écran", vm.state.value.message)
        vm.consumeMessage()

        vm.onLink("goalong-link://pair?v=1&host=127.0.0.1&port=${server.port}&code=ABCDEFGH&mac=Autre%20Mac")
        val pending = vm.state.value.pendingLink
        assertNotNull(pending)
        vm.confirmPair(pending!!)
        await { server.requests.isNotEmpty() && !vm.state.value.pairBusy }
        assertEquals("Code faux. Essais restants : 3.", vm.state.value.pairError)
        assertNotNull("le dialogue reste ouvert avec l'erreur", vm.state.value.pendingLink)
        assertEquals("ancien-jeton", store.load()?.token)
        assertEquals("Ancien Mac", vm.state.value.pairing?.macName)
    }
}
