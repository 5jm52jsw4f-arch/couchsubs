// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.Socket

/** TV uygulamalarının (LG, Samsung, Android TV) okuduğu olay biçimi: Windows'taki SubtitleServerTests ile aynı çıktı. */
class SubtitleServerTest {
    /**
     * #1709: istenen port başka bir uygulamadaysa sabit yedek porta geçilir ve dolu port bildirilir; eskiden Android'de
     * sunucu hiç açılmıyordu (Mac/iPhone ve Windows'ta rastgele porta düşülüyor, TV onu bulamıyordu).
     */
    @Test
    fun busyPortFallsBackToFixedBackupPort() {
        java.net.ServerSocket(0).use { holder ->
            val busy = holder.localPort
            val backup = java.net.ServerSocket(0).use { it.localPort }
            val server = SubtitleServer(port = busy).apply { fallbackPorts = listOf(backup) }
            try {
                assertEquals(backup, server.start())
                assertEquals(busy, server.busyPort)
            } finally {
                server.stop()
            }
        }
        val free = SubtitleServer(port = 0)
        try {
            free.start()
            assertEquals(null, free.busyPort)
        } finally {
            free.stop()
        }
    }

    @Test
    fun fixedBackupPortsAndPortLogLine() {
        assertEquals(listOf(8790, 8791), SubtitleServer.FALLBACK_PORTS)
        assertEquals("Altyazı sunucusu 8787 portunda dinliyor", SubtitleServer.portLogLine(8787, null))
        assertEquals("Altyazı sunucusu 8790 portunda dinliyor; 8787 başka bir uygulamada (TV adres verilmeden bulamayabilir)",
            SubtitleServer.portLogLine(8790, 8787))
    }

    @Test
    fun subtitleFrameMatchesDesktop() {
        val frame = SubtitleServer.subtitleFrame("Merhaba", 4000, TextBox(0.25, 0.8, 0.75, 0.87499), at = 1700000000000)
        assertEquals(
            "event: subtitle\ndata: {\"at\":1700000000000,\"box\":{\"bottom\":0.875,\"left\":0.25,\"right\":0.75,\"top\":0.8}," +
                "\"duration\":4000,\"text\":\"Merhaba\"}\n\n",
            frame,
        )
    }

    /** Ekrandaki görev satırının yeri altyazıyla `keep` alanında gider (TV altyazıyı onun üstüne taşır; Mac/Windows aynı). */
    @Test
    fun subtitleFrameCarriesTheObjectiveLine() {
        val frame = SubtitleServer.subtitleFrame("Merhaba", 4000, null, at = 1, keep = TextBox(0.46, 0.94, 0.69, 0.97))
        assertEquals(
            "event: subtitle\ndata: {\"at\":1,\"duration\":4000,\"keep\":{\"bottom\":0.97,\"left\":0.46,\"right\":0.69,\"top\":0.94}," +
                "\"text\":\"Merhaba\"}\n\n",
            frame,
        )
        // Çok parçalı yazı (görev paneli) taşımaz.
        assertFalse(SubtitleServer.subtitleFrame("A\nB", 4000, null, at = 1, paragraphs = true, keep = TextBox(0.4, 0.9, 0.6, 0.95)).contains("keep"))
    }

    @Test
    fun turkishLettersAndQuotesAreEncodedLikeSystemTextJson() {
        val frame = SubtitleServer.subtitleFrame("Işığı \"aç\"\nşimdi", 15000, null, at = 1)
        assertEquals("event: subtitle\ndata: {\"at\":1,\"duration\":15000,\"text\":\"Işığı \\\"aç\\\"\\nşimdi\"}\n\n", frame)
    }

    @Test
    fun boxValuesAreClampedAndRounded() {
        assertEquals("{\"bottom\":1,\"left\":0,\"right\":0.1235,\"top\":0.5}",
            Json.write(SubtitleServer.boxJson(TextBox(-0.2, 0.5, 0.12345678, 1.7))))
    }

    /** NaN oran BigDecimal'e çevrilirken NumberFormatException ile çöküyordu; artık 0 (Mac/iPhone ve Windows ile aynı). */
    @Test
    fun nonFiniteBoxValuesDoNotCrash() {
        assertEquals("{\"bottom\":0,\"left\":0,\"right\":1,\"top\":0}",
            Json.write(SubtitleServer.boxJson(TextBox(Double.NaN, Double.NEGATIVE_INFINITY, Double.POSITIVE_INFINITY, Double.NaN))))
    }

    @Test
    fun clearAndStyleFrames() {
        assertEquals("event: clear\ndata: {}\n\n", SubtitleServer.clearFrame())
        assertEquals(
            "event: style\ndata: {\"background\":90,\"backgroundColor\":\"#101014\",\"backgroundShape\":\"fit\",\"bold\":false,\"bottomPercent\":7,\"corners\":\"round\",\"displayMode\":\"inApp\",\"fontSize\":46," +
                "\"nameOnly\":false,\"overlayZoom\":\"auto\",\"placement\":\"cover\",\"setApart\":true,\"stackPrevious\":true,\"textColor\":\"white\",\"tightCover\":false,\"wholeLine\":false}\n\n",
            SubtitleServer.styleFrame(SubtitleStyle()),
        )
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(displayMode = TvDisplayMode.OVERLAY, textColor = SubtitleTextColor.YELLOW))
            .contains("\"displayMode\":\"overlay\""))
        // Bilerek seçilen uygulama içi ayrı gider; Otomatik eski "inApp" adını taşır (eski TV uygulaması tanısın).
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(displayMode = TvDisplayMode.IN_APP_ONLY)).contains("\"displayMode\":\"inAppOnly\""))
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle()).contains("\"displayMode\":\"inApp\""))
        val band = SubtitleServer.styleFrame(SubtitleStyle(background = 100, backgroundShape = SubtitleBackgroundShape.BAND))
        assertTrue(band.contains("\"background\":100") && band.contains("\"backgroundShape\":\"band\""))
        // Köşe (#1613): varsayılan yuvarlak, Köşeli seçilince "square" gider (Mac/iPhone ve Windows ile aynı).
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(corners = SubtitleCorners.SQUARE)).contains("\"corners\":\"square\""))
        // Katmanda TV resmi büyütüyor mu (Mac/iPhone ve Windows ile aynı değerler).
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(overlayZoom = TvOverlayZoom.NONE)).contains("\"overlayZoom\":\"none\""))
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(overlayZoom = TvOverlayZoom.ZOOMED)).contains("\"overlayZoom\":\"zoomed\""))
        // "Önceki satırları üstte tut" kapalıysa TV'ye false gider (Windows ve Mac ile aynı).
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(stackPrevious = false)).contains("\"stackPrevious\":false"))
        // "Ekran yazılarını altyazıdan ayır" kapalıysa TV'ye false gider (yoksa açık sayılır).
        assertTrue(SubtitleServer.styleFrame(SubtitleStyle(), setApart = false).contains("\"setApart\":false"))
    }

    /** Mac/iPhone SubtitleStyle.json ile aynı alanlar: zemin ve yazı rengi, yalnız ad, TV girişi. */
    @Test
    fun styleFrameCarriesColorsNameOnlyAndHdmiInput() {
        val frame = SubtitleServer.styleFrame(SubtitleStyle(backgroundColor = "#0e1a30", textHex = "#ffe066", nameOnly = true, hdmiInput = 2))
        assertTrue(frame.contains("\"backgroundColor\":\"#0E1A30\""))
        assertTrue(frame.contains("\"textHex\":\"#FFE066\""))
        assertTrue(frame.contains("\"nameOnly\":true"))
        assertTrue(frame.contains("\"hdmiInput\":2"))
        // Seçilmemiş yazı rengi ve TV girişi gönderilmez; bozuk zemin rengi varsayılana döner.
        val plain = SubtitleServer.styleFrame(SubtitleStyle(backgroundColor = "kirmizi", hdmiInput = 7))
        assertTrue(!plain.contains("textHex") && !plain.contains("hdmiInput") && plain.contains("\"backgroundColor\":\"#101014\""))
    }

    @Test
    fun helloIdentifiesTheServer() {
        val server = SubtitleServer(0, instanceId = "3f2a-b9")
        val port = server.start()
        try {
            Socket("127.0.0.1", port).use { socket ->
                socket.getOutputStream().write("GET /hello HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
                val response = socket.getInputStream().readBytes().toString(Charsets.UTF_8)
                assertTrue(response, response.startsWith("HTTP/1.1 200 OK"))
                assertTrue(!response.contains("Access-Control-Allow-Origin:"))
                // Kurulum kimliği ve bağlı TV sayısı: aynı ağdaki iki CouchSubs'ı TV bununla ayırır (GitHub #425).
                assertTrue(response, response.endsWith("{\"app\":\"couchsubs\",\"auth\":1,\"id\":\"3f2a-b9\",\"tvs\":0,\"live\":0}"))
                assertEquals("{\"app\":\"couchsubs\",\"auth\":1,\"id\":\"ab\",\"tvs\":2,\"live\":0}", SubtitleServer.helloBody("a\"b", 2))
                assertEquals("{\"app\":\"couchsubs\",\"auth\":1,\"id\":\"x\",\"tvs\":0,\"live\":1}", SubtitleServer.helloBody("x", 0, true))
                assertFalse(response.contains(server.accessKey))
            }
        } finally {
            server.stop()
        }
    }

    @Test
    fun streamsStyleSubtitleClearAndPing() {
        val server = SubtitleServer(0, pingIntervalMs = 200, clock = { 42 })
        val port = server.start()
        try {
            server.sendStyle(SubtitleStyle())
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 5000
                socket.getOutputStream().write("GET /events HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
                val reader = BufferedReader(InputStreamReader(socket.getInputStream(), Charsets.UTF_8))
                val lines = mutableListOf<String>()
                fun readUntil(until: String) {
                    while (true) {
                        val line = reader.readLine() ?: return
                        lines.add(line)
                        if (line == until) return
                    }
                }
                readUntil("retry: 2000")
                assertTrue(lines.contains("Content-Type: text/event-stream; charset=utf-8"))
                readUntil("event: style")
                val deadline = System.currentTimeMillis() + 3000
                while (server.connectedClients != 1 && System.currentTimeMillis() < deadline) Thread.sleep(10)
                assertEquals(1, server.connectedClients)
                server.sendSubtitle("Merhaba", 4000, null)
                server.clear()
                readUntil("event: clear")
                assertTrue(lines.contains("data: {\"at\":42,\"duration\":4000,\"text\":\"Merhaba\"}"))
                readUntil("event: ping")
                assertEquals("data: {}", reader.readLine())
            }
        } finally {
            server.stop()
        }
    }

    private fun get(port: Int, path: String): String = Socket("127.0.0.1", port).use { socket ->
        socket.soTimeout = 5000
        socket.getOutputStream().write("GET $path HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
        socket.getInputStream().readBytes().toString(Charsets.UTF_8)
    }

    /** TV akışını açar, `link` olayının kimliğini döner (soket açık kalır). */
    private fun openTv(port: Int, sockets: MutableList<Socket>): String {
        val socket = Socket("127.0.0.1", port)
        sockets.add(socket)
        socket.soTimeout = 5000
        socket.getOutputStream().write("GET /events?v=0.9.76 HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
        val reader = BufferedReader(InputStreamReader(socket.getInputStream(), Charsets.UTF_8))
        while (reader.readLine() != "event: link") Unit
        val data = reader.readLine()
        assertTrue(data, data.matches(Regex("data: \\{\"id\":\"[A-Za-z0-9]{16}\"\\}")))
        return data.substringAfter("\"id\":\"").substringBefore('"')
    }

    private fun waitFor(ms: Long = 3000, condition: () -> Boolean): Boolean {
        val deadline = System.currentTimeMillis() + ms
        while (!condition()) {
            if (System.currentTimeMillis() > deadline) return false
            Thread.sleep(10)
        }
        return true
    }

    /** TV akışını açar ve `link`'ten sonraki olayları (ad, veri) sırayla okuyan işlev döner. */
    private fun tvEvents(port: Int, sockets: MutableList<Socket>): () -> Pair<String, String> {
        val socket = Socket("127.0.0.1", port)
        sockets.add(socket)
        socket.soTimeout = 5000
        socket.getOutputStream().write("GET /events?v=0.9.76 HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
        val reader = BufferedReader(InputStreamReader(socket.getInputStream(), Charsets.UTF_8))
        while (reader.readLine() != "event: link") Unit
        reader.readLine()
        return {
            var name = ""
            var data = ""
            while (true) {
                val line = reader.readLine() ?: break
                if (line.startsWith("event: ")) name = line.removePrefix("event: ")
                else if (line.startsWith("data: ")) data = line.removePrefix("data: ")
                else if (line.isEmpty() && name.isNotEmpty()) break
            }
            name to data
        }
    }

    /**
     * #1198: yeni bağlanan TV önce gösterilen alanların listesini (`region-sync`; listede olmayanları kaldırır), sonra
     * her alanı `keep` bayrağıyla alır. Kopukken kaçan boşaltma olayı yüzünden çeviri ekranda kalıyordu.
     */
    @Test
    fun newStreamGetsLiveRegionsWithSync() {
        val server = SubtitleServer(0)
        val port = server.start()
        val sockets = mutableListOf<Socket>()
        try {
            server.sendRegion("q", "Selam", TextBox(0.1, 0.1, 0.3, 0.2), 0.03)
            server.sendRegion("game-phone", "Mesaj", null, null)
            server.sendRegion("bos", "Gitti", null, null)
            server.sendRegion("bos", "", null, null)
            val next = tvEvents(port, sockets)
            assertEquals("region-sync" to "{\"ids\":[\"game-phone\",\"q\"]}", next())
            val phone = next()
            assertEquals("region", phone.first)
            assertTrue(phone.second, phone.second.contains("\"id\":\"game-phone\"") && phone.second.contains("\"keep\":true"))
            val q = next()
            assertTrue(q.second, q.second.contains("\"id\":\"q\"") && q.second.contains("\"keep\":true") && q.second.contains("Selam"))
            server.clearRegions()
            assertEquals("region-clear", next().first)
            assertEquals("region-sync" to "{\"ids\":[]}", tvEvents(port, sockets)())
        } finally {
            sockets.forEach { it.close() }
            server.stop()
        }
    }

    /** Gösterilen alan (telefon kartı hariç) aralıkla `keep` bayrağıyla yenilenir: TV'deki ömrü dolup kalkmasın. */
    @Test
    fun liveRegionsAreRefreshedExceptThePhone() {
        val server = SubtitleServer(0)
        server.regionRefreshMs = 100
        val port = server.start()
        val sockets = mutableListOf<Socket>()
        try {
            val next = tvEvents(port, sockets)
            assertEquals("region-sync", next().first)
            assertTrue(waitFor { server.connectedClients == 1 })
            server.sendRegion("q", "Selam", null, null)
            server.sendRegion("game-phone", "Mesaj", null, null)
            val seen = mutableListOf<Pair<String, String>>()
            repeat(8) { seen.add(next()) }
            val kept = seen.filter { it.second.contains("\"keep\":true") }
            assertTrue(seen.toString(), kept.size >= 2)
            assertTrue(seen.toString(), kept.all { it.first == "region" && it.second.contains("\"id\":\"q\"") })
        } finally {
            sockets.forEach { it.close() }
            server.stop()
        }
    }

    /** TV akışı `link` ile kimliğini alır; `/ack` bilinen kimliğe 204, bilinmeyene 404 (Mac/iPhone ve Windows ile aynı). */
    @Test
    fun tvStreamCarriesALinkIdThatAcksAccept() {
        val server = SubtitleServer(0)
        val port = server.start()
        val sockets = mutableListOf<Socket>()
        try {
            val id = openTv(port, sockets)
            assertTrue(waitFor { server.connectedClients == 1 })
            assertTrue(get(port, "/ack?c=$id").startsWith("HTTP/1.1 204 No Content"))
            assertTrue(get(port, "/ack?c=bilinmeyen").startsWith("HTTP/1.1 404 Not Found"))
            assertTrue(get(port, "/ack").startsWith("HTTP/1.1 404 Not Found"))
            // İzleyici (OBS) kimlik almaz.
            Socket("127.0.0.1", port).use { socket ->
                socket.soTimeout = 1000
                socket.getOutputStream().write("GET /events?viewer=obs HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
                val reader = BufferedReader(InputStreamReader(socket.getInputStream(), Charsets.UTF_8))
                while (reader.readLine() != "retry: 2000") Unit
                server.clear()
                val lines = mutableListOf<String>()
                while (true) { val line = reader.readLine() ?: break; lines.add(line); if (line == "event: clear") break }
                assertFalse(lines.contains("event: link"))
            }
        } finally {
            sockets.forEach { it.close() }
            server.stop()
        }
    }

    /**
     * Alındı gönderip susan TV (uygulama arka planda askıda, bağlantı yarı açık) üç ping sonra kopmuş sayılır: bağlantı
     * kapanır, TV sayısı düşer, onTvStale çağrılır. Hiç alındı göndermeyen eski TV uygulaması bağlı kalır.
     */
    @Test
    fun silentTvThatAckedIsDroppedButOldTvStays() {
        val server = SubtitleServer(0, pingIntervalMs = 100)
        val stale = java.util.concurrent.atomic.AtomicInteger()
        server.onTvStale = { stale.incrementAndGet() }
        val port = server.start()
        val sockets = mutableListOf<Socket>()
        try {
            val acked = openTv(port, sockets)
            openTv(port, sockets)
            assertTrue(waitFor { server.connectedClients == 2 })
            assertTrue(get(port, "/ack?c=$acked").startsWith("HTTP/1.1 204"))
            assertTrue("susan TV düşmeli", waitFor { server.connectedClients == 1 })
            // Düşen bağlantının kimliği artık bilinmiyor: TV beklemeden yeniden bağlanır.
            assertTrue(get(port, "/ack?c=$acked").startsWith("HTTP/1.1 404"))
            Thread.sleep(500)
            assertEquals(1, server.connectedClients)
            // #1055: TV'nin başka bağlantısı açıkken bekçi yenilenmez (yenilenen bekçi LG'de uygulamayı yeniden başlatıyordu).
            assertEquals(0, stale.get())
            assertEquals(300L, SubtitleServer.ackTimeoutMs(100))
        } finally {
            sockets.forEach { it.close() }
            server.stop()
        }
    }

    /** #1055: alındı gönderen TV ping turları boyunca düşmez; TV'nin tek bağlantısı susunca onTvStale bir kez çağrılır. */
    @Test
    fun onlyTheLastSilentTvConnectionRenewsTheKeeper() {
        val server = SubtitleServer(0, pingIntervalMs = 100)
        val stale = java.util.concurrent.atomic.AtomicInteger()
        server.onTvStale = { stale.incrementAndGet() }
        val port = server.start()
        val sockets = mutableListOf<Socket>()
        try {
            val id = openTv(port, sockets)
            assertTrue(waitFor { server.connectedClients == 1 })
            repeat(10) {
                assertTrue(get(port, "/ack?c=$id").startsWith("HTTP/1.1 204"))
                Thread.sleep(80)
            }
            assertEquals(1, server.connectedClients)
            assertEquals(0, stale.get())
            assertTrue(waitFor { server.connectedClients == 0 })
            assertTrue(waitFor { stale.get() == 1 })
            Thread.sleep(400)
            assertEquals(1, stale.get())
        } finally {
            sockets.forEach { it.close() }
            server.stop()
        }
    }

    /** #1055: alındısız sayılan ping turlarıdır, geçen saat değil: ping gitmedikçe (zamanlayıcı gecikti) TV düşmez. */
    @Test
    fun tvIsDroppedOnlyAfterMissedPingTurns() {
        val server = SubtitleServer(0, pingIntervalMs = 3_600_000)
        val port = server.start()
        val sockets = mutableListOf<Socket>()
        try {
            val id = openTv(port, sockets)
            assertTrue(waitFor { server.connectedClients == 1 })
            assertTrue(get(port, "/ack?c=$id").startsWith("HTTP/1.1 204"))
            Thread.sleep(300)
            repeat(SubtitleServer.ACK_MISS_LIMIT) { assertFalse(server.dropSilentTvs()) }
            assertEquals(1, server.connectedClients)
            assertTrue(server.dropSilentTvs())
            assertEquals(0, server.connectedClients)
        } finally {
            sockets.forEach { it.close() }
            server.stop()
        }
    }

    /**
     * Eski TV uygulaması (sürüm bildirmeyen; 0.9.7'den önceki sürümler `clear` gelir gelmez satırı kaldırır): `clear` ona
     * satırın en az görünme süresi dolunca gider, yeni TV'ye hemen. Arada yeni satır gelirse eski `clear` hiç gitmez
     * (Mac ve Windows ile aynı).
     */
    @Test
    fun clearReachesOldTvAppsOnlyAfterTheLineWasReadable() {
        val server = SubtitleServer(0)
        val port = server.start()
        try {
            fun open(path: String): BufferedReader {
                val socket = Socket("127.0.0.1", port)
                socket.soTimeout = 8000
                socket.getOutputStream().write("GET $path HTTP/1.1\r\nHost: x\r\n\r\n".toByteArray())
                return BufferedReader(InputStreamReader(socket.getInputStream(), Charsets.UTF_8)).also { reader ->
                    while (reader.readLine() != "retry: 2000") Unit
                }
            }
            val old = open("/events")
            val fresh = open("/events?v=0.9.71")
            val deadline = System.currentTimeMillis() + 3000
            while (server.connectedClients != 2 && System.currentTimeMillis() < deadline) Thread.sleep(10)
            assertEquals(2, server.connectedClients)
            fun events(reader: BufferedReader): MutableList<Pair<String, Long>> {
                val seen = mutableListOf<Pair<String, Long>>()
                while (true) {
                    val line = reader.readLine() ?: return seen
                    if (!line.startsWith("event: ")) continue
                    seen.add(line to System.currentTimeMillis())
                    if (line == "event: clear") return seen
                }
            }
            var oldSeen: List<Pair<String, Long>> = emptyList()
            val reading = Thread { oldSeen = events(old) }.apply { start() }
            val start = System.currentTimeMillis()
            server.sendSubtitle("Selam", 4000, null)
            server.clear()
            val freshSeen = events(fresh)
            assertTrue("Yeni TV satırı kendisi tutar: clear hemen gider", freshSeen.last().second - start < 1000)
            // Satır kalkmadan yeni satır geldi: eski TV'ye bekleyen clear gitmez, yenisininki süresi dolunca gider.
            Thread.sleep(500 - (System.currentTimeMillis() - start).coerceAtMost(500))
            server.sendSubtitle("Yeni", 4000, null)
            server.clear()
            reading.join(8000)
            assertEquals(2, oldSeen.count { it.first == "event: subtitle" })
            // İkinci satır 0,5 sn'de geldi; 4 harf → 2,24 sn tutulur.
            assertTrue(oldSeen.last().first == "event: clear" && oldSeen.last().second - start > 2500)
            assertEquals(2240L, SubtitleServer.legacyClearHoldMs(4))
            assertEquals(5000L, SubtitleServer.legacyClearHoldMs(500))
        } finally {
            server.stop()
        }
    }

    @Test
    fun subtitlesStayOffTheTvWhenShownOnThePhone() {
        val server = SubtitleServer(0)
        server.sendsToTv = false
        val events = mutableListOf<SubtitleEvent>()
        server.onEvent = { events.add(it) }
        server.sendSubtitle("Merhaba", 1000, null)
        server.clear()
        assertEquals(listOf(SubtitleEvent.Subtitle("Merhaba", 1000), SubtitleEvent.Cleared), events)
    }

    /** Altyazının oyundaki yeri olayla da gider (Mac/Windows'taki pencere "Yazı kadar" kutuyu onu örtecek kadar büyütür). */
    @Test
    fun localListenerGetsTheSubtitleBox() {
        val server = SubtitleServer(0)
        server.sendsToTv = false
        val events = mutableListOf<SubtitleEvent>()
        server.onEvent = { events.add(it) }
        val box = TextBox(0.25, 0.8, 0.75, 0.9)
        server.sendSubtitle("Merhaba", 4000, box)
        assertEquals(listOf(SubtitleEvent.Subtitle("Merhaba", 4000, box = box)), events)
    }

    /** Ekranın büyük kısmını kaplayan opak kutu TV'ye gitmez (LG'de "siyah ekran"; Windows/Mac ile aynı kural). */
    @Test
    fun dropsBoxesCoveringMostOfTheScreen() {
        fun item(box: TextBox) = ScreenTranslation.Item("Hi", "Selam", box, 0.03)
        val small = item(TextBox(0.5, 0.5, 0.6, 0.55))
        val huge = item(TextBox(0.0, 0.0, 1.0, 0.9))
        assertEquals("Selam" to listOf(small), SubtitleServer.guarded("Selam", TextBox(0.0, 0.0, 1.0, 0.9), listOf(small, huge)))
        assertEquals("", SubtitleServer.guarded("Selam", TextBox(0.0, 0.0, 1.0, 1.0), null).first)
        val many = (0 until 10).map { item(TextBox(0.0, it * 0.1, 0.5, it * 0.1 + 0.1)) }
        assertEquals("", SubtitleServer.guarded("y", TextBox(0.0, 0.0, 0.5, 1.0), many).first)
        assertEquals("Görev" to null, SubtitleServer.guarded("Görev", TextBox(0.7, 0.05, 0.95, 0.1), null))
        assertFalse(SubtitleServer.regionFrame("auto-1", "Selam", TextBox(0.0, 0.0, 1.0, 1.0), 0.03).contains("Selam"))
    }

    /** Köşe ayarının kaydı (#1613): eski kayıtta anahtar yok ya da tanınmayan değer → yuvarlak; yazılan ad geri okunur. */
    @Test
    fun cornersMigrateToRoundAndRoundTrip() {
        assertEquals(SubtitleCorners.ROUND, SubtitleStyle().corners)
        assertEquals(SubtitleCorners.ROUND, SubtitleCorners.stored(null))
        assertEquals(SubtitleCorners.ROUND, SubtitleCorners.stored("OVAL"))
        assertEquals(SubtitleCorners.ROUND, SubtitleCorners.stored("square"))
        SubtitleCorners.entries.forEach { assertEquals(it, SubtitleCorners.stored(it.name)) }
        assertEquals(0, SubtitleCorners.SQUARE.pick(6, 0))
        assertEquals(6, SubtitleCorners.ROUND.pick(6, 0))
    }
}
