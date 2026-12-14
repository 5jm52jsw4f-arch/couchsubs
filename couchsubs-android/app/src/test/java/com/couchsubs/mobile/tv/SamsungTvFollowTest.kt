// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Samsung TV'nin yeni adresini bağlanan TV uygulamasından öğrenme (#1862, CS-KR3ECF). Ortak deneme dosyası
 * fixtures/samsung-follow.json (core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac/iPhone `SamsungTVFollowTests`, Windows
 * `SamsungTvFollowTests` aynı dosyayı okur).
 */
class SamsungTvFollowTest {
    private val saved = FoundTv("Salon TV", "192.168.1.182", TvBrand.SAMSUNG)

    private fun JSONObject.text(name: String): String? = if (has(name) && !isNull(name)) getString(name) else null

    private fun read(item: JSONObject, host: String? = null) = FoundTv(item.text("name") ?: "Salon TV", host ?: item.text("host") ?: "",
        when (item.text("brand")) { "lg" -> TvBrand.LG; "androidTV" -> TvBrand.ANDROID_TV; else -> TvBrand.SAMSUNG },
        item.text("uuid"), item.text("mac"))

    @Test fun fixtureCases() {
        val stream = javaClass.classLoader!!.getResourceAsStream("fixtures/samsung-follow.json")!!
        val cases = JSONObject(stream.bufferedReader(Charsets.UTF_8).readText()).getJSONArray("cases")
        assertTrue(cases.length() > 5)
        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val name = item.getString("name")
            val identify = item.getJSONObject("identify")
            val known = identify.keys().asSequence().associateWith { read(identify.getJSONObject(it), it) }
            val network = if (item.isNull("network")) null
                else item.getJSONArray("network").let { list -> (0 until list.length()).map { read(list.getJSONObject(it)) } }
            val result = SamsungTvFollow.find(read(item.getJSONObject("saved")), item.getString("reporter"), { known[it] }) {
                network ?: run { fail("$name: ağ aranmamalıydı"); emptyList() }
            }
            if (item.isNull("expect")) {
                assertNull(name, result)
                continue
            }
            val expect = item.getJSONObject("expect")
            assertEquals(name, expect.getString("host"), result?.first?.host)
            assertEquals(name, "Salon TV", result?.first?.name)
            assertEquals(name, TvBrand.SAMSUNG, result?.first?.brand)
            val match = when (expect.getString("match")) {
                "uuid" -> TvIdentity.Match.UUID
                "mac" -> TvIdentity.Match.MAC
                else -> TvIdentity.Match.ONLY_ONE
            }
            assertEquals(name, match, result?.second)
        }
    }

    /** Taşınan kayıt bağlanan TV'nin kimliğini öğrenir. */
    @Test fun movedRecordLearnsIdentity() {
        val reporter = FoundTv("Samsung", "192.168.1.172", TvBrand.SAMSUNG, "abc-1")
        val result = SamsungTvFollow.find(saved, "192.168.1.172", { if (it == reporter.host) reporter else null }) { listOf(reporter) }
        assertEquals(FoundTv("Salon TV", "192.168.1.172", TvBrand.SAMSUNG, "abc-1"), result?.first)
    }

    @Test fun worthCheckingOnlyForAnotherAddressOfASavedSamsung() {
        assertTrue(SamsungTvFollow.worthChecking(saved, "192.168.1.172", setOf("192.168.1.172")))
        assertFalse(SamsungTvFollow.worthChecking(saved, "192.168.1.182", emptySet()))
        assertFalse(SamsungTvFollow.worthChecking(saved, "", emptySet()))
        assertFalse(SamsungTvFollow.worthChecking(FoundTv("Android TV", "192.168.1.182", TvBrand.ANDROID_TV), "192.168.1.172", emptySet()))
        assertFalse(SamsungTvFollow.worthChecking(FoundTv("LG", "192.168.1.182", TvBrand.LG), "192.168.1.172", emptySet()))
        assertFalse(SamsungTvFollow.worthChecking(null, "192.168.1.172", emptySet()))
        // İki kayıtsız adresten TV uygulaması bağlandı: hangisi olduğu bilinemez.
        assertFalse(SamsungTvFollow.worthChecking(saved, "192.168.1.172", setOf("192.168.1.172", "192.168.1.150")))
        // Android TV kuralı Samsung kaydında çalışmaz.
        assertFalse(AndroidTvFollow.worthChecking(saved, "192.168.1.172", emptySet()))
    }

    @Test fun movedLine() {
        assertEquals("Samsung TV yeni adreste: 192.168.1.182 → 192.168.1.172 (ağdaki tek TV)",
            SamsungTvFollow.movedLine("192.168.1.182", "192.168.1.172", TvIdentity.Match.ONLY_ONE))
    }
}
