package ai.goalong.companion

import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongApiException
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.PinnedTls
import ai.goalong.companion.data.VpnRoutes
import com.sun.net.httpserver.HttpsConfigurator
import com.sun.net.httpserver.HttpsServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.InetSocketAddress
import java.net.URL
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext

/**
 * T-c1 P : lien « Wi-Fi ». Un vrai échange TLS sur 127.0.0.1 avec un certificat de test (resources/tls) :
 * seul le certificat dont le QR donne l’empreinte passe, et le VPN n’est jamais consulté.
 */
class WifiLinkTest {
    private val keyStore = KeyStore.getInstance("PKCS12").apply {
        WifiLinkTest::class.java.getResourceAsStream("/tls/mac-test.p12")!!.use { load(it, PASSWORD) }
    }
    private val fingerprint = PinnedTls.fingerprint(keyStore.getCertificate("mac") as X509Certificate)
    private val served = AtomicInteger()
    private val hostHeader = AtomicReference<String?>()
    private val server = HttpsServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
        val keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(keyStore, PASSWORD) }
        httpsConfigurator = HttpsConfigurator(SSLContext.getInstance("TLS").apply { init(keys.keyManagers, null, null) })
        createContext("/") { exchange ->
            served.incrementAndGet()
            hostHeader.set(exchange.requestHeaders.getFirst("Host"))
            val body = STATUS.toByteArray()
            exchange.responseHeaders.add("Content-Type", "application/json")
            exchange.sendResponseHeaders(200, body.size.toLong())
            exchange.responseBody.use { it.write(body) }
        }
        start()
    }
    private val port get() = server.address.port

    /** Le lien « Wi-Fi » ne demande jamais le VPN. */
    private val noVpn = VpnRoutes { fail("le VPN ne doit pas être consulté pour un lien Wi-Fi"); throw AssertionError() }
    private val debugGate = LinkGate(allowDevHosts = true, vpn = noVpn)
    private val releaseGate = LinkGate(allowDevHosts = false, vpn = noVpn)

    @After fun close() = server.stop(0)

    private fun expectError(block: () -> Unit): GoalongApiException {
        try { block() } catch (e: GoalongApiException) { return e }
        fail("GoalongApiException attendue"); throw AssertionError()
    }

    @Test fun thePinnedCertificateAnswers() {
        val status = GoalongApi("127.0.0.1", port, "jeton", debugGate, tls = fingerprint).status()
        assertEquals("Mac", status.macName)
        assertEquals(1, served.get())
        assertEquals("127.0.0.1:$port", hostHeader.get())
    }

    @Test fun anotherCertificateIsRefusedBeforeAnyRequest() {
        val other = "0".repeat(64)
        val e = expectError { GoalongApi("127.0.0.1", port, "jeton-secret", debugGate, tls = other).status() }
        assertEquals(GoalongApi.BAD_CERTIFICATE, e.code)
        assertEquals(0, served.get())
    }

    @Test fun plainHttpToTheTlsPortGetsNothing() {
        val e = expectError { GoalongApi("127.0.0.1", port, "jeton", TestGates.direct).status() }
        assertEquals("unreachable", e.code)
        assertEquals(0, served.get())
    }

    @Test fun releaseRefusesAnythingButAPrivateAddressWithAPin() {
        // En release, 127.0.0.1 n’est pas une adresse du Wi-Fi : rien ne part.
        assertEquals("badHost", expectError { GoalongApi("127.0.0.1", port, "jeton", releaseGate, tls = fingerprint).status() }.code)
        // Une adresse privée sans empreinte : refusée (Tailscale seulement sans TLS).
        assertEquals("badHost", expectError { releaseGate.check("192.168.1.20") }.code)
        // Une adresse Tailscale avec une empreinte : refusée.
        assertEquals("badHost", expectError { releaseGate.check("100.101.102.103", fingerprint) }.code)
        // Empreinte mal formée.
        assertEquals("badHost", expectError { releaseGate.check("192.168.1.20", "abc") }.code)
        assertEquals("badHost", expectError { releaseGate.check("192.168.1.20", fingerprint.uppercase()) }.code)
        // HTTP en clair vers un hôte épinglé : refusé.
        assertEquals("badHost", expectError { releaseGate.open("192.168.1.20", URL("http://192.168.1.20:47735/v1/status"), fingerprint) }.code)
        // Bonne forme : la porte s’ouvre, sans VPN (la connexion n’est pas encore ouverte).
        releaseGate.check("192.168.1.20", fingerprint)
        val connection = releaseGate.open("192.168.1.20", URL("https://192.168.1.20:47735/v1/status"), fingerprint)
        assertTrue(connection is javax.net.ssl.HttpsURLConnection)
        assertEquals(0, served.get())
    }

    @Test fun fingerprintsAreNormalized() {
        assertEquals("ab".repeat(32), PinnedTls.normalize("AB".repeat(32)))
        assertNull(PinnedTls.normalize("ab".repeat(31)))
        assertNull(PinnedTls.normalize("zz".repeat(32)))
        assertTrue(PinnedTls.isMismatch(java.io.IOException("x", PinnedTls.Mismatch())))
    }

    private companion object {
        val PASSWORD = "goalong-test".toCharArray()
        const val STATUS = """{"macName":"Mac","goalongVersion":"0.6.90","linkVersion":1,"now":"2026-12-09T01:02:03+01:00","timeZone":"Europe/Paris"}"""
    }
}
