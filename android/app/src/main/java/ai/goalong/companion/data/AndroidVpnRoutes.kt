package ai.goalong.companion.data

import ai.goalong.companion.BuildConfig
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.RouteInfo
import android.os.Build
import java.net.Proxy

/**
 * Cherche le réseau VPN du téléphone (Tailscale) dont les routes mènent à l'hôte.
 * La connexion rendue est liée à ce réseau (Network.openConnection) : si le VPN tombe, elle échoue,
 * elle ne repasse jamais par le Wi-Fi ou le réseau mobile.
 */
class AndroidVpnRoutes(context: Context) : VpnRoutes {
    private val manager = context.applicationContext.getSystemService(ConnectivityManager::class.java)

    override fun lookup(host: String): VpnLookup {
        val target = HostPolicy.parseIpv4(host) ?: return VpnLookup.NoRoute
        val cm = manager ?: return VpnLookup.NoVpn
        var sawVpn = false
        @Suppress("DEPRECATION")
        for (network in cm.allNetworks) {
            val capabilities = cm.getNetworkCapabilities(network) ?: continue
            if (!capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
            sawVpn = true
            val routes = cm.getLinkProperties(network)?.routes.orEmpty().mapNotNull { route -> ipv4(route) }
            if (VpnRouteMatch.covers(routes, target)) {
                return VpnLookup.Route { url -> network.openConnection(url, Proxy.NO_PROXY) }
            }
        }
        return if (sawVpn) VpnLookup.NoRoute else VpnLookup.NoVpn
    }

    private fun ipv4(route: RouteInfo): Ipv4Route? {
        // Android 13+ : une route « exclue » du VPN (type throw / unreachable) ne mène pas à l'hôte.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && route.type != RouteInfo.RTN_UNICAST) return null
        val prefix = route.destination
        val bytes = prefix.address?.address ?: return null
        return if (bytes.size == 4) Ipv4Route(bytes, prefix.prefixLength) else null
    }
}

/** Porte de l'app : hôtes de test en debug seulement, VPN du téléphone pour tout le reste. */
fun LinkGate.Companion.forApp(context: Context) = LinkGate(allowDevHosts = BuildConfig.DEBUG, vpn = AndroidVpnRoutes(context))
