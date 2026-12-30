package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.ChangeStatus
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.ListToday
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.PairLink
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.StoredChange
import ai.goalong.companion.data.VpnLookup
import ai.goalong.companion.ui.AppViewModel
import ai.goalong.companion.ui.ChangeText
import android.app.Application
import android.os.Looper
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicInteger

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

    // ---- Lot N : demander une modification d’une liste (journal du contrat, 22:25Z) ----

    private val requestId = "7B0D8024-4D51-4EC6-B43A-D6ED6C843FBC"
    private val rangeId = "9a000000-0000-4000-8000-000000000501"
    private val gamesJson = """{"lists":[{"id":"l5","name":"Jeux","mode":"block","protection":"password",
        "ranges":[{"id":"$rangeId","weekdays":[6,7],"start":"10:00","end":"12:00","protection":"password"}],
        "apps":[],"sites":[],"quotaSecondsPerDay":2700}]}"""
    private val pendingAnswer = Response(202, """{"status":"pending","requestId":"$requestId","secondsLeft":300}""")

    private fun read(status: String, extra: String = "") =
        Response(200, """{"requestId":"$requestId","kind":"change","listId":"l5","status":"$status"$extra}""")

    private fun changeReply(onRequest: (TinyHttpServer.Request) -> Response) {
        reply = { r ->
            when {
                r.path == "/v1/block-lists" -> Response(200, gamesJson)
                r.path.startsWith("/v1/requests") -> onRequest(r)
                else -> Response(200, "{}")
            }
        }
    }

    /** Téléphone relié, listes lues, écran « Demander une modification » ouvert sur « Jeux ». */
    private fun changeVm(store: PairingStore = linkedStore(), onRequest: (TinyHttpServer.Request) -> Response): AppViewModel {
        changeReply(onRequest)
        val vm = AppViewModel(app, store, gate, changePollMillis = 40)
        vm.refresh()
        await { vm.state.value.blockLists.isNotEmpty() && !vm.state.value.refreshing }
        vm.openChange("l5")
        assertEquals("Jeux", vm.state.value.change?.listName)
        return vm
    }

    private fun changesSent() = server.requests.filter { it.method == "POST" && it.path == "/v1/requests" }
    private fun statusReads() = server.requests.count { it.method == "GET" && it.path.startsWith("/v1/requests/") }

    @Test fun aChangeThatWeakensWaitsOnTheMacAndIsFollowedUntilAccepted() {
        val reads = AtomicInteger()
        val store = linkedStore()
        val vm = changeVm(store) { r ->
            when {
                r.method == "POST" -> pendingAnswer
                reads.incrementAndGet() < 6 -> read("pending", ""","secondsLeft":290""")
                else -> read("applied")
            }
        }
        vm.submitChange(ListChange.RemoveRange(rangeId))
        await { vm.state.value.ticket?.pending == true }
        val pending = vm.state.value.ticket!!
        assertEquals("Jeux", pending.listName)
        assertEquals("Retirer la plage week-end · 10:00–12:00", pending.summary)
        assertTrue(pending.askedOnMac)
        assertEquals("En attente sur votre Mac", ChangeText.ticketTitle(pending))
        assertTrue("environ 5 min", pending.deadlineMillis!! - System.currentTimeMillis() in 280_000L..300_000L)
        // « Validez sur votre Mac » : la demande part sans mot de passe.
        val sent = JSONObject(changesSent().single().body)
        assertEquals("change", sent.getString("kind"))
        assertEquals("l5", sent.getString("listId"))
        assertFalse(sent.has("password"))
        assertFalse(sent.getJSONObject("change").has("password"))

        await { vm.state.value.ticket?.status == ChangeStatus.APPLIED }
        assertEquals("Acceptée sur votre Mac", ChangeText.ticketTitle(vm.state.value.ticket!!))
        assertNull("plus rien à reprendre", store.pendingChange)
        assertTrue(statusReads() >= 6)
        // La liste est relue après la fin de la demande.
        await { server.requests.count { it.path == "/v1/block-lists" } >= 2 }
        // Écran quitté : une modification appliquée n’a plus rien à dire.
        vm.closeChange()
        assertNull(vm.state.value.change)
        assertNull(vm.state.value.ticket)
    }

    @Test fun aChangeThatHardensIsAppliedAtOnceWithNothingToFollow() {
        val vm = changeVm { Response(200, """{"status":"applied","requestId":"$requestId"}""") }
        vm.submitChange(ListChange.SetQuota(1800))
        await { vm.state.value.ticket != null && vm.state.value.change?.busy == false }
        val ticket = vm.state.value.ticket!!
        assertEquals(ChangeStatus.APPLIED, ticket.status)
        assertFalse(ticket.askedOnMac)
        assertEquals("Appliquée tout de suite", ChangeText.ticketTitle(ticket))
        assertEquals("Quota du jour : 30 min au lieu de 45 min", ticket.summary)
        assertEquals(1, vm.state.value.change?.sent)
        Thread.sleep(200)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(0, statusReads())
    }

    @Test fun aPendingRequestIsCancelledFromThePhoneAndOnlyOneIsOpenAtATime() {
        val vm = changeVm { r ->
            when {
                r.path.endsWith("/cancel") -> read("expired", ""","message":"Demande annulée depuis le téléphone. Rien n’a changé."""")
                r.method == "POST" -> pendingAnswer
                else -> read("pending", ""","secondsLeft":250""")
            }
        }
        vm.submitChange(ListChange.SetQuota(3600))
        await { vm.state.value.ticket?.pending == true }
        // Une demande à la fois : la seconde ne part pas.
        vm.submitChange(ListChange.SetQuota(7200))
        vm.dismissTicket()
        assertTrue("une demande en attente ne s’écarte pas", vm.state.value.ticket?.pending == true)

        vm.cancelChange()
        await { vm.state.value.ticket?.pending == false }
        val ticket = vm.state.value.ticket!!
        assertEquals(ChangeStatus.EXPIRED, ticket.status)
        assertTrue(ticket.cancelled)
        assertEquals("Demande annulée", ChangeText.ticketTitle(ticket))
        assertEquals("Demande annulée depuis le téléphone. Rien n’a changé.", ChangeText.ticketText(ticket))
        assertEquals(1, changesSent().size)
        assertEquals(1, server.requests.count { it.path == "/v1/requests/$requestId/cancel" })
        // Écran quitté : un refus ou une annulation restent affichés jusqu’à « OK ».
        vm.closeChange()
        assertEquals(ChangeStatus.EXPIRED, vm.state.value.ticket?.status)
        vm.dismissTicket()
        assertNull(vm.state.value.ticket)
    }

    @Test fun declinedExpiredAndFailedRequestsShowTheMacMessage() {
        var end = read("declined", ""","message":"Refusé sur le Mac. Rien n’a changé."""")
        val vm = changeVm { r -> if (r.method == "POST") pendingAnswer else end }
        vm.submitChange(ListChange.RemoveRange(rangeId))
        await { vm.state.value.ticket?.status == ChangeStatus.DECLINED }
        assertEquals("Refusée sur votre Mac", ChangeText.ticketTitle(vm.state.value.ticket!!))
        assertEquals("Refusé sur le Mac. Rien n’a changé.", ChangeText.ticketText(vm.state.value.ticket!!))

        end = read("expired", ""","message":"Pas de réponse sur le Mac à temps. Rien n’a changé."""")
        vm.submitChange(ListChange.RemoveRange(rangeId))
        await { vm.state.value.ticket?.status == ChangeStatus.EXPIRED }
        assertFalse(vm.state.value.ticket!!.cancelled)
        assertEquals("Demande expirée", ChangeText.ticketTitle(vm.state.value.ticket!!))

        end = read("failed", ""","message":"La liste a changé sur le Mac pendant la demande. Rien n’a été appliqué : relisez la liste, puis redemandez."""")
        vm.submitChange(ListChange.RemoveRange(rangeId))
        await { vm.state.value.ticket?.status == ChangeStatus.FAILED }
        assertEquals("Acceptée, mais pas appliquée", ChangeText.ticketTitle(vm.state.value.ticket!!))
        assertEquals(3, changesSent().size)
    }

    @Test fun refusalsOpenNoRequestAndSayWhy() {
        var answer = Response(403, """{"error":"locked","message":"« Jeux » ne s’affaiblit pas par une demande : blocage en cours. Rien n’a changé."}""")
        val vm = changeVm { answer }
        vm.submitChange(ListChange.SetQuota(3600))
        await { vm.state.value.change?.error != null && vm.state.value.change?.busy == false }
        assertEquals("« Jeux » ne s’affaiblit pas par une demande : blocage en cours. Rien n’a changé.", vm.state.value.change?.error)
        assertNull(vm.state.value.ticket)
        assertNull(vm.state.value.changeRetryAtMillis)

        // 429 : une autre demande est ouverte, ou une demande vient d’être refusée. L’attente est écrite.
        answer = Response(429, """{"error":"throttled","message":"Une autre demande est ouverte sur le Mac, ou une demande vient d’être refusée. Réessayez après l’attente.","retryAfterSeconds":212}""")
        vm.submitChange(ListChange.SetQuota(3600))
        await { vm.state.value.changeRetryAtMillis != null && vm.state.value.change?.busy == false }
        assertTrue(vm.state.value.changeRetryAtMillis!! - System.currentTimeMillis() in 200_000L..212_000L)
        assertTrue(vm.state.value.change?.error!!.startsWith("Une autre demande est ouverte"))
        assertNull(vm.state.value.ticket)
        // Ce qui renforce passe pendant l’attente : la demande suivante part quand même.
        answer = Response(200, """{"status":"applied","requestId":"$requestId"}""")
        vm.submitChange(ListChange.SetQuota(600))
        await { vm.state.value.ticket?.status == ChangeStatus.APPLIED }
        assertNull(vm.state.value.change?.error)
        assertEquals(3, changesSent().size)
    }

    @Test fun aRequestTheMacForgotSendsBackToTheList() {
        val vm = changeVm { r ->
            if (r.method == "POST") pendingAnswer
            else Response(404, """{"error":"notFound","message":"Demande inconnue sur le Mac : relisez la liste pour connaître son état."}""")
        }
        vm.submitChange(ListChange.RemoveRange(rangeId))
        await { vm.state.value.ticket?.status == ChangeText.LOST }
        assertEquals("Demande introuvable sur le Mac", ChangeText.ticketTitle(vm.state.value.ticket!!))
        await { server.requests.count { it.path == "/v1/block-lists" } >= 2 }
        vm.dismissTicket()
        assertNull(vm.state.value.ticket)
    }

    @Test fun aRequestLeftPendingIsFoundAgainWhenTheAppReopens() {
        val store = linkedStore()
        store.pendingChange = StoredChange(requestId, "l5", "Jeux", "Retirer la plage week-end · 10:00–12:00", System.currentTimeMillis() + 120_000)
        changeReply { read("declined", ""","message":"Refusé sur le Mac. Rien n’a changé."""") }
        val vm = AppViewModel(app, store, gate, changePollMillis = 40)
        val found = vm.state.value.ticket!!
        assertTrue(found.pending)
        assertEquals("Retirer la plage week-end · 10:00–12:00", found.summary)
        assertEquals(0, statusReads())

        vm.recheckChange()
        await { vm.state.value.ticket?.status == ChangeStatus.DECLINED }
        assertNull(store.pendingChange)
        // Relier de nouveau, ou retirer la liaison : la demande de l’ancienne liaison est oubliée.
        store.pendingChange = StoredChange(requestId, "l5", "Jeux", "x", 1L)
        store.save(store.load()!!)
        assertNull(store.pendingChange)
    }

    @Test fun aPhoneRemovedWhileItWaitsDropsItsRequest() {
        val store = linkedStore()
        val vm = changeVm(store) { r ->
            if (r.method == "POST") pendingAnswer
            else Response(401, """{"error":"unauthorized","message":"Appareil inconnu."}""")
        }
        vm.submitChange(ListChange.RemoveRange(rangeId))
        await { vm.state.value.revoked }
        assertNull(vm.state.value.ticket)
        assertNull(vm.state.value.change)
        assertNull(store.pendingChange)
        assertTrue(store.revoked)
    }

    @Test fun aFailedRelinkWhileAlreadyLinkedKeepsTheDialogAndShowsTheError() {
        val store = PairingStore(app, PlainSealer)
        val old = Pairing("100.101.102.103", 47731, "ancien-jeton", "m0", "Ancien Mac", "0.6.90", 1L)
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
