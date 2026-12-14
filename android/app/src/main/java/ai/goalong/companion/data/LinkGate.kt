package ai.goalong.companion.data

import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.net.URLConnection
import javax.net.ssl.HttpsURLConnection

/** Réponse à « quel réseau VPN du téléphone mène à cet hôte ? ». */
sealed interface VpnLookup {
    /** Un VPN actif a une route vers l’hôte. `open` ouvre une connexion liée à ce réseau, et à lui seul. */
    class Route(val open: (URL) -> URLConnection) : VpnLookup

    /** Aucun VPN actif sur le téléphone : Tailscale est coupé. */
    data object NoVpn : VpnLookup

    /** Un VPN est actif, mais aucune de ses routes ne mène à l’hôte. */
    data object NoRoute : VpnLookup
}

fun interface VpnRoutes {
    fun lookup(host: String): VpnLookup
}

/**
 * La seule porte de sortie réseau de l’app (revue T-c1 C, B1 et I1).
 * - L’hôte doit être une adresse Tailscale (100.64.0.0/10). Cette plage est aussi celle des opérateurs
 *   mobiles (CGNAT) : une connexion par le réseau ordinaire pourrait joindre un inconnu, en clair.
 * - La connexion est donc liée au réseau VPN du téléphone. Pas de VPN, ou pas de route : rien n’est
 *   ouvert, aucun octet ne part, et l’erreur dit que Tailscale est coupé.
 * - Build debug seulement : 127.0.0.1 et 10.0.2.2 (tests, émulateur) passent par le réseau ordinaire.
 * - Lien « Wi-Fi » (T-c1 P, `pin` donné) : adresse privée (RFC 1918) seulement, HTTPS seulement, par le réseau
 *   ordinaire sans proxy, et seul le certificat dont le QR donne l’empreinte est accepté (PinnedTls).
 */
class LinkGate(private val allowDevHosts: Boolean, private val vpn: VpnRoutes) {
    /** Lève GoalongApiException si l’hôte est refusé ou si aucun VPN n’y mène. Ne touche pas au réseau. */
    fun check(host: String, pin: String? = null) {
        route(host, pin)
    }

    /** Connexion HTTP vers l’hôte, pas encore ouverte. Sans proxy. */
    fun open(host: String, url: URL, pin: String? = null): HttpURLConnection {
        if (url.host != host) throw refused()
        if (pin != null) {
            route(host, pin)
            if (!url.protocol.equals("https", ignoreCase = true)) throw refused()
            val secure = url.openConnection(Proxy.NO_PROXY) as? HttpsURLConnection ?: throw refused()
            secure.sslSocketFactory = PinnedTls.socketFactory(pin)
            secure.hostnameVerifier = PinnedTls.hostnameVerifier(host)
            return secure
        }
        val opener = route(host)
        val connection = if (opener != null) opener(url) else url.openConnection(Proxy.NO_PROXY)
        return connection as? HttpURLConnection ?: throw refused()
    }

    /** Ouvreur lié au VPN, ou null pour un hôte de test (debug) qui passe par le réseau ordinaire. */
    private fun route(host: String, pin: String? = null): ((URL) -> URLConnection)? {
        if (pin != null) {
            if (PinnedTls.normalize(pin) != pin || !HostPolicy.isAllowedPinned(host, allowDevHosts)) throw refused()
            return null
        }
        if (!HostPolicy.isAllowed(host, allowDevHosts)) throw refused()
        if (!HostPolicy.isTailscale(host)) return null
        return when (val found = vpn.lookup(host)) {
            is VpnLookup.Route -> found.open
            VpnLookup.NoVpn -> throw GoalongApiException(VPN_OFF, VPN_OFF_MESSAGE, 0)
            VpnLookup.NoRoute -> throw GoalongApiException(VPN_NO_ROUTE, VPN_NO_ROUTE_MESSAGE, 0)
        }
    }

    private fun refused() = GoalongApiException(
        "badHost",
        "Adresse refusée : Goalong ne parle qu’à l’adresse Tailscale du Mac (100.x.y.z). Reliez de nouveau ce téléphone.",
        0,
    )

    companion object {
        const val VPN_OFF = "vpnOff"
        const val VPN_NO_ROUTE = "vpnNoRoute"
        const val VPN_OFF_MESSAGE = "Tailscale est coupé sur ce téléphone. Ouvrez Tailscale et activez-le."
        const val VPN_NO_ROUTE_MESSAGE =
            "Tailscale ne mène pas à ce Mac. Vérifiez que Tailscale est actif ici et que le Mac est dans le même compte Tailscale."

        /** Vrai pour les deux erreurs « pas de chemin Tailscale » : rien n’est parti du téléphone. */
        fun isVpnError(code: String?) = code == VPN_OFF || code == VPN_NO_ROUTE
    }
}

/** Une route IPv4 d’un réseau : adresse (4 octets) et longueur du préfixe. */
class Ipv4Route(val address: ByteArray, val prefixLength: Int)

object VpnRouteMatch {
    /** Vrai si une des routes contient l’adresse IPv4 (4 octets, comme HostPolicy.parseIpv4). */
    fun covers(routes: List<Ipv4Route>, host: IntArray): Boolean {
        if (host.size != 4) return false
        val target = bits(host[0], host[1], host[2], host[3])
        return routes.any { r ->
            if (r.address.size != 4 || r.prefixLength !in 0..32) return@any false
            val a = r.address
            val net = bits(a[0].toInt() and 0xFF, a[1].toInt() and 0xFF, a[2].toInt() and 0xFF, a[3].toInt() and 0xFF)
            val mask = if (r.prefixLength == 0) 0L else (0xFFFFFFFFL shl (32 - r.prefixLength)) and 0xFFFFFFFFL
            (target and mask) == (net and mask)
        }
    }

    private fun bits(a: Int, b: Int, c: Int, d: Int): Long =
        (a.toLong() shl 24) or (b.toLong() shl 16) or (c.toLong() shl 8) or d.toLong()
}
