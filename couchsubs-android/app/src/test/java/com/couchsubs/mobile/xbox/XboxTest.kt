// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.xbox

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.webrtc.EncodedImage
import org.webrtc.VideoCodecStatus
import org.webrtc.VideoDecoder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Instant

/** Sahte HTTP: istekleri kaydeder, sırayla ya da adrese göre yanıt verir. */
private class FakeHttp(private val answer: (method: String, url: String, body: String?) -> XboxHttpResponse) : XboxHttp {
    val calls = ArrayList<Triple<String, String, Map<String, String>>>()
    val bodies = ArrayList<String?>()
    override fun request(method: String, url: String, headers: Map<String, String>, body: String?): XboxHttpResponse {
        calls += Triple(method, url, headers)
        bodies += body
        return answer(method, url, body)
    }
}

private fun ok(json: String) = XboxHttpResponse(200, json)

class XboxTokensTest {
    private val now = Instant.parse("2026-11-16T10:00:00Z").toEpochMilli()

    @Test fun userTokenGetsExpiresOnLikeXalNode() {
        val token = XboxUserToken.fromResponse(JSONObject("""{"access_token":"A","refresh_token":"R","expires_in":3600,"token_type":"bearer"}"""), now)
        assertEquals("A", token.accessToken)
        assertEquals("R", token.refreshToken)
        assertEquals("2026-11-16T11:00:00Z", token.json.getString("expires_on"))
        assertEquals(3600, token.secondsValid(now))
        // Saklanan metin geri okunur (Windows'taki userToken JSON'u).
        val restored = XboxUserToken.parse(token.serialize())!!
        assertEquals(now + 3_600_000, restored.expiresOnMs)
    }

    @Test fun refreshKeepsPreviousRefreshTokenWhenMissing() {
        val first = XboxUserToken.fromResponse(JSONObject("""{"access_token":"A","refresh_token":"R","expires_in":10}"""), now)
        val second = XboxUserToken.fromResponse(JSONObject("""{"access_token":"B","expires_in":10}"""), now, first)
        assertEquals("R", second.refreshToken)
    }

    @Test fun windowsStoredTokenParses() {
        val stored = """{"token_type":"Bearer","scope":"xboxlive.signin openid profile offline_access","expires_in":3600,"ext_expires_in":3600,"access_token":"EwA","refresh_token":"M.C5","id_token":"x","expires_on":"2026-11-16T10:30:00.123Z"}"""
        val token = XboxUserToken.parse(stored)!!
        assertEquals(1800, token.secondsValid(now))
        assertNull(XboxUserToken.parse("""{"access_token":"A"}"""))
        assertNull(XboxUserToken.parse("bozuk"))
        assertNull(XboxUserToken.parse(null))
    }

    @Test fun xstsTokenWithSevenFractionDigits() {
        val token = XboxXstsToken.parse(JSONObject("""{"IssueInstant":"2026-11-16T09:00:00.1234567Z","NotAfter":"2026-11-16T10:16:00.1234567Z","Token":"T","DisplayClaims":{"xui":[{"uhs":"123"}]}}"""))
        assertEquals("T", token.token)
        assertEquals("123", token.userHash)
        assertEquals(960, token.secondsValid(now))
    }

    @Test fun homeEndpointPicksDefaultRegion() {
        val body = JSONObject("""{"gsToken":"G","durationInSeconds":14400,"offeringSettings":{"regions":[
            {"name":"WestEurope","baseUri":"https://weu.core.gssv-play-prodxhome.xboxlive.com/","isDefault":false},
            {"name":"UKSouth","baseUri":"https://uks.core.gssv-play-prodxhome.xboxlive.com","isDefault":true}]}}""")
        val endpoint = XboxHomeEndpoint.parse(body, now)
        assertEquals("https://uks.core.gssv-play-prodxhome.xboxlive.com", endpoint.baseUrl)
        assertEquals("G", endpoint.token)
        assertEquals(now + 14_400_000, endpoint.expiresAtMs)
        val first = XboxHomeEndpoint.parse(JSONObject("""{"gsToken":"G","offeringSettings":{"regions":[{"baseUri":"https://a/","isDefault":false}]}}"""), now)
        assertEquals("https://a", first.baseUrl)
        assertEquals(now + 30 * 60_000, first.expiresAtMs)
        try {
            XboxHomeEndpoint.parse(JSONObject("""{"gsToken":"G","offeringSettings":{"regions":[]}}"""), now)
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.SERVICE, error.kind)
        }
    }

    @Test fun deviceCodeAndPollErrors() {
        val code = XboxDeviceCode.parse(JSONObject("""{"user_code":"ABCD1234","device_code":"DC","verification_uri":"https://www.microsoft.com/link","expires_in":900,"interval":0}"""))
        assertEquals("ABCD1234", code.userCode)
        assertEquals(1, code.intervalSeconds)
        assertEquals(DeviceCodePoll.PENDING, DeviceCodePoll.classify(XboxHttpResponse(400, """{"error":"authorization_pending"}""")))
        assertEquals(DeviceCodePoll.SLOW_DOWN, DeviceCodePoll.classify(XboxHttpResponse(400, """{"error":"slow_down"}""")))
        assertEquals(DeviceCodePoll.EXPIRED, DeviceCodePoll.classify(XboxHttpResponse(400, """{"error":"expired_token"}""")))
        assertEquals(DeviceCodePoll.DECLINED, DeviceCodePoll.classify(XboxHttpResponse(400, """{"error":"authorization_declined"}""")))
        assertEquals(DeviceCodePoll.FAILED, DeviceCodePoll.classify(XboxHttpResponse(400, """{"error":"invalid_grant"}""")))
        assertEquals(DeviceCodePoll.PENDING, DeviceCodePoll.classify(XboxHttpResponse(503, "")))
    }

    @Test fun consoleListRequiresStreamingAndRemoteManagement() {
        val list = XboxConsole.parseList(JSONObject("""{"status":{"errorCode":"OK"},"result":[
            {"id":"F4001","name":"Salon","consoleType":"XboxSeriesX","powerState":"ConnectedStandby","consoleStreamingEnabled":true,"remoteManagementEnabled":true},
            {"id":"F4002","name":"Oda","consoleType":"XboxOne","consoleStreamingEnabled":true,"remoteManagementEnabled":false},
            {"name":"kimliksiz"}]}"""))
        assertEquals(2, list.size)
        assertTrue(list[0].streamingEnabled)
        assertEquals("XboxSeriesX", list[0].model)
        assertFalse(list[1].streamingEnabled)
        assertEquals(list[0], XboxConsole.fromJson(list[0].toJson()))
    }
}

class XboxAuthTest {
    private var clock = Instant.parse("2026-11-16T10:00:00Z").toEpochMilli()

    @Test fun deviceCodeFlowWaitsThenSaves() {
        var polls = 0
        val http = FakeHttp { _, url, _ ->
            when {
                url.endsWith("/devicecode") -> ok("""{"user_code":"U","device_code":"D","verification_uri":"https://www.microsoft.com/link","expires_in":900,"interval":5}""")
                url.endsWith("/token") -> if (++polls < 3) XboxHttpResponse(400, """{"error":"authorization_pending"}""")
                    else ok("""{"access_token":"A","refresh_token":"R","expires_in":3600}""")
                else -> error(url)
            }
        }
        var saved: XboxUserToken? = null
        val auth = XboxAuth(http, { clock }, { clock += it }, onUserToken = { saved = it })
        val code = auth.startDeviceCode()
        assertTrue(http.bodies[0]!!.contains("client_id=${XboxAuth.CLIENT_ID}"))
        assertTrue(http.bodies[0]!!.contains("scope=xboxlive.signin+openid+profile+offline_access"))
        val token = auth.pollDeviceCode(code)
        assertEquals("A", token.accessToken)
        assertEquals("A", saved?.accessToken)
        assertTrue(auth.signedIn)
        assertEquals(3, polls)
        assertTrue(http.bodies[1]!!.contains("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code"))
    }

    @Test fun deviceCodePollSurvivesNetworkDrops() {
        // Kullanıcı tarayıcıdayken arka plandaki istek kesilir; giriş bitmemeli, onay gelince tamamlanmalı.
        var polls = 0
        val http = FakeHttp { _, _, _ ->
            when (++polls) {
                1 -> XboxHttpResponse(400, """{"error":"authorization_pending"}""")
                2, 3 -> throw XboxException(XboxError.NETWORK, "Software caused connection abort")
                else -> ok("""{"access_token":"A","refresh_token":"R","expires_in":3600}""")
            }
        }
        val auth = XboxAuth(http, { clock }, { clock += it })
        assertEquals("A", auth.pollDeviceCode(XboxDeviceCode("U", "D", "u", 900, 5)).accessToken)
        assertEquals(4, polls)
    }

    @Test fun deviceCodePollGivesUpOnNetworkAfterExpiry() {
        val http = FakeHttp { _, _, _ -> throw XboxException(XboxError.NETWORK, "offline") }
        val auth = XboxAuth(http, { clock }, { clock += it })
        try {
            auth.pollDeviceCode(XboxDeviceCode("U", "D", "u", 60, 5))
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.NETWORK, error.kind)
        }
    }

    @Test fun deviceCodeExpires() {
        val http = FakeHttp { _, _, _ -> XboxHttpResponse(400, """{"error":"expired_token"}""") }
        val auth = XboxAuth(http, { clock }, { clock += it })
        try {
            auth.pollDeviceCode(XboxDeviceCode("U", "D", "u", 900, 5))
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.CODE_EXPIRED, error.kind)
        }
    }

    @Test fun chainRefreshesExpiredUserTokenAndCachesXsts() {
        val expired = XboxUserToken.fromResponse(JSONObject("""{"access_token":"OLD","refresh_token":"R","expires_in":30}"""), clock)
        val http = FakeHttp { _, url, body ->
            when {
                url.endsWith("/token") -> ok("""{"access_token":"NEW","refresh_token":"R2","expires_in":3600}""")
                url.contains("user.auth.xboxlive.com") -> {
                    assertTrue(body!!.contains("\"RpsTicket\":\"d=NEW\""))
                    ok("""{"Token":"XBL","NotAfter":"2026-11-30T00:00:00Z","DisplayClaims":{"xui":[{"uhs":"H"}]}}""")
                }
                url.contains("xsts.auth.xboxlive.com") -> ok("""{"Token":"XSTS","NotAfter":"2026-11-17T00:00:00Z","DisplayClaims":{"xui":[{"uhs":"H"}]}}""")
                url.contains("xhome.gssv-play-prod.xboxlive.com/v2/login/user") -> {
                    assertTrue(body!!.contains("\"offeringId\":\"xhome\""))
                    ok("""{"gsToken":"GS","durationInSeconds":14400,"offeringSettings":{"regions":[{"baseUri":"https://uks.example/","isDefault":true}]}}""")
                }
                else -> error(url)
            }
        }
        var saved: XboxUserToken? = null
        val auth = XboxAuth(http, { clock }, { clock += it }, expired, { saved = it })
        val home = auth.homeEndpoint()
        assertEquals("https://uks.example", home.baseUrl)
        assertEquals("R2", saved?.refreshToken)
        val calls = http.calls.size
        auth.homeEndpoint()
        auth.xsts(XboxAuth.RP_GSSV)
        assertEquals(calls, http.calls.size)
        // Konsol listesi için ayrı XSTS (http://xboxlive.com).
        auth.xsts(XboxAuth.RP_XBOXLIVE)
        assertEquals(calls + 1, http.calls.size)
        assertTrue(http.bodies.last()!!.contains("\"RelyingParty\":\"http://xboxlive.com\""))
    }

    @Test fun invalidRefreshTokenAsksForSignIn() {
        val expired = XboxUserToken.fromResponse(JSONObject("""{"access_token":"OLD","refresh_token":"R","expires_in":0}"""), clock)
        val saved = mutableListOf<XboxUserToken?>()
        val auth = XboxAuth(FakeHttp { _, _, _ -> XboxHttpResponse(400, """{"error":"invalid_grant"}""") }, { clock }, {}, expired,
            { saved.add(it) })
        try {
            auth.userAccessToken()
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.SIGN_IN_REQUIRED, error.kind)
            assertEquals(MicrosoftSignIn.EXPIRED_DETAIL, error.message)
        }
        // #1910: kayıtlı jeton silinir, ana ekranda yeniden giriş istenir.
        assertEquals(listOf<XboxUserToken?>(null), saved)
        assertFalse(auth.signedIn)
    }

    /** #1910 (CS-3URWP2): Microsoft'un "grant is expired, must sign in again" yanıtı. */
    @Test fun expiredGrantIsSignInExpired() {
        val body = """{"error":"invalid_grant","error_description":"AADSTS70000: The user could not be authenticated as the grant is expired. The user must sign in again.","error_codes":[70000]}"""
        assertTrue(MicrosoftSignIn.expired(400, body))
        assertTrue(MicrosoftSignIn.expired(400, """{"error":"invalid_request","error_description":"AADSTS700082: The refresh token has expired due to inactivity."}"""))
        assertTrue(MicrosoftSignIn.expired(401, """{"error":"interaction_required"}"""))
        // Geçici hatalar yeniden giriş değildir.
        assertFalse(MicrosoftSignIn.expired(500, body))
        assertFalse(MicrosoftSignIn.expired(503, ""))
        assertFalse(MicrosoftSignIn.expired(429, """{"error":"temporarily_unavailable"}"""))
        assertFalse(MicrosoftSignIn.expired(0, "timeout"))
        assertFalse(MicrosoftSignIn.expired(400, """{"error":"invalid_scope"}"""))
        assertEquals("Xbox: Microsoft girişinin süresi doldu (invalid_grant), yeniden giriş gerekli", MicrosoftSignIn.LOG_LINE)
    }

    @Test fun serverErrorKeepsTheToken() {
        val expired = XboxUserToken.fromResponse(JSONObject("""{"access_token":"OLD","refresh_token":"R","expires_in":0}"""), clock)
        val saved = mutableListOf<XboxUserToken?>()
        val auth = XboxAuth(FakeHttp { _, _, _ -> XboxHttpResponse(503, "") }, { clock }, {}, expired, { saved.add(it) })
        try {
            auth.userAccessToken()
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.SERVICE, error.kind)
        }
        assertTrue(saved.isEmpty())
        assertTrue(auth.signedIn)
    }

    @Test fun xstsNoXboxProfile() {
        val token = XboxUserToken.fromResponse(JSONObject("""{"access_token":"A","refresh_token":"R","expires_in":3600}"""), clock)
        val auth = XboxAuth(FakeHttp { _, url, _ ->
            if (url.contains("user.auth")) ok("""{"Token":"XBL","NotAfter":"2026-11-30T00:00:00Z","DisplayClaims":{"xui":[{"uhs":"H"}]}}""")
            else XboxHttpResponse(401, """{"Identity":"0","XErr":2148916233,"Message":""}""")
        }, { clock }, {}, token)
        try {
            auth.xsts(XboxAuth.RP_XBOXLIVE)
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.NO_XBOX_ACCOUNT, error.kind)
        }
    }
}

class XboxHomeTest {
    private val clock = Instant.parse("2026-11-16T10:00:00Z").toEpochMilli()

    private fun auth(http: XboxHttp) = XboxAuth(http, { clock }, {},
        XboxUserToken.fromResponse(JSONObject("""{"access_token":"A","refresh_token":"R","expires_in":3600}"""), clock))

    private fun tokens(url: String): XboxHttpResponse? = when {
        url.contains("user.auth") || url.contains("xsts.auth") -> ok("""{"Token":"X","NotAfter":"2026-11-30T00:00:00Z","DisplayClaims":{"xui":[{"uhs":"H"}]}}""")
        url.contains("/v2/login/user") -> ok("""{"gsToken":"GS","durationInSeconds":14400,"offeringSettings":{"regions":[{"baseUri":"https://uks.example/","isDefault":true}]}}""")
        url.contains("login.live.com") -> ok("""{"access_token":"LPT","refresh_token":"R3"}""")
        else -> null
    }

    @Test fun playStateConnectWithBridgeHeaders() {
        val http = FakeHttp { method, url, _ ->
            tokens(url) ?: when {
                url == "https://uks.example/v5/sessions/home/play" -> ok("""{"sessionPath":"v5/sessions/home/ABC-123"}""")
                url.endsWith("/state") -> ok("""{"state":"ReadyToConnect"}""")
                url.endsWith("/connect") && method == "POST" -> XboxHttpResponse(202, "")
                else -> error(url)
            }
        }
        val home = XboxHome(auth(http), http, {})
        assertEquals("ABC-123", home.play("F4001"))
        val (_, _, headers) = http.calls.first { it.second.endsWith("/play") }
        assertEquals("Bearer GS", headers["Authorization"])
        assertEquals("XboxComBrowser", headers["X-Gssv-Client"])
        assertEquals(XboxHome.DEVICE_INFO, headers["X-MS-Device-Info"])
        val play = JSONObject(http.bodies[http.calls.indexOfFirst { it.second.endsWith("/play") }]!!)
        assertEquals("F4001", play.getString("serverId"))
        assertEquals("V3;WebrtcTransport.dll", play.getJSONObject("settings").getString("nanoVersion"))
        assertEquals("ReadyToConnect", home.state("ABC-123").state)
        home.connect("ABC-123")
        assertTrue(http.bodies.last()!!.contains("\"userToken\":\"LPT\""))
        // Cihaz bilgisi geçerli JSON (Windows köprüsündeki nesneyle aynı).
        assertEquals("Surface Pro", JSONObject(XboxHome.DEVICE_INFO).getJSONObject("dev").getJSONObject("hw").getString("model"))
    }

    @Test fun sdpExchangeWaitsForResponse() {
        var gets = 0
        val http = FakeHttp { method, url, _ ->
            tokens(url) ?: when {
                url.endsWith("/sdp") && method == "POST" -> XboxHttpResponse(202, "")
                url.endsWith("/sdp") && method == "GET" -> if (++gets < 3) XboxHttpResponse(204, "")
                    else ok(JSONObject().put("exchangeResponse", """{"messageType":"answer","sdp":"v=0 answer","status":"success"}""").toString())
                else -> error(url)
            }
        }
        val home = XboxHome(auth(http), http, {})
        assertEquals("v=0 answer", home.sdp("S", "v=0 offer"))
        val offer = JSONObject(http.bodies[http.calls.indexOfFirst { it.first == "POST" && it.second.endsWith("/sdp") }]!!)
        assertEquals(8, offer.getJSONObject("configuration").getJSONObject("input").getInt("maxVersion"))
        assertEquals(3, gets)
    }

    @Test fun exchangeTimesOut() {
        val http = FakeHttp { method, url, _ -> tokens(url) ?: if (method == "POST") XboxHttpResponse(202, "") else XboxHttpResponse(204, "") }
        try {
            XboxHome(auth(http), http, {}).sdp("S", "offer")
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.TIMEOUT, error.kind)
        }
        assertEquals(XboxHome.EXCHANGE_ATTEMPTS, http.calls.count { it.first == "GET" && it.second.endsWith("/sdp") })
    }

    @Test fun iceAddsTeredoCandidates() {
        val remote = """[{"candidate":"a=candidate:1 1 UDP 100 2001:0000:4136:e378:8000:63bf:3fff:fdd2 1234 typ host ","sdpMLineIndex":0,"sdpMid":"0"},
            {"candidate":"a=candidate:2 1 UDP 1 192.168.1.20 9002 typ host ","sdpMLineIndex":0,"sdpMid":"0"},
            {"candidate":"a=end-of-candidates","sdpMLineIndex":0,"sdpMid":"0"}]"""
        val http = FakeHttp { method, url, _ ->
            tokens(url) ?: if (method == "POST") XboxHttpResponse(202, "") else ok(JSONObject().put("exchangeResponse", remote).toString())
        }
        val list = XboxHome(auth(http), http, {}).ice("S", listOf(XboxIceCandidate("candidate:1 1 udp 2122260223 192.168.1.5 50000 typ host", "0", 0)))
        assertEquals(5, list.size)
        assertEquals("a=candidate:10 1 UDP 1 192.0.2.45 9002 typ host ", list[0].candidate)
        assertEquals("a=candidate:10 1 UDP 1 192.0.2.45 40000 typ host ", list[1].candidate)
        assertEquals("candidate:10 1 UDP 1 192.0.2.45 9002 typ host", list[0].sdpLine)
        assertNull(list[4].sdpLine)
        val sent = JSONObject(http.bodies[http.calls.indexOfFirst { it.first == "POST" && it.second.endsWith("/ice") }]!!)
        assertEquals("iceCandidate", sent.getString("messageType"))
        assertEquals(1, sent.getJSONArray("candidate").length())
    }

    /** Wi-Fi'daki Xbox SDP/ICE yanıtını geç verince 7,5 sn'de bırakılıyordu; artık 30 sn beklenir (iPhone/Mac ile aynı). */
    @Test fun exchangeWaitsThirtySeconds() {
        assertEquals(30_000L, (0 until XboxHome.EXCHANGE_ATTEMPTS).sumOf { XboxHome.exchangeDelayMs(it) })
        assertEquals(250L, XboxHome.exchangeDelayMs(0))
        assertEquals(1000L, XboxHome.exchangeDelayMs(XboxHome.EXCHANGE_ATTEMPTS - 1))
    }

    /** Hizmet jetonu süresinden önce reddedilince bir kez yenilenip istek yinelenir; yeniden giriş istenmez. */
    @Test fun unauthorizedRefreshesTokenOnce() {
        var logins = 0
        var keepalives = 0
        val http = FakeHttp { _, url, _ ->
            if (url.contains("/v2/login/user")) logins++
            tokens(url) ?: if (++keepalives == 1) XboxHttpResponse(401, "") else XboxHttpResponse(204, "")
        }
        XboxHome(auth(http), http, {}).keepalive("S")
        assertEquals(2, logins)
        assertEquals(2, keepalives)
    }

    /** Kapatma isteği bir kez başarısız olunca oturum Xbox'ta açık kalıyordu; yinelenir, 404 kapanmış sayılır. */
    @Test fun closeRetriesAndTreatsMissingAsClosed() {
        var deletes = 0
        val flaky = FakeHttp { method, url, _ -> tokens(url) ?: if (method == "DELETE" && ++deletes < 3) XboxHttpResponse(500, "") else XboxHttpResponse(204, "") }
        assertNull(XboxHome(auth(flaky), flaky, {}).close("S"))
        val gone = FakeHttp { _, url, _ -> tokens(url) ?: XboxHttpResponse(404, "") }
        assertNull(XboxHome(auth(gone), gone, {}).close("S"))
        val down = FakeHttp { _, url, _ -> tokens(url) ?: XboxHttpResponse(503, "") }
        assertNotNull(XboxHome(auth(down), down, {}).close("S"))
        assertEquals(XboxHome.CLOSE_DELAYS_MS.size, down.calls.count { it.first == "DELETE" })
    }

    @Test fun serviceErrorsAreClassified() {
        val http = FakeHttp { _, url, _ -> tokens(url) ?: XboxHttpResponse(400, """{"code":"ServerInUse","message":"busy"}""") }
        try {
            XboxHome(auth(http), http, {}).play("F")
            fail()
        } catch (error: XboxException) {
            assertEquals(XboxError.BUSY, error.kind)
        }
    }
}

class TeredoTest {
    @Test fun decodesClientAddressAndPort() {
        // RFC 4380 örneği (Wikipedia): istemci 192.0.2.45, bağlantı noktası 40000.
        val info = Teredo.inspect("2001:0000:4136:e378:8000:63bf:3fff:fdd2")!!
        assertEquals("192.0.2.45", info.client4)
        assertEquals(40000, info.udpPort)
        assertEquals("192.0.2.45", Teredo.inspect("2001:0:4136:e378:8000:63bf:3fff:fdd2")!!.client4)
    }

    @Test fun parsesCompressedAndRejectsInvalid() {
        assertArrayEquals(intArrayOf(0x2001, 0, 0, 0, 0, 0, 0, 1), Teredo.parseIpv6("2001::1"))
        assertNull(Teredo.parseIpv6("192.168.1.1"))
        assertNull(Teredo.parseIpv6("2001:::1"))
        assertNull(Teredo.parseIpv6("2001:0:1"))
        assertNull(Teredo.parseIpv6("2001:zzzz::1"))
    }
}

class XboxChannelsTest {
    @Test fun clientMetadataPacketIsFifteenBytes() {
        val packet = XboxChannels.clientMetadataPacket(0, 1234.5)
        assertEquals(15, packet.size)
        val buffer = ByteBuffer.wrap(packet).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(8, buffer.getShort(0).toInt())
        assertEquals(0, buffer.getInt(2))
        assertEquals(1234.5, buffer.getDouble(6), 0.0)
        assertEquals(2, packet[14].toInt())
    }

    @Test fun idleWarningIsAnsweredWithTransactionAndGamepadPulse() {
        // #1432/#1488 günlüklerindeki ileti: yanıtsız kalınca Xbox 120 sn sonra KickForBeingIdle ile kapatıyordu.
        val warning = "{\"content\":\"{\\\"reason\\\":\\\"WarningForBeingIdle\\\",\\\"secondsUntilKick\\\":120}\",\"cv\":\"a.1\"," +
            "\"id\":\"{1B2C}\",\"target\":\"/streaming/sessionLifetimeManagement/serverInitiatedDisconnect\",\"type\":\"TransactionStart\"}"
        val notice = XboxChannels.serverNotice(warning)
        assertEquals(XboxChannels.ServerNotice("{1B2C}", "WarningForBeingIdle", 120), notice)
        assertTrue(notice!!.isIdleWarning)
        assertTrue(XboxChannels.noticeLine(notice).startsWith("Xbox boşta uyarısı (120 sn sonra kapatacak)"))
        val complete = JSONObject(XboxChannels.transactionComplete("{1B2C}"))
        assertEquals("TransactionComplete", complete.getString("type"))
        assertEquals("{1B2C}", complete.getString("id"))
        assertEquals("\"\"", complete.getString("content"))

        val kick = "{\"content\":\"{\\\"reason\\\":\\\"KickForBeingIdle\\\"}\",\"id\":\"x\",\"target\":\"/streaming/sessionLifetimeManagement/serverInitiatedDisconnect\",\"type\":\"TransactionStart\"}"
        assertFalse(XboxChannels.serverNotice(kick)!!.isIdleWarning)
        assertEquals("Xbox oturumu boşta kaldı diye kapattı (KickForBeingIdle)", XboxChannels.noticeLine(XboxChannels.serverNotice(kick)!!))
        assertNull(XboxChannels.serverNotice("{\"content\":\"{}\",\"target\":\"/streaming/properties/titleinfo\",\"type\":\"Message\"}"))
        assertNull(XboxChannels.serverNotice("{\"type\":\"HandshakeAck\"}"))

        // Input/Packet.ts: 14 bayt başlık + 1 bayt sayı + 23 bayt kumanda karesi; tür 2 = Gamepad.
        val packet = XboxChannels.gamepadPacket(9, 50.0, XboxChannels.IDLE_PULSE_LEFT_THUMB_X)
        assertEquals(38, packet.size)
        assertArrayEquals(byteArrayOf(2, 0, 9, 0, 0, 0), packet.copyOfRange(0, 6))
        assertArrayEquals(byteArrayOf(1, 0, 0, 0, 0x00, 0x10), packet.copyOfRange(14, 20))
        assertArrayEquals(ByteArray(10), packet.copyOfRange(20, 30))
        assertArrayEquals(byteArrayOf(1, 0, 0, 0, 0, 0, 0, 1), packet.copyOfRange(30, 38))
        assertArrayEquals(byteArrayOf(0, 0), XboxChannels.gamepadPacket(10, 82.0).copyOfRange(18, 20))
    }

    @Test fun frameAckPacketMatchesPlayer() {
        // Input/Packet.ts: 14 bayt başlık + 1 bayt sayı + kare başına 28 bayt; tür 1 = Metadata.
        val frames = listOf(XboxFrameAck(0x1_0000_0005L, 100, 104), XboxFrameAck(3000, 116, 120))
        val packet = XboxChannels.frameAckPacket(7, 130.0, frames)
        assertEquals(14 + 1 + 28 * 2, packet.size)
        val buffer = ByteBuffer.wrap(packet).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(1, buffer.getShort(0).toInt())
        assertEquals(7, buffer.getInt(2))
        assertEquals(130.0, buffer.getDouble(6), 0.0)
        assertEquals(2, packet[14].toInt())
        // serverDataKey alt 32 bit; varış/gönderim, çözülme/gösterim, paket anı ikişer kez.
        assertEquals(listOf(5, 100, 100, 104, 104, 130, 130), (0 until 7).map { buffer.getInt(15 + it * 4) })
        assertEquals(3000, buffer.getInt(15 + 28))
    }

    @Test fun frameAckQueueDrainsInPlayerSizedBatches() {
        val queue = XboxFrameAckQueue(capacity = 40)
        repeat(45) { queue.offer(XboxFrameAck(it.toLong(), 0, 0)) }
        val first = queue.drain()
        assertEquals(XboxChannels.MAX_FRAME_ACKS, first.size)
        // Sığa ulaşınca en eskiler düşer: 0-4 atıldı.
        assertEquals(5L, first.first().serverDataKey)
        assertEquals(11, queue.drain().size)
        assertTrue(queue.drain().isEmpty())
        // libwebrtc damgayı ms'ye yuvarlar (RtpTimestamp / 90); 90 kHz'e geri çevrilir.
        assertEquals(90_000L, XboxFrameAckQueue.serverDataKey(1000))
        assertEquals((47_721_858L * 90) and 0xFFFFFFFFL, XboxFrameAckQueue.serverDataKey(47_721_858))
    }

    @Test fun configurationMessagesMatchPlayer() {
        val messages = XboxChannels.configurationMessages().map(::JSONObject)
        assertEquals(6, messages.size)
        assertEquals("/streaming/systemUi/configuration", messages[0].getString("target"))
        assertEquals(0, JSONObject(messages[0].getString("content")).getJSONArray("systemUis").length())
        assertEquals(1920, JSONObject(messages[5].getString("content")).getInt("preferredWidth"))
        assertTrue(messages.all { it.getString("type") == "Message" })
        assertTrue(XboxChannels.isHandshakeAck("""{"type":"HandshakeAck","version":"messageV1"}"""))
        assertFalse(XboxChannels.isHandshakeAck("{bozuk"))
        assertEquals("Handshake", JSONObject(XboxChannels.HANDSHAKE).getString("type"))
    }

    @Test fun offerGetsStereo() {
        val sdp = "a=fmtp:111 minptime=10;useinbandfec=1\r\na=fmtp:112 useinbandfec=1\r\n"
        assertEquals("a=fmtp:111 minptime=10;useinbandfec=1; stereo=1\r\na=fmtp:112 useinbandfec=1\r\n", XboxChannels.mungeOffer(sdp))
    }

    @Test fun sessionIdFromPath() {
        assertEquals("ABC", XboxHome.sessionId(JSONObject("""{"sessionPath":"v5/sessions/home/ABC"}""")))
        assertNull(XboxHome.sessionId(JSONObject("{}")))
        assertNotNull(XboxHome.playBody("F", 180).getJSONObject("settings"))
        assertEquals(180, XboxHome.playBody("F", 180).getJSONObject("settings").getInt("timezoneOffsetMinutes"))
    }
}

class XboxSessionMachineTest {
    @Test fun staleFramesFromPreviousConnectionDoNotAffectReconnect() {
        val frames = XboxFrameCounter()
        val previous = frames.beginSession()
        assertEquals(1L, frames.recordFrame(previous))
        assertEquals(1L, frames.totalFrames)

        val current = frames.beginSession()
        assertEquals(0L, frames.framesInSession(current))
        assertNull(frames.recordFrame(previous))
        assertEquals(0L, frames.framesInSession(current))
        assertEquals(1L, frames.recordFrame(current))
        assertEquals(2L, frames.totalFrames)
        assertEquals(1L, frames.framesInSession(current))
    }

    @Test fun happyPath() {
        val m = XboxSessionMachine()
        assertEquals(XboxSessionMachine.Action.Play, m.start())
        assertEquals(XboxSessionMachine.Action.PollState(0), m.played())
        assertEquals(XboxSessionMachine.Action.PollState(1000), m.status("Provisioning", null))
        assertEquals(XboxSessionMachine.Action.Connect, m.status("ReadyToConnect", null))
        assertEquals(XboxSessionMachine.Action.PollState(1000), m.connected())
        // connect bir kez gönderilir.
        assertEquals(XboxSessionMachine.Action.PollState(1000), m.status("ReadyToConnect", null))
        assertEquals(XboxSessionMachine.Action.Negotiate, m.status("Provisioned", null))
        assertTrue(m.streaming())
        assertEquals(XboxSessionMachine.Phase.Streaming, m.phase)
        assertFalse(m.streaming())
    }

    /**
     * "Bir kez kopunca tekrar bağlanmıyor": görüntü gelmiş yayın koptuktan sonra Xbox eski oturumu bırakmadan yenisini
     * reddedebiliyor. Bu ret bir kez, uzun beklenip denenir; ikinci ret yayını durdurur (iPhone/Mac, Windows ile aynı).
     */
    @Test fun refusalAfterDropIsRetriedOnce() {
        val m = XboxSessionMachine()
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NETWORK, "kopma"))
        m.start(); m.played()
        val serviceTimeout = """{"message":"Agent : -2147019873 : Timed out waiting for Cloud Streaming Service to be ready."}"""
        assertEquals(XboxSessionMachine.Action.Retry(XboxSessionMachine.RECONNECT_GRACE_MS), m.status("Failed", serviceTimeout))
        m.start(); m.played()
        assertEquals(XboxSessionMachine.Action.Retry(null), m.status("Failed", """{"code":"Conflict"}"""))
        // Görüntü hiç gelmeden gelen ret eskisi gibi denenmez.
        val fresh = XboxSessionMachine()
        fresh.start(); fresh.played()
        assertEquals(XboxSessionMachine.Action.Retry(null), fresh.status("Failed", """{"code":"Conflict"}"""))
    }

    @Test fun endCauseAndKeepalive() {
        assertEquals(XboxEndCause.SERVER, XboxEndCause.of(XboxError.SERVER_CLOSED))
        assertEquals(XboxEndCause.TIMEOUT, XboxEndCause.of(XboxError.TIMEOUT))
        assertEquals(XboxEndCause.TIMEOUT, XboxEndCause.of(XboxError.NO_FIRST_FRAME))
        assertEquals(XboxEndCause.NETWORK, XboxEndCause.of(XboxError.NETWORK))
        assertEquals(XboxEndCause.NETWORK, XboxEndCause.of(XboxError.NO_PICTURE))
        assertEquals("kapanma nedeni: sunucu kapattı (Xbox görüntü kanalını kapattı)", XboxEndCause.line(XboxError.SERVER_CLOSED, "Xbox görüntü kanalını kapattı"))
        assertTrue(XboxKeepalive.sessionGone("Xbox service HTTP 404: "))
        assertFalse(XboxKeepalive.sessionGone("Xbox service HTTP 500: "))
        val keepalive = XboxKeepalive()
        assertFalse(keepalive.failed()); assertFalse(keepalive.failed())
        keepalive.succeeded()
        assertFalse(keepalive.failed()); assertFalse(keepalive.failed()); assertTrue(keepalive.failed())
    }

    @Test fun timesOutAfterMaxPolls() {
        val m = XboxSessionMachine(maxPolls = 3)
        m.start(); m.played()
        assertEquals(XboxSessionMachine.Action.PollState(1000), m.status("Provisioning", null))
        assertEquals(XboxSessionMachine.Action.PollState(1000), m.status("Provisioning", null))
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.status("Provisioning", null))
        assertEquals(XboxError.TIMEOUT, (m.phase as XboxSessionMachine.Phase.Failed).kind)
    }

    @Test fun failedStateDoesNotRetryAndClassifies() {
        val m = XboxSessionMachine()
        m.start(); m.played()
        // Konsol yayını reddetti: yeniden denemek konsolu yeniden tetikler.
        assertEquals(XboxSessionMachine.Action.Retry(null), m.status("Failed", """{"code":"ServerInUse"}"""))
        assertEquals(XboxError.BUSY, (m.phase as XboxSessionMachine.Phase.Failed).kind)
        assertFalse((m.phase as XboxSessionMachine.Phase.Failed).willRetry)
        assertEquals(XboxError.CONSOLE_UNAVAILABLE, XboxSessionMachine.classifyFailure("""{"code":"ConsoleOffline"}"""))
    }

    @Test fun stopMessageKindFollowsReasonNotOnlyErrorKind() {
        // Konsol başka yayında: kullanıcıya "o oturumu kapatın" denir.
        assertEquals(XboxSessionMachine.StopKind.BUSY,
            XboxSessionMachine.stopKind(XboxError.CONSOLE_UNAVAILABLE, """{"code":"ServerInUse"}"""))
        assertEquals(XboxSessionMachine.StopKind.BUSY, XboxSessionMachine.stopKind(XboxError.BUSY, null))
        assertEquals(XboxSessionMachine.StopKind.CONSOLE_UNAVAILABLE,
            XboxSessionMachine.stopKind(XboxError.CONSOLE_UNAVAILABLE, """{"code":"ConsoleOffline"}"""))
        // İlk kare gelmeyince tür CONSOLE_UNAVAILABLE ama "Xbox'a ulaşılamadı" yanlış olur: ham neden gösterilir.
        assertEquals(XboxSessionMachine.StopKind.OTHER,
            XboxSessionMachine.stopKind(XboxError.CONSOLE_UNAVAILABLE, "Xbox'tan 20 sn içinde görüntü gelmedi"))
    }

    /** #871: Xbox kartında Xbox'ın JSON hata nesnesi olduğu gibi görünüyordu. */
    private val cloudServiceTimeout =
        """{"message":"Agent : -2147019873 : Timed out waiting for Cloud Streaming Service to be ready. at xbox\\streaming\\manager"}"""

    @Test fun cloudStreamingServiceTimeoutIsReadableAndNotRetried() {
        assertEquals("0x8007139F", XboxSessionMachine.errorCode(cloudServiceTimeout))
        assertEquals(XboxSessionMachine.StopKind.SERVICE_NOT_READY,
            XboxSessionMachine.stopKind(XboxError.CONSOLE_UNAVAILABLE, cloudServiceTimeout))
        assertEquals(XboxSessionMachine.StopKind.SERVICE_NOT_READY,
            XboxSessionMachine.stopKind(XboxError.SERVICE, "Xbox service HTTP 500: $cloudServiceTimeout"))
        assertTrue(XboxSessionMachine.errorMessage(cloudServiceTimeout)!!
            .startsWith("""Agent : -2147019873 : Timed out waiting for Cloud Streaming Service to be ready. at xbox\streaming"""))
        // errorDetails olarak da HTTP hatası olarak da gelse yeniden denenmez.
        val fromState = XboxSessionMachine()
        fromState.start(); fromState.played()
        assertEquals(XboxSessionMachine.Action.Retry(null), fromState.status("Provisioning", cloudServiceTimeout))
        val fromHttp = XboxSessionMachine()
        assertEquals(XboxSessionMachine.Action.Retry(null), fromHttp.fail(XboxError.SERVICE, "Xbox service HTTP 500: $cloudServiceTimeout"))
        assertFalse((fromHttp.phase as XboxSessionMachine.Phase.Failed).willRetry)
    }

    @Test fun unknownXboxErrorShowsOnlyTheCode() {
        val reason = """{"message":"Agent : -2147024891 : Access is denied."}"""
        val kind = XboxSessionMachine.stopKind(XboxError.CONSOLE_UNAVAILABLE, reason)
        assertEquals(XboxSessionMachine.StopKind.START_FAILED, kind)
        assertEquals("0x80070005", XboxSessionMachine.displayReason(reason, kind, "x"))
        assertEquals("Conflict", XboxSessionMachine.displayReason("""{"code":"Conflict","message":"x"}""",
            XboxSessionMachine.StopKind.START_FAILED, "x"))
        assertEquals("0x8007139F", XboxSessionMachine.errorCode("hr 0x8007139f"))
        assertEquals(null, XboxSessionMachine.errorCode("""{"code":null,"message":"x"}"""))
        assertEquals(XboxSessionMachine.StopKind.OTHER, XboxSessionMachine.stopKind(XboxError.SERVICE, """{"message":"something odd"}"""))
        assertEquals("something odd", XboxSessionMachine.displayReason("""{"message":"something odd"}""", XboxSessionMachine.StopKind.OTHER, "x"))
        assertEquals("Xbox service HTTP 500", XboxSessionMachine.displayReason("""Xbox service HTTP 500: {"x":1}""", XboxSessionMachine.StopKind.OTHER, "x"))
        // Bilinmeyen hata yeniden deneme kuralını değiştirmez.
        assertEquals(XboxSessionMachine.Action.Retry(5000), XboxSessionMachine().fail(XboxError.SERVICE, reason))
    }

    @Test fun connectionsWithoutPictureStopAfterTwoAttempts() {
        // Eskiden görüntüsüz her bağlantı ~60 sn sürüp dört kez açılıp kapanıyordu (Xbox'ta "uzaktan oynatma başlatıldı / durduruldu").
        val m = XboxSessionMachine()
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NO_FIRST_FRAME, "Xbox'tan 30 sn içinde görüntü gelmedi"))
        assertEquals(XboxSessionMachine.Action.Retry(null), m.fail(XboxError.NO_FIRST_FRAME, "Xbox WebRTC bağlantısı kesildi (CLOSED)"))
        assertFalse((m.phase as XboxSessionMachine.Phase.Failed).willRetry)
        assertEquals(XboxSessionMachine.StopKind.NO_PICTURE,
            XboxSessionMachine.stopKind(XboxError.NO_FIRST_FRAME, "Xbox WebRTC bağlantısı kesildi (CLOSED)"))
    }

    /** #1432: ses gelip görüntü gelmeyen bağlantı yeniden denenmez; ekranda "Xbox'u tam kapatıp açın" (Windows, Mac ve iPhone'la aynı). */
    @Test fun audioWithoutPictureIsNotRetriedAndAsksForAFullRestart() {
        val reason = XboxFirstFrameWatch.noPictureReason(true)
        assertEquals("Xbox'tan 30 sn içinde görüntü gelmedi (ses geliyor, görüntü 0 bayt)", reason)
        assertEquals("Xbox'tan 30 sn içinde görüntü gelmedi", XboxFirstFrameWatch.noPictureReason(false))
        assertTrue(XboxSessionMachine.isAudioOnly(reason))
        assertEquals(XboxSessionMachine.StopKind.STUCK_PICTURE, XboxSessionMachine.stopKind(XboxError.NO_FIRST_FRAME, reason))
        assertEquals(XboxSessionMachine.StopKind.NO_PICTURE,
            XboxSessionMachine.stopKind(XboxError.NO_FIRST_FRAME, XboxFirstFrameWatch.noPictureReason(false)))
        val m = XboxSessionMachine()
        assertEquals(XboxSessionMachine.Action.Retry(null), m.fail(XboxError.NO_FIRST_FRAME, reason))
        assertFalse((m.phase as XboxSessionMachine.Phase.Failed).willRetry)
        assertFalse(m.dropLimitReached)
        assertEquals(XboxSessionMachine.Action.Retry(5000),
            XboxSessionMachine().fail(XboxError.NO_FIRST_FRAME, XboxFirstFrameWatch.noPictureReason(false)))
    }

    @Test fun pictureResetsTheNoPictureStreak() {
        var now = 1_000L
        val m = XboxSessionMachine(clock = { now })
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NO_FIRST_FRAME, "görüntü yok"))
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += XboxSessionMachine.HEALTHY_STREAM_MS
        // Görüntü geldi: görüntüsüz bağlantı dizisi baştan sayılır, bu görüntüsüz bağlantı durdurmaz.
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NO_FIRST_FRAME, "görüntü yok"))
        assertEquals(30_000L, XboxFirstFrameWatch.FIRST_FRAME_LIMIT_MS)
    }

    @Test fun shortReasonIsOneLineAndBounded() {
        assertEquals("NETWORK", XboxSessionMachine.shortReason("  ", "NETWORK"))
        assertEquals("a b", XboxSessionMachine.shortReason("a\n  b", "x"))
        val long = XboxSessionMachine.shortReason("x".repeat(500), "x")
        assertEquals(XboxSessionMachine.REASON_LIMIT, long.length)
        assertTrue(long.endsWith("…"))
    }

    @Test fun errorDetailsStopsRetrying() {
        val m = XboxSessionMachine()
        m.start(); m.played()
        // Boş ayrıntı hata sayılmaz.
        assertEquals(XboxSessionMachine.Action.PollState(1000), m.status("Provisioning", """{"code":null,"message":null}"""))
        assertEquals(XboxSessionMachine.Action.Retry(null), m.status("Provisioning", """{"code":"Conflict","message":"x"}"""))
    }

    /**
     * Oynanan (görüntü gelmiş) yayın koparsa kullanıcıya sormadan en çok iki kez, geri çekilerek (5, 15 sn) yeniden
     * bağlanılır; ikisi de kısa sürede koparsa durulur ve sınırın dolduğu bildirilir ("Xbox bağlantısı koptu"). Görüntü hiç
     * gelmediyse yine tek deneme. iPhone/Mac ve Windows'taki aynı adlı testle aynı.
     */
    @Test fun realDropReconnectsSilentlyUpToTwoTimes() {
        var now = 1_000L
        val m = XboxSessionMachine(clock = { now })
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += 120_000
        assertEquals(2, m.maxRetries)
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NETWORK, "kopma"))
        assertEquals(1, (m.phase as XboxSessionMachine.Phase.Failed).attempt)
        assertFalse(m.dropLimitReached)
        // Yeniden bağlanma da kısa sürede koptu: 15 sn sonra yine denenir, üçüncü kopmada durulur.
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += 10_000
        assertEquals(XboxSessionMachine.Action.Retry(15_000L), m.fail(XboxError.SERVER_CLOSED, "Xbox görüntü kanalını kapattı"))
        assertEquals(2, (m.phase as XboxSessionMachine.Phase.Failed).attempt)
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += 10_000
        assertEquals(XboxSessionMachine.Action.Retry(null), m.fail(XboxError.SERVER_CLOSED, "Xbox görüntü kanalını kapattı"))
        assertFalse((m.phase as XboxSessionMachine.Phase.Failed).willRetry)
        assertTrue(m.dropLimitReached)
        // Bağlanırken hata (görüntü hiç gelmedi): eskisi gibi en çok bir deneme.
        val fresh = XboxSessionMachine()
        assertEquals(1, fresh.maxRetries)
        assertEquals(XboxSessionMachine.Action.Retry(5000), fresh.fail(XboxError.NETWORK, "kopma"))
        assertEquals(XboxSessionMachine.Action.Retry(null), fresh.fail(XboxError.NETWORK, "kopma"))
    }

    @Test fun retryLine() {
        assertEquals("sessiz yeniden bağlanma 2/3: 15 sn sonra", XboxEndCause.retryLine(2, 3, 15_000))
        assertEquals("sessiz yeniden bağlanma ek deneme: 15 sn sonra", XboxEndCause.retryLine(4, 3, 15_000))
    }

    @Test fun healthyStreamResetsRetries() {
        var now = 1_000L
        val m = XboxSessionMachine(clock = { now })
        m.fail(XboxError.NETWORK, "kopma")
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += XboxSessionMachine.HEALTHY_STREAM_MS
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NETWORK, "kopma"))
        // Kısa süren yayın sayacı sıfırlamaz: ikinci deneme daha uzun bekler.
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += 1_000
        assertEquals(XboxSessionMachine.Action.Retry(15_000), m.fail(XboxError.NETWORK, "kopma"))
    }

    /**
     * #1252: birkaç dakikada bir kopan yayın. Eskiden sayaç 60 sn'lik yayından sonra sıfırlanıyordu: her kopmada yeniden
     * bağlanılıyor, Xbox'ta "uzaktan yürütme durdu / başladı" bildirimi sonsuza dek tekrarlanıyordu. Artık sayaç ancak 10 dk
     * sağlıklı yayından sonra sıfırlanır ve 10 dk içinde en çok iki sessiz yeniden bağlanma yapılır; sonra durulur.
     */
    @Test fun streamDroppingEveryFewMinutesStopsAfterTwoReconnects() {
        var now = 1_000L
        val m = XboxSessionMachine(clock = { now })
        val retries = ArrayList<Long?>()
        repeat(10) {
            if (m.dropLimitReached) return@repeat
            m.start(); m.played(); m.status("Provisioned", null); m.streaming()
            now += 3 * 60_000L
            retries += (m.fail(XboxError.NETWORK, "Xbox ICE bağlantısı koptu (failed)") as XboxSessionMachine.Action.Retry).delayMs
            now += retries.last() ?: 0
        }
        assertEquals(listOf(5000L, 15_000L, null), retries)
        assertTrue(m.dropLimitReached)
    }

    /** Kopmadan sonraki ret için tanınan deneme de oturum sınırına sayılır: döngüye ek bildirim katmaz. */
    @Test fun graceRetryCountsTowardsTheSessionLimit() {
        var now = 1_000L
        val m = XboxSessionMachine(clock = { now })
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += 3 * 60_000L
        assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NETWORK, "kopma"))
        // Xbox eski oturumu bırakmadan yenisini reddetti: bir kez, 15 sn sonra denenir (ikinci deneme).
        m.start(); m.played()
        assertEquals(XboxSessionMachine.Action.Retry(15_000), m.status("Failed", null))
        m.start(); m.played(); m.status("Provisioned", null); m.streaming()
        now += 3 * 60_000L
        assertEquals(XboxSessionMachine.Action.Retry(null), m.fail(XboxError.NETWORK, "kopma"))
        assertTrue(m.dropLimitReached)
    }

    /** #1216'nın amacı: tek, kısa bir Wi-Fi takılması kullanıcı fark etmeden kapanır; seyrek kopmalar da hep sessiz. */
    @Test fun singleDropIsSilentAndRareDropsStaySilent() {
        var now = 1_000L
        val m = XboxSessionMachine(clock = { now })
        repeat(5) {
            m.start(); m.played(); m.status("Provisioned", null); m.streaming()
            now += 25 * 60_000L
            assertEquals(XboxSessionMachine.Action.Retry(5000), m.fail(XboxError.NETWORK, "kopma"))
            assertFalse(m.dropLimitReached)
            now += 5000
        }
        // Takılmada ilk deneme Xbox eski oturumu bırakmadan düştü: ikinci deneme yine sessiz.
        m.start(); m.played(); m.status("Provisioned", null)
        assertEquals(XboxSessionMachine.Action.Retry(15_000), m.fail(XboxError.NETWORK, "kopma"))
        assertFalse(m.dropLimitReached)
    }

    /** Görüntü akarken başarısız canlı tutma (404 dahil) yayını kapatmaz; görüntü durmuşsa eskisi gibi kapatır. */
    @Test fun keepaliveFailureDoesNotEndAFlowingStream() {
        assertFalse(XboxKeepalive.shouldEnd(gone = true, exhausted = false, pictureFlowing = true))
        assertFalse(XboxKeepalive.shouldEnd(gone = false, exhausted = true, pictureFlowing = true))
        assertTrue(XboxKeepalive.shouldEnd(gone = true, exhausted = false, pictureFlowing = false))
        assertTrue(XboxKeepalive.shouldEnd(gone = false, exhausted = true, pictureFlowing = false))
        assertFalse(XboxKeepalive.shouldEnd(gone = false, exhausted = false, pictureFlowing = false))
    }

    @Test fun signInErrorsDoNotRetry() {
        val m = XboxSessionMachine()
        m.start()
        assertEquals(XboxSessionMachine.Action.Retry(null), m.fail(XboxError.SIGN_IN_REQUIRED, "giriş"))
        assertFalse((m.phase as XboxSessionMachine.Phase.Failed).willRetry)
    }

    @Test fun stopIsFinal() {
        val m = XboxSessionMachine()
        m.start(); m.played()
        m.stop()
        assertEquals(XboxSessionMachine.Action.Nothing, m.status("Provisioned", null))
        assertEquals(XboxSessionMachine.Action.Nothing, m.start())
        assertEquals(XboxSessionMachine.Action.Nothing, m.fail(XboxError.NETWORK, "x"))
    }

    @Test fun eventsOutOfOrderAreIgnored() {
        val m = XboxSessionMachine()
        assertEquals(XboxSessionMachine.Action.Nothing, m.played())
        assertEquals(XboxSessionMachine.Action.Nothing, m.status("Provisioned", null))
        assertFalse(m.streaming())
    }
}

class ReportingDecoderTest {
    /** Sahte çözücü: kaç kare istendiğini sayar. */
    private class CountingDecoder : VideoDecoder {
        var decoded = 0
        override fun initDecode(settings: VideoDecoder.Settings, callback: VideoDecoder.Callback) = VideoCodecStatus.OK
        override fun release() = VideoCodecStatus.OK
        override fun decode(frame: EncodedImage, info: VideoDecoder.DecodeInfo?): VideoCodecStatus {
            decoded++
            return VideoCodecStatus.OK
        }
        override fun getImplementationName() = "counting"
    }

    @Test fun decodeAcceptsNullInfoLikeLibwebrtc() {
        // libwebrtc'nin yerel sarmalayıcısı (sdk/android/src/jni/video_decoder_wrapper.cc) Java decode'u info = null ile
        // çağırır; null kabul etmeyen bir Kotlin imzası istisna atar ve süreç jvm.cc'deki denetimle kapanır.
        val inner = CountingDecoder()
        val decoder: VideoDecoder = ReportingDecoder(inner) { _, _, _ -> }
        val frame = EncodedImage.builder().setBuffer(ByteBuffer.allocateDirect(1), null).setCaptureTimeNs(1_000_000).createEncodedImage()
        assertEquals(VideoCodecStatus.OK, decoder.decode(frame, null))
        assertEquals(1, inner.decoded)
    }
}
