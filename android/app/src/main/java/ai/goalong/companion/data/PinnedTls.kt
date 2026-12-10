package ai.goalong.companion.data

import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.X509TrustManager

/**
 * T-c1 P : TLS du lien « Wi-Fi ». Le Mac a un certificat à lui (auto-signé) ; le QR donne son empreinte
 * SHA-256. Seul ce certificat est accepté : aucune autorité du système, aucun autre certificat. Le nom n’est
 * pas vérifié (le certificat n’en porte pas pour une adresse IP) : l’empreinte suffit, l’hôte doit être celui
 * du lien.
 */
object PinnedTls {
    private val FINGERPRINT = Regex("[0-9a-f]{64}")

    /** 64 chiffres hexadécimaux (minuscules ou non) → minuscules, ou null. */
    fun normalize(raw: String): String? = raw.trim().lowercase().takeIf { FINGERPRINT.matches(it) }

    fun fingerprint(certificate: X509Certificate): String =
        MessageDigest.getInstance("SHA-256").digest(certificate.encoded).joinToString("") { "%02x".format(it) }

    /** Le Mac présente un autre certificat que celui du QR. */
    class Mismatch : CertificateException("Certificat du Mac inattendu.")

    fun trustManager(pin: String): X509TrustManager = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            throw CertificateException("Pas de client TLS ici.")
        }

        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            val leaf = chain?.firstOrNull() ?: throw Mismatch()
            if (!MessageDigest.isEqual(fingerprint(leaf).toByteArray(), pin.toByteArray())) throw Mismatch()
        }

        override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
    }

    fun socketFactory(pin: String): SSLSocketFactory =
        SSLContext.getInstance("TLS").apply { init(null, arrayOf(trustManager(pin)), null) }.socketFactory

    fun hostnameVerifier(host: String) = HostnameVerifier { name, _ -> name == host }

    /** Vrai si l’échec vient du certificat refusé (cause cherchée dans la chaîne). */
    fun isMismatch(e: Throwable): Boolean = generateSequence(e) { it.cause }.take(10).any { it is Mismatch }
}
