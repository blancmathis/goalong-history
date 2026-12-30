package ai.goalong.companion

import ai.goalong.companion.data.AndroidVpnRoutes
import ai.goalong.companion.data.VpnLookup
import android.app.Application
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.NetworkInfo
import android.net.RouteInfo
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.shadows.ShadowNetworkCapabilities
import org.robolectric.shadows.ShadowNetworkInfo
import java.net.InetAddress

/** B1 : seul un réseau VPN dont une route mène au Mac est accepté. Le Wi-Fi et le réseau mobile, jamais. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AndroidVpnRoutesTest {
    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private val mac = "100.101.102.103"

    private class R(val address: String, val prefix: Int, val type: Int = RouteInfo.RTN_UNICAST)

    private fun route(r: R): RouteInfo {
        // Constructeur système de RouteInfo (pas d’API publique pour en créer) : test seulement.
        val constructor = RouteInfo::class.java.getConstructor(
            IpPrefix::class.java, InetAddress::class.java, String::class.java, Int::class.javaPrimitiveType,
        )
        return constructor.newInstance(IpPrefix(InetAddress.getByName(r.address), r.prefix), null, "tun0", r.type)
    }

    private fun addNetwork(netId: Int, transport: Int, type: Int, vararg routes: R) {
        val network = ShadowNetwork.newInstance(netId)
        val info = ShadowNetworkInfo.newInstance(NetworkInfo.DetailedState.CONNECTED, type, 0, true, NetworkInfo.State.CONNECTED)
        shadowOf(manager).addNetwork(network, info)
        val capabilities = ShadowNetworkCapabilities.newInstance()
        shadowOf(capabilities).addTransportType(transport)
        shadowOf(manager).setNetworkCapabilities(network, capabilities)
        val link = LinkProperties()
        link.interfaceName = "tun0"
        routes.forEach { link.addRoute(route(it)) }
        shadowOf(manager).setLinkProperties(network, link)
    }

    private fun lookup() = AndroidVpnRoutes(context).lookup(mac)

    @Test fun wifiAndMobileAloneAreNoVpn() {
        assertEquals(VpnLookup.NoVpn, lookup())
    }

    @Test fun aMobileNetworkThatRoutesTheCgnatRangeIsNeverUsed() {
        // Cas de la revue : Tailscale coupé, l’opérateur route lui-même 100.64.0.0/10.
        addNetwork(201, NetworkCapabilities.TRANSPORT_CELLULAR, ConnectivityManager.TYPE_MOBILE, R("0.0.0.0", 0), R("100.64.0.0", 10))
        addNetwork(202, NetworkCapabilities.TRANSPORT_WIFI, ConnectivityManager.TYPE_WIFI, R("100.101.102.103", 32))
        assertEquals(VpnLookup.NoVpn, lookup())
    }

    @Test fun aVpnWithoutRouteToTheMacIsNoRoute() {
        addNetwork(203, NetworkCapabilities.TRANSPORT_VPN, ConnectivityManager.TYPE_VPN, R("10.0.0.0", 8), R("100.101.102.102", 32))
        assertEquals(VpnLookup.NoRoute, lookup())
    }

    @Test fun anExcludedRouteDoesNotCount() {
        addNetwork(204, NetworkCapabilities.TRANSPORT_VPN, ConnectivityManager.TYPE_VPN, R("100.64.0.0", 10, RouteInfo.RTN_THROW))
        assertEquals(VpnLookup.NoRoute, lookup())
    }

    @Test fun aVpnWithARouteToTheMacIsUsed() {
        addNetwork(205, NetworkCapabilities.TRANSPORT_VPN, ConnectivityManager.TYPE_VPN, R("100.64.0.0", 10))
        assertTrue(lookup() is VpnLookup.Route)
    }

    @Test fun aPeerRouteOrADefaultRouteOnTheVpnIsEnough() {
        addNetwork(206, NetworkCapabilities.TRANSPORT_VPN, ConnectivityManager.TYPE_VPN, R("100.101.102.103", 32))
        assertTrue(lookup() is VpnLookup.Route)
        addNetwork(207, NetworkCapabilities.TRANSPORT_VPN, ConnectivityManager.TYPE_VPN, R("0.0.0.0", 0))
        assertTrue(AndroidVpnRoutes(context).lookup("100.64.0.9") is VpnLookup.Route)
    }
}
