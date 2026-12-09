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

/**
 * Client HTTP du contrat « Liaison téléphone » v1. Appels bloquants : à lancer hors du fil principal.
 * Pas de redirection, pas de cache, réponse limitée à 2 Mo.
 * Toute connexion passe par LinkGate : adresse Tailscale seulement, liée au VPN du téléphone.
 */
class GoalongApi(
    private val host: String,
    private val port: Int,
    private val token: String? = null,
    private val gate: LinkGate,
    private val connectTimeoutMs: Int = 6_000,
    private val readTimeoutMs: Int = 12_000,
) {
    private val base = "http://$host:$port"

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

    /** Plan du jour, ou null si le Mac n'en a pas (404 notFound). */
    fun plan(day: String?): DayPlan? = try {
        GoalongJson.plan(call("GET", "/v1/plan" + dayQuery(day)))
    } catch (e: GoalongApiException) {
        if (e.code == "notFound") null else throw e
    }

    /** Corps = contrat 1 de r59 (fichier d'usage, schéma 1). */
    fun sendUsage(report: JSONObject): UsageUploadResult = GoalongJson.usageUpload(call("POST", "/v1/device-usage", report))

    fun request(kind: RequestKind, listId: String, password: String): RequestResult {
        val body = JSONObject().put("listId", listId).put("password", password)
        when (kind) {
            RequestKind.PAUSE_5, RequestKind.PAUSE_15 -> body.put("kind", "pause").put("minutes", kind.minutes)
            RequestKind.STOP_ONCE -> body.put("kind", "stopOnce")
        }
        return GoalongJson.requestResult(call("POST", "/v1/requests", body))
    }

    private fun dayQuery(day: String?) = if (day != null && DAY.matches(day)) "?day=$day" else ""

    private fun call(method: String, path: String, body: JSONObject? = null, auth: Boolean = true): JSONObject {
        val connection = try {
            // Lève « vpnOff » / « badHost » avant toute ouverture : dans ce cas, aucun octet ne part.
            gate.open(host, URL(base + path))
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
            // Contrat : une requête par connexion.
            connection.setRequestProperty("Connection", "close")
            if (auth) {
                val t = token ?: throw GoalongApiException("unauthorized", GoalongJson.defaultMessage("unauthorized"), 401)
                connection.setRequestProperty("Authorization", "Bearer $t")
            }
            if (body != null) {
                val bytes = body.toString().toByteArray(Charsets.UTF_8)
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                // Corps mis en mémoire puis envoyé avec Content-Length (le Mac refuse le « chunked »).
                // Pas de mode flux : sur la JVM, un 401 en mode flux masque le corps d'erreur.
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
            throw GoalongJson.error(status, text, connection.getHeaderField("Retry-After"))
        } catch (e: HttpRetryException) {
            // JVM : un 401 sur un envoi en flux arrive ici, pas dans responseCode.
            throw GoalongJson.error(e.responseCode(), null, null)
        } catch (e: IOException) {
            throw unreachable(e)
        } finally {
            connection.disconnect()
        }
    }

    private fun unreachable(e: IOException) = GoalongApiException(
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
        private val DAY = Regex("""\d{4}-\d{2}-\d{2}""")

        /** Jour local du Mac, lu dans « now » de /v1/status (ISO avec fuseau du Mac). */
        fun macDay(status: MacStatus?): String? = status?.now?.take(10)?.takeIf { DAY.matches(it) }
    }
}
