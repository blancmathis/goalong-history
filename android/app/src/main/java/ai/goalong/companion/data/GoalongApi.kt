package ai.goalong.companion.data

import org.json.JSONException
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpRetryException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit

/**
 * Client HTTP du contrat « Liaison téléphone » v1. Appels bloquants : à lancer hors du fil principal.
 * Pas de redirection, pas de cache, réponse limitée à 2 Mo.
 * Toute connexion passe par LinkGate : adresse Tailscale seulement, liée au VPN du téléphone.
 *
 * Règles du Mac (journal du contrat, 2026-12-09 05:15Z et 05:26Z) :
 * - `Host` = hôte:port du QR, `Content-Type: application/json` sur chaque POST, jamais d'`Origin`.
 * - Une requête par connexion, et deux connexions ouvertes au plus pour toute l’app (le Mac ferme la
 *   5e d’une même adresse sans répondre).
 * - Corps de 8 Ko au plus, sauf l’envoi d’usage (2 Mo) : un corps trop grand ne part pas.
 * - Le Mac abandonne une requête en attente après 10 s sans rien appliquer : 503 « timedOut » (journal
 *   10:55Z). Le téléphone attend plus longtemps que lui (lecture : 12 s) et rend « busy » : la demande se
 *   réessaie sans risque. Repli pour un Mac plus ancien (503 « disabled ») : un 503 reçu tard.
 */
class GoalongApi(
    private val host: String,
    private val port: Int,
    private val token: String? = null,
    private val gate: LinkGate,
    private val connectTimeoutMs: Int = 6_000,
    private val readTimeoutMs: Int = READ_TIMEOUT_MS,
    /** Repli (Mac sans « timedOut ») : un 503 reçu après ce délai vient d’une requête que le Mac a laissée attendre, puis abandonnée. */
    private val busyAfterMs: Long = 9_000,
    /** T-c1 P : empreinte du certificat du Mac (lien « Wi-Fi ») : HTTPS épinglé au lieu de HTTP dans Tailscale. */
    private val tls: String? = null,
) {
    private val base = (if (tls != null) "https" else "http") + "://$host:$port"

    fun pair(code: String, deviceId: String, deviceName: String, appVersion: String): PairResult {
        val body = JSONObject()
            .put("code", code)
            .put("deviceId", deviceId)
            .put("deviceName", deviceName)
            .put("platform", "android")
            .put("appVersion", appVersion)
        return GoalongJson.pair(call("POST", "/v1/pair", body, auth = false))
    }

    fun status(): MacStatus = GoalongJson.status(call("GET", "/v1/status"))

    fun today(day: String?): Today = GoalongJson.today(call("GET", "/v1/today" + dayQuery(day)))

    fun blockLists(): List<BlockList> = GoalongJson.blockLists(call("GET", "/v1/block-lists"))

    /** Plan du jour, ou null si le Mac n’en a pas (404 notFound). */
    fun plan(day: String?): DayPlan? = try {
        GoalongJson.plan(call("GET", "/v1/plan" + dayQuery(day)))
    } catch (e: GoalongApiException) {
        if (e.code == "notFound") null else throw e
    }

    /** Corps = contrat 1 de r59 (fichier d’usage, schéma 1). */
    fun sendUsage(report: JSONObject): UsageUploadResult =
        GoalongJson.usageUpload(call("POST", "/v1/device-usage", report, maxBodyBytes = MAX_USAGE_BYTES))

    fun request(kind: RequestKind, listId: String, password: String): RequestResult {
        // Contrat : mot de passe de 4096 octets au plus. Plus long : il ne part pas.
        if (password.toByteArray(Charsets.UTF_8).size > MAX_PASSWORD_BYTES) {
            throw GoalongApiException("badRequest", "Mot de passe trop long.", 0)
        }
        val body = JSONObject().put("listId", listId).put("password", password)
        when (kind) {
            RequestKind.PAUSE_5, RequestKind.PAUSE_15 -> body.put("kind", "pause").put("minutes", kind.minutes)
            RequestKind.STOP_ONCE -> body.put("kind", "stopOnce")
        }
        return GoalongJson.requestResult(call("POST", "/v1/requests", body))
    }

    /**
     * Demande de modification d’une liste (journal 22:25Z). 200 « applied » : fait tout de suite (le changement
     * renforce, ou rien ne protège ce qu’il affaiblit). 202 « pending » : à valider sur le Mac, où le mot de
     * passe se tape. Le corps ne porte jamais de mot de passe (le Mac répondrait 400).
     */
    fun requestChange(listId: String, change: ListChange): ChangeRequest {
        val body = JSONObject().put("kind", "change").put("listId", listId).put("change", GoalongJson.changeBody(change))
        val result = GoalongJson.changeRequest(call("POST", "/v1/requests", body))
        // Sans identifiant, une demande en attente ne pourrait ni se suivre ni s’annuler.
        if (result.pending && !REQUEST_ID.matches(result.requestId)) {
            throw GoalongApiException("badResponse", "Réponse incomplète du Mac (requestId).", 202)
        }
        return result
    }

    /** État d’une demande. null : le Mac ne la connaît plus (404) ; relire les listes pour savoir. */
    fun changeStatus(requestId: String): ChangeRequest? = knownOrNull { call("GET", requestPath(requestId)) }

    /** Annule une demande en attente (elle devient « expired », la fenêtre du Mac se ferme). Finie : inchangée. */
    fun cancelChange(requestId: String): ChangeRequest? = knownOrNull { call("POST", requestPath(requestId) + "/cancel", JSONObject()) }

    private fun knownOrNull(read: () -> JSONObject): ChangeRequest? = try {
        GoalongJson.changeRequest(read())
    } catch (e: GoalongApiException) {
        if (e.code == "notFound") null else throw e
    }

    /** L’identifiant vient du Mac et entre dans le chemin : un uuid, rien d’autre. */
    private fun requestPath(requestId: String): String {
        if (!REQUEST_ID.matches(requestId)) throw GoalongApiException("badRequest", "Identifiant de demande invalide.", 0)
        return "/v1/requests/$requestId"
    }

    private fun dayQuery(day: String?) = if (day != null && DAY.matches(day)) "?day=$day" else ""

    private fun call(
        method: String,
        path: String,
        body: JSONObject? = null,
        auth: Boolean = true,
        maxBodyBytes: Int = MAX_BODY_BYTES,
    ): JSONObject {
        val bytes = body?.toString()?.toByteArray(Charsets.UTF_8)
        // Le Mac refuserait ce corps (413) : on ne l’envoie pas.
        if (bytes != null && bytes.size > maxBodyBytes) {
            throw GoalongApiException(TOO_LARGE, GoalongJson.defaultMessage(TOO_LARGE), 0)
        }
        val bearer = if (auth) {
            token ?: throw GoalongApiException("unauthorized", GoalongJson.defaultMessage("unauthorized"), 401)
        } else {
            null
        }
        val free = try {
            SLOTS.tryAcquire(SLOT_WAIT_SECONDS, TimeUnit.SECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            false
        }
        if (!free) throw GoalongApiException("unreachable", "Le Mac ne répond pas.", 0)
        try {
            return exchange(method, path, bytes, bearer)
        } finally {
            SLOTS.release()
        }
    }

    private fun exchange(method: String, path: String, bytes: ByteArray?, bearer: String?): JSONObject {
        val started = System.nanoTime()
        val connection = try {
            // Lève « vpnOff » / « badHost » avant toute ouverture : dans ce cas, aucun octet ne part.
            gate.open(host, URL(base + path), tls)
        } catch (e: IOException) {
            throw unreachable(e)
        }
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = connectTimeoutMs
            connection.readTimeout = readTimeoutMs
            connection.requestMethod = method
            connection.setRequestProperty("Accept", "application/json")
            // Contrat : Host = hôte:port du QR, exactement (sinon 400). C’est déjà ce que met la connexion
            // pour un port autre que 80 ; on l’écrit pour que ce soit vrai aussi pour le port 80.
            // (La JVM des tests ignore cette ligne : elle met elle-même hôte:port.)
            connection.setRequestProperty("Host", "$host:$port")
            // Contrat : une requête par connexion, aucune connexion gardée ouverte.
            connection.setRequestProperty("Connection", "close")
            if (bearer != null) connection.setRequestProperty("Authorization", "Bearer $bearer")
            if (bytes != null) {
                connection.doOutput = true
                // Contrat : chaque POST porte ce type, sinon 400.
                connection.setRequestProperty("Content-Type", "application/json")
                // Corps mis en mémoire puis envoyé avec Content-Length (le Mac refuse le « chunked »).
                // Pas de mode flux : sur la JVM, un 401 en mode flux masque le corps d’erreur.
                connection.outputStream.use { it.write(bytes) }
            }
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.use { readLimited(it) } ?: ""
            if (status in 200..299) {
                return try {
                    JSONObject(text)
                } catch (e: JSONException) {
                    throw GoalongApiException("badResponse", "Réponse illisible du Mac.", status)
                }
            }
            val error = GoalongJson.error(status, text, connection.getHeaderField("Retry-After"))
            // Le Mac a laissé attendre la requête puis l’a abandonnée : rien n’est appliqué. Il le dit
            // (« timedOut ») ; un Mac plus ancien répond 503 « disabled », reconnu au temps écoulé.
            val late = status == 503 && (System.nanoTime() - started) / 1_000_000 >= busyAfterMs
            if (error.code == TIMED_OUT || late) throw GoalongApiException(BUSY, GoalongJson.defaultMessage(BUSY), status)
            throw error
        } catch (e: HttpRetryException) {
            // JVM : un 401 sur un envoi en flux arrive ici, pas dans responseCode.
            throw GoalongJson.error(e.responseCode(), null, null)
        } catch (e: IOException) {
            throw unreachable(e)
        } finally {
            connection.disconnect()
        }
    }

    private fun unreachable(e: IOException) = if (PinnedTls.isMismatch(e)) {
        GoalongApiException(BAD_CERTIFICATE, BAD_CERTIFICATE_MESSAGE, 0)
    } else GoalongApiException(
        code = "unreachable",
        message = if (e is SocketTimeoutException) {
            "Le Mac ne répond pas."
        } else {
            "Mac injoignable."
        },
        httpStatus = 0,
    )

    private fun readLimited(input: InputStream): String {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(8 * 1024)
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            out.write(buffer, 0, n)
            if (out.size() > MAX_RESPONSE_BYTES) throw GoalongApiException("badResponse", "Réponse trop grande.", 200)
        }
        return out.toString("UTF-8")
    }

    companion object {
        private const val MAX_RESPONSE_BYTES = 2 * 1024 * 1024

        /** Corps d’un POST : 8 Ko au plus (413 au-delà), sauf l’envoi d’usage. */
        const val MAX_BODY_BYTES = 8 * 1024
        const val MAX_USAGE_BYTES = 2 * 1024 * 1024
        const val MAX_PASSWORD_BYTES = 4096

        /** Le Mac abandonne après 10 s : le téléphone ne doit jamais abandonner avant lui. */
        const val READ_TIMEOUT_MS = 12_000

        /** Le Mac accepte 4 connexions par adresse ; l’app (écran et envoi de fond) n’en ouvre jamais plus de 2. */
        const val MAX_CONNECTIONS = 2
        private val SLOTS = Semaphore(MAX_CONNECTIONS, true)
        private const val SLOT_WAIT_SECONDS = 30L

        const val TOO_LARGE = "tooLarge"
        const val BUSY = "busy"

        /** Le Mac (ou une autre machine du Wi-Fi) présente un autre certificat que celui du QR : rien n’est parti. */
        const val BAD_CERTIFICATE = "badCertificate"
        const val BAD_CERTIFICATE_MESSAGE = "Ce Mac ne présente pas le certificat attendu. Reliez de nouveau ce téléphone."

        /** Code du Mac pour une requête restée en attente plus de 10 s. L’app le rend en « busy ». */
        const val TIMED_OUT = "timedOut"
        private val DAY = Regex("""\d{4}-\d{2}-\d{2}""")
        private val REQUEST_ID = Regex("""[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}""")

        /** Jour local du Mac, lu dans « now » de /v1/status (ISO avec fuseau du Mac). */
        fun macDay(status: MacStatus?): String? = status?.now?.take(10)?.takeIf { DAY.matches(it) }
    }
}
