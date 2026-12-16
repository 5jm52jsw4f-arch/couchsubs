// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import com.couchsubs.mobile.core.SubtitleAccess
import com.couchsubs.mobile.core.TvAppPlatform
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Android TV olarak kaydedilmiş Samsung TV'nin kaydını onarma (#1862, CS-3C4DQ9). Ortak deneme dosyası
 * fixtures/tv-brand-repair.json (core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac/iPhone `TVBrandRepairTests`, Windows
 * `TvBrandRepairTests` aynı dosyayı okur).
 */
class TvBrandRepairTest {
    private fun JSONObject.text(name: String): String? = if (has(name) && !isNull(name)) getString(name) else null

    private fun brand(text: String?, fallback: TvBrand) = when (text) {
        "samsung" -> TvBrand.SAMSUNG
        "androidTV" -> TvBrand.ANDROID_TV
        "lg" -> TvBrand.LG
        else -> fallback
    }

    private fun read(item: JSONObject, fallback: TvBrand, host: String? = null) =
        FoundTv(item.text("name") ?: "", host ?: item.text("host") ?: "", brand(item.text("brand"), fallback), item.text("uuid"))

    private fun platform(code: String?) = TvAppPlatform.entries.firstOrNull { it.code == code }

    private fun fixture(): JSONObject {
        val stream = javaClass.classLoader!!.getResourceAsStream("fixtures/tv-brand-repair.json")!!
        return JSONObject(stream.bufferedReader(Charsets.UTF_8).readText())
    }

    private fun strings(item: JSONObject, name: String) = item.getJSONArray(name).let { list -> (0 until list.length()).map { list.getString(it) } }

    @Test fun platformFromUserAgent() {
        val items = fixture().getJSONArray("platforms")
        assertTrue(items.length() > 4)
        for (i in 0 until items.length()) {
            val item = items.getJSONObject(i)
            assertEquals(item.getString("ua"), item.text("platform"), TvAppPlatform.of(item.getString("ua"))?.code)
        }
        assertNull(TvAppPlatform.of(null as String?))
    }

    @Test fun fixtureCases() {
        val cases = fixture().getJSONArray("cases")
        assertTrue(cases.length() > 8)
        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val name = item.getString("name")
            val saved = read(item.getJSONObject("saved"), TvBrand.ANDROID_TV)
            val identify = item.getJSONObject("identify")
            val known = identify.keys().asSequence().associateWith { read(identify.getJSONObject(it), TvBrand.SAMSUNG, it) }
            val open = strings(item, "adbOpen").toSet()
            val network = if (item.isNull("network")) null
                else item.getJSONArray("network").let { list -> (0 until list.length()).map { read(list.getJSONObject(it), TvBrand.SAMSUNG) } }
            val outcome = TvBrandRepair.examine(saved, item.getString("reporter"), platform(item.text("platform")), strings(item, "others").toSet(),
                { it in open }, { known[it] }) { network ?: run { fail("$name: ağ aranmamalıydı"); emptyList() } }
            if (item.isNull("expect")) {
                assertNull(name, outcome.repaired)
                assertEquals(name, item.text("reason"), outcome.refusal?.code)
                continue
            }
            val expect = item.getJSONObject("expect")
            assertEquals(name, FoundTv(expect.getString("name"), expect.getString("host"), TvBrand.SAMSUNG), outcome.repaired)
        }
    }

    @Test fun linesMatchTheSharedFixture() {
        val root = fixture()
        val repaired = root.getJSONObject("repaired")
        assertEquals(repaired.getString("line"), TvBrandRepair.repairedLine(repaired.getString("host")))
        val lines = root.getJSONArray("lines")
        assertEquals(6, lines.length())
        for (i in 0 until lines.length()) {
            val item = lines.getJSONObject(i)
            val refusal = when (item.getString("reason")) {
                "notTizen" -> TvBrandRepair.Refusal.NotTizen(platform(item.text("platform")))
                "otherAddresses" -> TvBrandRepair.Refusal.OtherAddresses(strings(item, "others"))
                "androidTVAtSaved" -> TvBrandRepair.Refusal.AndroidTvAtSaved
                "androidTVOnNetwork" -> TvBrandRepair.Refusal.AndroidTvOnNetwork(item.getString("other"))
                "reporterNotSamsung" -> TvBrandRepair.Refusal.ReporterNotSamsung
                else -> TvBrandRepair.Refusal.RecordChanged
            }
            assertEquals(item.getString("reason"), refusal.code)
            assertEquals(item.getString("line"), TvBrandRepair.refusedLine(refusal, item.getString("saved"), item.getString("reporter")))
        }
    }

    @Test fun worthCheckingOnlyForAnAndroidTvRecordAndAnotherAddress() {
        val saved = FoundTv("Android TV", "192.168.1.172", TvBrand.ANDROID_TV)
        assertTrue(TvBrandRepair.worthChecking(saved, "192.168.1.103"))
        assertFalse(TvBrandRepair.worthChecking(saved, "192.168.1.172"))
        assertFalse(TvBrandRepair.worthChecking(FoundTv("Samsung TV", "192.168.1.172", TvBrand.SAMSUNG), "192.168.1.103"))
        assertFalse(TvBrandRepair.worthChecking(null, "192.168.1.103"))
    }

    @Test fun serverRequestCarriesTheUserAgent() {
        val request = SubtitleAccess.parse("GET /events?v=0.9.144 HTTP/1.1\r\nHost: 192.168.1.157:8787\r\nUser-Agent: Mozilla/5.0 (SMART-TV; LINUX; Tizen 4.0) AppleWebKit/538.1\r\n\r\n")
        assertEquals(TvAppPlatform.TIZEN, TvAppPlatform.of(request?.userAgent))
        TvAppPlatform.record("192.168.250.103", request?.userAgent)
        assertEquals(TvAppPlatform.TIZEN, TvAppPlatform.platformOf("192.168.250.103"))
        TvAppPlatform.record("192.168.250.103", null)
        assertNull(TvAppPlatform.platformOf("192.168.250.103"))
    }

    @Test fun refusalLogWritesEachReasonOncePerAddress() {
        val log = TvBrandRepair.RefusalLog()
        assertTrue(log.shouldWrite("192.168.1.103", TvBrandRepair.Refusal.AndroidTvAtSaved))
        assertFalse(log.shouldWrite("192.168.1.103", TvBrandRepair.Refusal.AndroidTvAtSaved))
        assertTrue(log.shouldWrite("192.168.1.103", TvBrandRepair.Refusal.NotTizen(null)))
    }
}
