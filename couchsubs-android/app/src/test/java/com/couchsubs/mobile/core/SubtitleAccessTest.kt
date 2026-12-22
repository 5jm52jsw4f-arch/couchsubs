// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import java.net.InetAddress
import java.net.Socket
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SubtitleAccessTest {
    @Test fun sharedAccessVectors() {
        val vectors = JSONObject(Fixtures.text("subtitle-access.json"))
        val rows = vectors.getJSONArray("requests")
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            val origin = if (row.isNull("origin")) null else row.getString("origin")
            for (path in listOf("/events", "/speech/1.wav", "/voices/sample.wav", "/published.bin")) {
                val head = "GET $path${row.getString("query")} HTTP/1.1\r\nHost: localhost:8787\r\n" + (origin?.let { "Origin: $it\r\n" } ?: "")
                val request = SubtitleAccess.parse(head)!!
                val result = SubtitleAccess.authorize(request, vectors.getString("key"), row.getBoolean("legacy"))
                assertEquals(head, row.getInt("status"), result.status)
                assertEquals(head, row.getBoolean("usedLegacy"), result.legacy)
                // Paketli (http olmayan) ve kabul edilen her Origin aynen geri yansıtılır.
                val cors = if (row.getInt("status") != 403 && origin != null && !origin.startsWith("http")) "Access-Control-Allow-Origin: $origin\r\nVary: Origin\r\n" else ""
                assertEquals(cors, SubtitleAccess.cors(request))
            }
        }
        val peers = vectors.getJSONObject("peers")
        for (address in peers.keys()) assertEquals(address, peers.getBoolean(address), SubtitleAccess.isLocalPeer(InetAddress.getByName(address)))
    }
    /**
     * TV olay satırı (/tvlog, TV 0.9.116): nedeniyle günlüğe; eski satıra yaşı eklenir, denetim karakteri ve uzun satır
     * kırpılır, 10 dakikada en çok 30 satır (Mac/iPhone ve Windows'ta aynı).
     */
    @Test fun tvEventLineIsCleanedAndRateLimited() {
        val log = SubtitleAccess.TvEventLog()
        val t0 = 1_790_000_000_000L
        assertEquals("TV uygulaması olayı: hdmi rebuild (ev stalled blind 61s #1)", log.line("hdmi rebuild (ev stalled blind 61s #1)", "0", t0))
        assertEquals("TV uygulaması olayı: exit intent (keeper, running) (42 sn önce)", log.line("exit intent (keeper, running)", "42", t0))
        assertEquals("TV uygulaması olayı: a b c", log.line("a\nb\u0000c\u0085", "-3", t0))
        assertNull(log.line("   ", "0", t0))
        assertNull(log.line(null, null, t0))
        assertEquals("TV uygulaması olayı: ".length + 200, log.line("x".repeat(400), "x", t0)!!.length)
        val limited = SubtitleAccess.TvEventLog()
        for (index in 0 until 35) assertEquals(index < 30, limited.line("hdmi tune (loop $index)", "0", t0) != null)
        assertEquals("TV uygulaması olayı: page reload (stale 0.9.116>0.9.115) (sınır yüzünden 5 satır yazılmadı)",
            limited.line("page reload (stale 0.9.116>0.9.115)", "0", t0 + SubtitleAccess.TvEventLog.WINDOW_MS))
    }

    /** Reddedilen Origin günlüğe değeriyle bir kez yazılır; en çok 16 farklı değer (Mac/iPhone ve Windows'ta aynı). */
    @Test fun rejectedOriginIsLoggedOnce() {
        val log = SubtitleAccess.RejectedOrigins()
        val request = SubtitleAccess.parse("POST /pair HTTP/1.1\r\nHost: 192.168.1.20:8787\r\nOrigin: http://other.example\r\n")!!
        assertEquals(403, SubtitleAccess.authorize(request, "anahtar", true).status)
        assertEquals("altyazı sunucusu isteği reddetti (403): Origin \"http://other.example\" kabul edilmedi (yol /pair, Host 192.168.1.20:8787)", log.line(request))
        assertNull(log.line(request))
        for (index in 0 until 20) {
            val other = SubtitleAccess.parse("GET /events HTTP/1.1\r\nHost: a\r\nOrigin: http://o$index.example\r\n")!!
            assertEquals(index < 15, log.line(other) != null)
        }
    }
    @Test fun keysAndAmbiguousRequests() {
        val key = SubtitleAccess.createKey()
        assertTrue(key.matches(Regex("[A-Za-z0-9_-]{22}")))
        assertNotEquals(key, SubtitleAccess.createKey())
        for (head in listOf("Origin: null\r\nOrigin: null", "Host: localhost\r\nHost: other", " Origin: null"))
            assertNull(SubtitleAccess.parse("GET /events HTTP/1.1\r\n$head"))
        val request = SubtitleAccess.parse("GET /events?k=$key&k=$key HTTP/1.1\r\nHost: localhost")!!
        assertEquals(401, SubtitleAccess.authorize(request, key, true).status)
    }
    @Test fun keylessObsPageIsNotReportedAsOldTvApp() {
        val server = SubtitleServer(port = 0, allowLegacy = true)
        val port = server.start()
        try {
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events?viewer=obs HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                assertTrue(socket.getInputStream().bufferedReader().readLine().contains("200"))
                assertFalse(server.hasLegacyClient)
            }
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                assertTrue(socket.getInputStream().bufferedReader().readLine().contains("200"))
                assertTrue(server.hasLegacyClient)
            }
        } finally { server.stop() }
    }
    /** `link` olayı telefondaki TV paketinin sürümünü (`latest`) taşır; TV daha eskiyse paneli "TV uygulaması eski" der (#1199). */
    @Test fun linkCarriesBundledTvAppVersion() {
        val server = SubtitleServer(port = 0, allowLegacy = true)
        server.latestTvAppVersion = "0.9.95"
        val port = server.start()
        try {
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events?v=0.9.71 HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                val reader = socket.getInputStream().bufferedReader()
                var line = reader.readLine()
                while (line != null && line != "event: link") line = reader.readLine()
                val data = reader.readLine()
                assertTrue(data, data.contains("\"latest\":\"0.9.95\""))
            }
        } finally { server.stop() }
    }

    /** TV uygulaması sürümünü akışla bildirir; bildirmeyen TV (0.9.69'den eski) eski sayılır, OBS sayılmaz (#884, #891). */
    @Test fun remembersTheTvAppVersionAndTreatsSilentTvsAsOld() {
        val server = SubtitleServer(port = 0, allowLegacy = true)
        val reported = mutableListOf<String>()
        server.onTvAppVersion = { version, _ -> synchronized(reported) { reported.add(version) } }
        val port = server.start()
        try {
            assertNull(server.tvAppVersion)
            for ((query, expected) in listOf("?viewer=obs" to null, "?hdmi=2" to "", "?v=0.9.69&hdmi=2" to "0.9.69")) {
                Socket("127.0.0.1", port).use { socket ->
                    socket.soTimeout = 3000
                    socket.getOutputStream().write("GET /events$query HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                    assertTrue(socket.getInputStream().bufferedReader().readLine().contains("200"))
                    assertEquals(query, expected, server.tvAppVersion)
                }
            }
            assertEquals(listOf("", "0.9.69"), synchronized(reported) { reported.toList() })
            assertFalse(server.tvAppFromPlay)
            // Google Play'den kurulmuş TV uygulaması (TV 0.9.149+) store=play bildirir (22 Ara).
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events?v=0.9.149&store=play HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                assertTrue(socket.getInputStream().bufferedReader().readLine().contains("200"))
                assertTrue(server.tvAppFromPlay)
            }
        } finally { server.stop() }
        assertTrue(SubtitleServer.isPlayStore("play"))
        assertFalse(SubtitleServer.isPlayStore(null))
        assertFalse(SubtitleServer.isPlayStore("sideload"))
        val androidTv = com.couchsubs.mobile.tv.InstalledTv(com.couchsubs.mobile.tv.TvBrand.ANDROID_TV, "192.168.1.6")
        assertEquals(com.couchsubs.mobile.tv.TvAppStatus.Outdated(androidTv, "0.9.140", "0.9.149", fromPlay = true),
            com.couchsubs.mobile.tv.TvAppUpdate.decide(androidTv, "0.9.140", "0.9.149", fromPlay = true))
        assertTrue(com.couchsubs.mobile.tv.android.AndroidTvSetup.opensDebugPath(fromUpdate = true, hasInstalledTv = false))
        assertTrue(com.couchsubs.mobile.tv.android.AndroidTvSetup.opensDebugPath(fromUpdate = false, hasInstalledTv = true))
        assertFalse(com.couchsubs.mobile.tv.android.AndroidTvSetup.opensDebugPath(fromUpdate = false, hasInstalledTv = false))
        assertEquals("", SubtitleServer.tvAppVersion("0.9.70<script>"))
        assertTrue(SubtitleServer.isTvAppOutdated("", "0.9.69"))
        assertTrue(SubtitleServer.isTvAppOutdated("0.9.49", "0.9.69"))
        assertFalse(SubtitleServer.isTvAppOutdated("0.9.69", "0.9.69"))
        assertFalse(SubtitleServer.isTvAppOutdated("0.9.70", "0.9.69"))
        assertFalse(SubtitleServer.isTvAppOutdated("", ""))
        val tv = com.couchsubs.mobile.tv.InstalledTv(com.couchsubs.mobile.tv.TvBrand.LG, "192.168.1.5")
        assertEquals(com.couchsubs.mobile.tv.TvAppStatus.Outdated(tv, "< 0.9.69", "0.9.69"),
            com.couchsubs.mobile.tv.TvAppUpdate.decide(tv, "", "0.9.69"))
        assertEquals(com.couchsubs.mobile.tv.TvAppStatus.UpToDate("0.9.69"), com.couchsubs.mobile.tv.TvAppUpdate.decide(tv, "0.9.69", "0.9.69"))
    }

    /**
     * İki TV'li ev (LG OLED ve TCL Google TV, X, beta.105): öbür TV'nin bildirdiği sürüm kayıtlı TV'ninki sayılmaz. Adreslerden
     * biri bilinmiyorsa (adressiz Android TV, yerel olmayan bağlantı) kayıtlı TV sayılır. Mac/iPhone ve Windows ile aynı.
     */
    @Test fun tvAppReportOnlyConcernsTheSavedTv() {
        assertTrue(SubtitleServer.isFromSavedTv("192.168.1.40", "192.168.1.40"))
        assertTrue(SubtitleServer.isFromSavedTv("192.168.1.40", " 192.168.1.40 "))
        assertTrue(SubtitleServer.isFromSavedTv("192.168.1.40", "::ffff:192.168.1.40"))
        assertFalse(SubtitleServer.isFromSavedTv("192.168.1.41", "192.168.1.40"))
        assertTrue(SubtitleServer.isFromSavedTv("", "192.168.1.40"))
        assertTrue(SubtitleServer.isFromSavedTv("192.168.1.41", ""))
        assertTrue(SubtitleServer.isFromSavedTv("192.168.1.41", null))
        assertEquals("TV uygulaması kayıtlı TV'den (192.168.1.40) değil, başka bir TV'den (192.168.1.41) bağlandı, sürüm < 0.9.69; " +
            "kayıtlı TV için güncelleme ya da kurulum önerilmiyor.", SubtitleServer.otherTvReportLine("192.168.1.41", "192.168.1.40", ""))
        val lg = com.couchsubs.mobile.tv.InstalledTv(com.couchsubs.mobile.tv.TvBrand.LG, "192.168.1.40", version = "0.9.120")
        val log = mutableListOf<String>()
        val update = com.couchsubs.mobile.tv.TvAppUpdate
        assertTrue(update.concernsInstalled(lg, "192.168.1.40", "0.9.120") { log += it })
        assertFalse(update.concernsInstalled(lg, "192.168.1.41", "0.9.110") { log += it })
        assertFalse(update.concernsInstalled(lg, "192.168.1.41", "0.9.110") { log += it })
        assertEquals(1, log.size)
    }
    /** TV akışı TV ya da ağ tarafından kapanınca nedeni, ne kadar açık kaldığı ve son alındı günlükte (Mac/iPhone ve Windows aynı). */
    @Test fun tvClosedLineNamesReasonUptimeAndLastAck() {
        assertEquals("TV bağlantısı koptu (TV kapattı): 192.168.1.40, 183 sn açıktı, son alındı 14 sn önce; TV yeniden bağlanacak",
            SubtitleServer.tvClosedLine("TV kapattı", "192.168.1.40", 183, 14))
        assertEquals("TV bağlantısı koptu (yazma hatası): ?, 0 sn açıktı, son alındı yok; TV yeniden bağlanacak",
            SubtitleServer.tvClosedLine("yazma hatası", "", -1, null))
    }
    /** TV akışı açılınca adresi ve bağlı TV sayısı günlükte (Mac/iPhone ve Windows aynı). */
    @Test fun tvOpenedLineNamesHostAndCount() {
        assertEquals("TV bağlandı: 192.168.1.40, bağlı TV 1", SubtitleServer.tvOpenedLine("192.168.1.40", 1))
        assertEquals("TV bağlandı: ?, bağlı TV 2", SubtitleServer.tvOpenedLine("", 2))
    }
    /** İkinci ekran eski TV'lere tanınan anahtarsız geçişten yararlanmaz (Mac ve Windows'ta aynı durumlar). */
    @Test fun secondScreenAlwaysNeedsTheKey() {
        val cases = listOf("/view" to 401, "/view?k=yanlis" to 401, "/view?k=anahtar" to 200, "/events?viewer=second" to 401,
            "/events?viewer=second&k=anahtar" to 200, "/events" to 200, "/events?viewer=obs" to 200)
        for ((target, status) in cases) {
            val request = SubtitleAccess.parse("GET $target HTTP/1.1\r\nHost: 192.168.1.20:8787\r\n")!!
            assertEquals(target, status, SubtitleAccess.authorize(request, "anahtar", true).status)
        }
        val same = SubtitleAccess.parse("GET /events?viewer=second&k=anahtar HTTP/1.1\r\nHost: 192.168.1.20:8787\r\nOrigin: http://192.168.1.20:8787\r\n")!!
        assertEquals(200, SubtitleAccess.authorize(same, "anahtar", true).status)
    }
    /** Doğru anahtarla sayfa gelir; akış TV sayılmaz ve altyazı yalnız telefondayken de altyazıyı alır. */
    @Test fun secondScreenPageAndStream() {
        val server = SubtitleServer(port = 0, key = "dogru-anahtar", allowLegacy = true, secondScreenPage = "<html>ikinci</html>")
        server.sendsToTv = false
        val port = server.start()
        try {
            for (target in listOf("/view", "/view?k=yanlis", "/events?viewer=second")) Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET $target HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                assertTrue(target, socket.getInputStream().bufferedReader().readLine().contains("401"))
            }
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /view?k=dogru-anahtar HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                val response = socket.getInputStream().bufferedReader().readText()
                assertTrue(response.startsWith("HTTP/1.1 200"))
                assertTrue(response.contains("text/html"))
                assertTrue(response.endsWith("<html>ikinci</html>"))
            }
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events?viewer=second&k=dogru-anahtar HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                val reader = socket.getInputStream().bufferedReader()
                assertTrue(reader.readLine().contains("200"))
                Thread.sleep(200)
                assertEquals(0, server.connectedClients)
                assertFalse(server.hasLegacyClient)
                server.sendSubtitle("Merhaba", 4000)
                var line = reader.readLine()
                while (line != null && !line.contains("Merhaba")) line = reader.readLine()
                assertTrue(line!!.startsWith("data:") && line.contains("\"text\":\"Merhaba\""))
            }
        } finally { server.stop() }
    }
    @Test fun secondScreenAddressCarriesTheKey() {
        assertEquals("http://192.168.1.20:8787/view?k=a-b_C9", SecondScreen.address("192.168.1.20", 8787, "a-b_C9"))
        assertEquals("http://[fe80::1]:8787/view?k=k", SecondScreen.address("fe80::1", 8787, "k"))
        val modules = SecondScreen.qrModules("http://192.168.1.20:8787/view?k=a-b_C9")
        assertTrue(modules.size >= 21)
        assertTrue(modules.all { it.size == modules.size })
    }
    @Test fun rotationRejectsPreviousKey() {
        val server = SubtitleServer(port = 0, allowLegacy = false)
        val port = server.start()
        try {
            val old = server.accessKey
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events?k=$old HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                assertTrue(socket.getInputStream().bufferedReader().readLine().contains("200"))
                server.rotateKey(SubtitleAccess.createKey())
                assertEquals(0, server.connectedClients)
            }
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().write("GET /events?k=$old HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                assertTrue(socket.getInputStream().bufferedReader().readLine().contains("401"))
            }
        } finally { server.stop() }
    }
}
