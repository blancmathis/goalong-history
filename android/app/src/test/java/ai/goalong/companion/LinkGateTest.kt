package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.HostPolicy
import ai.goalong.companion.data.Ipv4Route
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.VpnLookup
import ai.goalong.companion.data.VpnRouteMatch
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** B1 et I1 de la revue : la liaison ne sort que par le VPN du téléphone, vers une adresse Tailscale. */
class LinkGateTest {
    private val server = TinyHttpServer { Response(200, STATUS) }
    private val mac = "100.101.102.103"

    @After fun close() = server.close()

    private fun expectError(block: () -> Unit): GoalongApiException {
        try { block() } catch (e: GoalongApiException) { return e }
        fail("GoalongApiException attendue"); throw AssertionError()
    }

    private fun release(vpn: FakeVpn) = LinkGate(allowDevHosts = false, vpn = vpn)

    @Test fun withoutVpnNothingLeavesAndTheErrorNamesTailscale() {
        val vpn = FakeVpn { VpnLookup.NoVpn }
        val api = GoalongApi(mac, server.port, "jeton-secret", release(vpn))
        val calls = listOf<() -> Unit>(
            { api.status() },
            { api.today("2026-12-09") },
            { api.blockLists() },
            { api.plan("2026-12-09") },
            { api.sendUsage(JSONObject().put("schema", 1)) },
            { api.request(RequestKind.PAUSE_5, "l1", "mot-de-passe") },
            { GoalongApi(mac, server.port, gate = release(vpn)).pair("ABCDEFGH", "d", "Pixel", "0.1.0") },
        )
        for (call in calls) {
            val e = expectError(call)
            assertEquals("vpnOff", e.code)
            assertTrue(e.message, e.message.startsWith("Tailscale est coupé"))
            assertEquals(0, e.httpStatus)
        }
        assertEquals(calls.size, vpn.lookups.get())
        assertTrue("aucune connexion ouverte", vpn.opened.isEmpty())
        assertTrue("aucune requête reçue", server.requests.isEmpty())
    }

    @Test fun vpnWithoutRouteToTheMacSendsNothing() {
        val vpn = FakeVpn { VpnLookup.NoRoute }
        val e = expectError { GoalongApi(mac, server.port, "jeton", release(vpn)).request(RequestKind.STOP_ONCE, "l1", "x") }
        assertEquals("vpnNoRoute", e.code)
        assertTrue(LinkGate.isVpnError(e.code))
        assertTrue(vpn.opened.isEmpty())
        assertTrue(server.requests.isEmpty())
    }

    @Test fun withVpnTheCallGoesThroughTheVpnNetworkOnly() {
        val vpn = FakeVpn { it.routeTo(server.port) }
        val status = GoalongApi(mac, server.port, "jeton", release(vpn)).status()
        assertEquals("Mac", status.macName)
        // L’URL demandée au réseau VPN est bien celle du Mac ; la requête est arrivée par ce chemin, et par lui seul.
        assertEquals("http://$mac:${server.port}/v1/status", vpn.opened.single().toString())
        assertEquals("Bearer jeton", server.requests.single().headers["authorization"])
    }

    @Test fun theVpnIsCheckedAgainForEveryCall() {
        var on = true
        val vpn = FakeVpn { if (on) it.routeTo(server.port) else VpnLookup.NoVpn }
        val api = GoalongApi(mac, server.port, "jeton", release(vpn))
        api.status()
        on = false
        assertEquals("vpnOff", expectError { api.status() }.code)
        assertEquals(1, server.requests.size)
    }

    @Test fun aNonTailscaleHostIsRefusedEvenWithVpn() {
        for (host in listOf("192.168.1.10", "127.0.0.1", "10.0.2.2", "100.63.0.1", "100.128.0.1", "example.com", "100.064.0.1")) {
            val vpn = FakeVpn { it.routeTo(server.port) }
            val e = expectError { GoalongApi(host, server.port, "jeton", release(vpn)).status() }
            assertEquals(host, "badHost", e.code)
            assertEquals(host, 0, vpn.lookups.get())
        }
        assertTrue(server.requests.isEmpty())
    }

    @Test fun debugLoopbackSkipsTheVpnButTailscaleHostsNeverDo() {
        val vpn = FakeVpn { VpnLookup.NoVpn }
        val debug = LinkGate(allowDevHosts = true, vpn = vpn)
        GoalongApi("127.0.0.1", server.port, "jeton", debug).status()
        assertEquals(0, vpn.lookups.get())
        assertEquals(1, server.requests.size)
        assertEquals("vpnOff", expectError { GoalongApi(mac, server.port, "jeton", debug).status() }.code)
        assertEquals(1, server.requests.size)
    }

    @Test fun checkThrowsWithoutTouchingTheNetwork() {
        val vpn = FakeVpn { VpnLookup.NoVpn }
        assertEquals("vpnOff", expectError { release(vpn).check(mac) }.code)
        val up = FakeVpn { it.routeTo(server.port) }
        release(up).check(mac)
        assertTrue(up.opened.isEmpty())
    }

    @Test fun routesCoverTheHost() {
        fun route(a: Int, b: Int, c: Int, d: Int, prefix: Int) = Ipv4Route(byteArrayOf(a.toByte(), b.toByte(), c.toByte(), d.toByte()), prefix)
        val host = HostPolicy.parseIpv4(mac)!!
        assertTrue(VpnRouteMatch.covers(listOf(route(100, 64, 0, 0, 10)), host))
        assertTrue(VpnRouteMatch.covers(listOf(route(100, 101, 102, 103, 32)), host))
        assertTrue(VpnRouteMatch.covers(listOf(route(0, 0, 0, 0, 0)), host))
        assertTrue(VpnRouteMatch.covers(listOf(route(10, 0, 0, 0, 8), route(100, 101, 102, 0, 24)), host))
        assertFalse(VpnRouteMatch.covers(emptyList(), host))
        assertFalse(VpnRouteMatch.covers(listOf(route(100, 101, 102, 102, 32)), host))
        assertFalse(VpnRouteMatch.covers(listOf(route(10, 0, 0, 0, 8), route(192, 168, 0, 0, 16)), host))
        assertFalse(VpnRouteMatch.covers(listOf(route(100, 128, 0, 0, 9)), host))
        // Route IPv6 ou préfixe absurde : ignorée.
        assertFalse(VpnRouteMatch.covers(listOf(Ipv4Route(ByteArray(16), 0), route(100, 64, 0, 0, 40)), host))
    }

    private companion object {
        const val STATUS = """{"macName":"Mac","goalongVersion":"0.6.90","linkVersion":1,"now":"2026-12-09T01:02:03+01:00","timeZone":"Europe/Paris"}"""
    }
}
