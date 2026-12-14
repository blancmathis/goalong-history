package ai.goalong.companion

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/** Petit serveur HTTP/1.1 pour les tests (ServerSocket seulement : marche aussi avec android.jar). */
class TinyHttpServer(private val handler: (Request) -> Response) : AutoCloseable {
    data class Request(val method: String, val path: String, val query: String?, val headers: Map<String, String>, val body: String)
    data class Response(val status: Int, val body: String, val headers: Map<String, String> = emptyMap())

    private val socket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    val port: Int get() = socket.localPort
    val requests = java.util.Collections.synchronizedList(mutableListOf<Request>())

    private val acceptor = thread(isDaemon = true, name = "tiny-http") {
        while (!socket.isClosed) {
            val client = runCatching { socket.accept() }.getOrNull() ?: break
            thread(isDaemon = true) { serve(client) }
        }
    }

    private fun serve(client: Socket) = client.use { s ->
        val input = BufferedInputStream(s.getInputStream())
        fun line(): String {
            val out = ByteArrayOutputStream()
            while (true) {
                val b = input.read()
                if (b < 0 || b == '\n'.code) break
                if (b != '\r'.code) out.write(b)
            }
            return out.toString("UTF-8")
        }
        val requestLine = line().split(' ')
        if (requestLine.size < 2) return@use
        val headers = LinkedHashMap<String, String>()
        while (true) {
            val h = line()
            if (h.isEmpty()) break
            val i = h.indexOf(':')
            if (i > 0) headers[h.substring(0, i).trim().lowercase()] = h.substring(i + 1).trim()
        }
        val length = headers["content-length"]?.toIntOrNull() ?: 0
        val body = ByteArray(length)
        var read = 0
        while (read < length) {
            val n = input.read(body, read, length - read)
            if (n < 0) break
            read += n
        }
        val target = requestLine[1]
        val q = target.indexOf('?')
        val request = Request(
            method = requestLine[0],
            path = if (q >= 0) target.substring(0, q) else target,
            query = if (q >= 0) target.substring(q + 1) else null,
            headers = headers,
            body = String(body, Charsets.UTF_8),
        )
        requests += request
        val response = handler(request)
        val bytes = response.body.toByteArray(Charsets.UTF_8)
        val head = StringBuilder()
            .append("HTTP/1.1 ").append(response.status).append(" X\r\n")
            .append("Content-Type: application/json; charset=utf-8\r\n")
            .append("Content-Length: ").append(bytes.size).append("\r\n")
            .append("Connection: close\r\n")
        response.headers.forEach { (k, v) -> head.append(k).append(": ").append(v).append("\r\n") }
        head.append("\r\n")
        val out = s.getOutputStream()
        out.write(head.toString().toByteArray(Charsets.UTF_8))
        out.write(bytes)
        out.flush()
    }

    override fun close() {
        socket.close()
        acceptor.join(1000)
    }
}
