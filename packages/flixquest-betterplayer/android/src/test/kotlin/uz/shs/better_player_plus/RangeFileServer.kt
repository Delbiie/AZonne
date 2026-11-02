package uz.shs.better_player_plus

import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.io.RandomAccessFile
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import kotlin.concurrent.thread

/**
 * A tiny HTTP/1.0 file server with single Range support, like the torrent
 * engine's (Go http.ServeContent): enough for ExoPlayer's progressive and
 * HLS loaders.
 */
class RangeFileServer(private val root: File) : AutoCloseable {
    private val socket = ServerSocket(0, 50, InetAddress.getLoopbackAddress())
    val port: Int get() = socket.localPort
    val baseUrl: String get() = "http://127.0.0.1:$port/"

    @Volatile
    var requests = 0
        private set

    init {
        thread(isDaemon = true, name = "RangeFileServer") {
            while (!socket.isClosed) {
                val client = try { socket.accept() } catch (_: Exception) { break }
                thread(isDaemon = true) { serve(client) }
            }
        }
    }

    private fun serve(client: Socket) {
        client.use { c ->
            try {
                val reader = BufferedReader(InputStreamReader(c.getInputStream(), Charsets.ISO_8859_1))
                val requestLine = reader.readLine() ?: return
                var range: String? = null
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    if (line.startsWith("Range:", ignoreCase = true)) range = line.substringAfter(':').trim()
                }
                requests++
                val parts = requestLine.split(' ')
                val method = parts[0]
                val path = URLDecoder.decode(parts[1].substringBefore('?'), "UTF-8").trimStart('/')
                val out = c.getOutputStream()
                val file = File(root, path)
                if (!file.isFile) {
                    out.write("HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n".toByteArray())
                    return
                }
                val len = file.length()
                var start = 0L
                var end = len - 1
                val m = range?.let { Regex("bytes=(\\d*)-(\\d*)").find(it) }
                if (m != null) {
                    val a = m.groupValues[1]
                    val b = m.groupValues[2]
                    if (a.isNotEmpty()) {
                        start = a.toLong()
                        if (b.isNotEmpty()) end = minOf(b.toLong(), len - 1)
                    } else if (b.isNotEmpty()) {
                        start = maxOf(0L, len - b.toLong())
                    }
                }
                val type = when (file.extension) {
                    "mkv" -> "video/x-matroska"
                    "mp4" -> "video/mp4"
                    "m3u8" -> "application/vnd.apple.mpegurl"
                    "ts" -> "video/mp2t"
                    else -> "application/octet-stream"
                }
                val count = end - start + 1
                val head = StringBuilder()
                head.append(if (m != null) "HTTP/1.0 206 Partial Content\r\n" else "HTTP/1.0 200 OK\r\n")
                head.append("Content-Type: $type\r\nAccept-Ranges: bytes\r\nContent-Length: $count\r\n")
                if (m != null) head.append("Content-Range: bytes $start-$end/$len\r\n")
                head.append("\r\n")
                out.write(head.toString().toByteArray())
                if (method != "HEAD") {
                    RandomAccessFile(file, "r").use { raf ->
                        raf.seek(start)
                        val buf = ByteArray(64 * 1024)
                        var left = count
                        while (left > 0) {
                            val n = raf.read(buf, 0, minOf(buf.size.toLong(), left).toInt())
                            if (n < 0) break
                            out.write(buf, 0, n)
                            left -= n
                        }
                    }
                }
                out.flush()
            } catch (_: java.io.IOException) {
                // the player closed the range early
            }
        }
    }

    override fun close() {
        socket.close()
    }
}
