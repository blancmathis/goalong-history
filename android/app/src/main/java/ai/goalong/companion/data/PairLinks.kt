package ai.goalong.companion.data

import java.net.URI
import java.net.URLDecoder

/** Lecture du lien d’appairage et des saisies à la main. Pur Kotlin : testé sur la JVM. */
object PairLinks {
    const val SCHEME = "goalong-link"
    const val DEFAULT_PORT = 47731
    /** Base32 sans 0/O/1/I (contrat v1). */
    private const val ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    /** « abcd-efgh », « ABCD EFGH » → « ABCDEFGH », ou null si le code n’a pas 8 signes valides. */
    fun normalizeCode(raw: String): String? {
        val code = raw.uppercase().filter { !it.isWhitespace() && it != '-' }
        return code.takeIf { it.length == 8 && it.all { c -> c in ALPHABET } }
    }

    /** « ABCDEFGH » → « ABCD-EFGH » (affichage). */
    fun displayCode(code: String): String = if (code.length == 8) code.substring(0, 4) + "-" + code.substring(4) else code

    /** Lien complet du QR. Retourne null si le lien n’est pas un lien Goalong valide. */
    fun parse(link: String, allowDevHosts: Boolean = false): PairLink? {
        val uri = runCatching { URI(link.trim()) }.getOrNull() ?: return null
        if (!uri.scheme.equals(SCHEME, ignoreCase = true)) return null
        if (!uri.host.equals("pair", ignoreCase = true) && !uri.schemeSpecificPart.startsWith("//pair")) return null
        val query = parseQuery(uri.rawQuery ?: return null)
        val version = query["v"]?.toIntOrNull() ?: 1
        if (version != 1) return null
        val host = query["host"]?.trim() ?: return null
        // T-c1 P : un lien « Wi-Fi » porte l’empreinte du certificat du Mac. Sans elle, Tailscale seulement ;
        // avec elle, une adresse privée du Wi-Fi seulement (jamais une adresse Tailscale).
        val tls = query["tls"]?.let { PinnedTls.normalize(it) ?: return null }
        if (tls == null && !HostPolicy.isAllowed(host, allowDevHosts)) return null
        if (tls != null && !HostPolicy.isAllowedPinned(host, allowDevHosts)) return null
        val port = query["port"]?.toIntOrNull() ?: DEFAULT_PORT
        if (port !in 1..65535) return null
        val code = normalizeCode(query["code"] ?: return null) ?: return null
        val mac = query["mac"]?.trim()?.take(100)?.takeIf { it.isNotEmpty() }
        return PairLink(host, port, code, mac, tls)
    }

    /** Saisie à la main : adresse (avec ou sans « :port ») et code. */
    fun manual(address: String, code: String, allowDevHosts: Boolean = false): Result<PairLink> {
        val trimmed = address.trim()
        val host: String
        val port: Int
        val colon = trimmed.lastIndexOf(':')
        if (colon > 0 && trimmed.count { it == ':' } == 1) {
            host = trimmed.substring(0, colon)
            port = trimmed.substring(colon + 1).toIntOrNull() ?: return Result.failure(IllegalArgumentException("Port invalide."))
            if (port !in 1..65535) return Result.failure(IllegalArgumentException("Port invalide."))
        } else {
            host = trimmed
            port = DEFAULT_PORT
        }
        if (!HostPolicy.isAllowed(host, allowDevHosts)) {
            return Result.failure(IllegalArgumentException("Adresse invalide : il faut l’adresse Tailscale du Mac (100.x.y.z)."))
        }
        val normalized = normalizeCode(code)
            ?: return Result.failure(IllegalArgumentException("Le code a 8 signes, par exemple ABCD-EFGH."))
        return Result.success(PairLink(host, port, normalized, null))
    }

    private fun parseQuery(raw: String): Map<String, String> = raw.split('&').mapNotNull { part ->
        val i = part.indexOf('=')
        if (i <= 0) null else {
            val key = URLDecoder.decode(part.substring(0, i), "UTF-8")
            val value = URLDecoder.decode(part.substring(i + 1), "UTF-8")
            key to value
        }
    }.toMap()
}

/**
 * Le téléphone ne parle qu’à une adresse Tailscale (100.64.0.0/10), ou, par un lien « Wi-Fi » (T-c1 P), à une
 * adresse privée du Wi-Fi (RFC 1918) dont le certificat est épinglé. En debug : aussi l’émulateur et la boucle locale.
 */
object HostPolicy {
    fun isAllowed(host: String, allowDevHosts: Boolean): Boolean {
        if (isTailscale(host)) return true
        if (allowDevHosts && (host == "127.0.0.1" || host == "10.0.2.2")) return true
        return false
    }

    /** Hôte d’un lien « Wi-Fi » : adresse privée seulement, jamais sans l’empreinte du certificat. */
    fun isAllowedPinned(host: String, allowDevHosts: Boolean): Boolean {
        if (isPrivateLan(host)) return true
        return allowDevHosts && (host == "127.0.0.1" || host == "10.0.2.2")
    }

    /** 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16. */
    fun isPrivateLan(host: String): Boolean {
        val o = parseIpv4(host) ?: return false
        return o[0] == 10 || (o[0] == 172 && o[1] in 16..31) || (o[0] == 192 && o[1] == 168)
    }

    /** Adresse de la plage Tailscale 100.64.0.0/10. */
    fun isTailscale(host: String): Boolean {
        val octets = parseIpv4(host) ?: return false
        return octets[0] == 100 && octets[1] in 64..127
    }

    fun parseIpv4(host: String): IntArray? {
        val parts = host.split('.')
        if (parts.size != 4) return null
        val values = IntArray(4)
        for ((i, p) in parts.withIndex()) {
            // Chiffres ASCII seulement, sans zéro en tête (« 064 » peut être lu en octal ailleurs).
            if (p.isEmpty() || p.length > 3 || !p.all { c -> c in '0'..'9' } || (p.length > 1 && p[0] == '0')) return null
            val v = p.toInt()
            if (v > 255) return null
            values[i] = v
        }
        return values
    }
}
