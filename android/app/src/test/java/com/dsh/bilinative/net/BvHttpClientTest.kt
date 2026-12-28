package com.dsh.bilinative.net

import okhttp3.Headers
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class BvHttpClientTest {
    @Test
    fun cdnOmitsCookiesAndPreservesPlaybackHeadersThroughRedirect() {
        ServerSocket(0, 2, InetAddress.getByName("127.0.0.1")).use { server ->
            server.soTimeout = 5_000
            val requests = FutureTask {
                listOf(
                    respond(
                        server,
                        "GET /media HTTP/1.1",
                        "HTTP/1.1 302 Found\r\nLocation: /segment\r\nSet-Cookie: theme=dark; Path=/\r\n" +
                            "Content-Length: 0\r\nConnection: close\r\n\r\n",
                    ),
                    respond(
                        server,
                        "GET /segment HTTP/1.1",
                        "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes 0-4/10\r\n" +
                            "Content-Length: 5\r\nConnection: close\r\n\r\nvideo",
                    ),
                )
            }
            thread(isDaemon = true) { requests.run() }

            val request = Request.Builder()
                .url("http://127.0.0.1:${server.localPort}/media")
                .header("Cookie", "theme=light")
                .header("Referer", BvHttpClient.REFERER)
                .header("User-Agent", BvHttpClient.USER_AGENT)
                .header("Range", "bytes=0-4")
                .build()

            val baseClient = OkHttpClient.Builder().callTimeout(5, TimeUnit.SECONDS).build()
            BvHttpClient.newCdnClient(baseClient).newCall(request).execute().use {
                assertEquals(206, it.code)
                assertEquals("video", it.body?.string())
            }
            for (headers in requests.get(5, TimeUnit.SECONDS)) {
                assertNull(headers["Cookie"])
                assertEquals(BvHttpClient.REFERER, headers["Referer"])
                assertEquals(BvHttpClient.USER_AGENT, headers["User-Agent"])
                assertEquals("bytes=0-4", headers["Range"])
            }
        }
    }

    private fun respond(server: ServerSocket, requestLine: String, response: String): Headers =
        server.accept().use { socket ->
            socket.soTimeout = 5_000
            val reader = socket.getInputStream().bufferedReader(Charsets.US_ASCII)
            assertEquals(requestLine, reader.readLine())
            val headers = Headers.Builder()
            generateSequence(reader::readLine).takeWhile { it.isNotEmpty() }.forEach { headers.add(it) }
            socket.getOutputStream().write(response.toByteArray(Charsets.US_ASCII))
            headers.build()
        }
}
