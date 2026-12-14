package ai.goalong.companion

import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.TokenSealer
import ai.goalong.companion.data.VpnLookup
import ai.goalong.companion.data.VpnRoutes
import java.net.URL
import java.util.concurrent.atomic.AtomicInteger

/** Portes réseau pour les tests JVM. */
object TestGates {
    /** Comme un build debug sans VPN : 127.0.0.1 passe en direct, une adresse Tailscale est refusée (vpnOff). */
    val direct = LinkGate(allowDevHosts = true, vpn = { VpnLookup.NoVpn })
}

/** Faux VPN : compte les recherches et les ouvertures ; une ouverture est déroutée vers le serveur de test. */
class FakeVpn(private val answer: (FakeVpn) -> VpnLookup) : VpnRoutes {
    val lookups = AtomicInteger()
    val opened = java.util.Collections.synchronizedList(mutableListOf<URL>())

    override fun lookup(host: String): VpnLookup {
        lookups.incrementAndGet()
        return answer(this)
    }

    /** Route « par le VPN » : la connexion part vers 127.0.0.1:port (le serveur de test joue le Mac au bout du tunnel). */
    fun routeTo(port: Int) = VpnLookup.Route { url ->
        opened += url
        URL("http://127.0.0.1:" + port + url.file).openConnection()
    }
}

/** Scellage en clair pour les tests (pas de Keystore sous Robolectric). */
object PlainSealer : TokenSealer {
    override fun seal(plain: String) = "clair:" + plain
    override fun open(sealed: String) = sealed.removePrefix("clair:")
}

/** Keystore en panne : l’enregistrement du jeton lève. */
object BrokenSealer : TokenSealer {
    override fun seal(plain: String): String = throw IllegalStateException("Keystore en panne")
    override fun open(sealed: String): String? = null
}
