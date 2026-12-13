// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Çeviri sürerken telefon ısınıyordu (X): okuma saniyede en çok 5, ısı yüksekken 2, kritikken 1 (iPhone ReadPaceTests ile aynı).
 */
class ReadPaceTest {
    @Test
    fun intervalSlowsDownWithHeat() {
        assertEquals(200L, ReadPace.intervalMs(0))
        assertEquals(200L, ReadPace.intervalMs(1))
        assertEquals(500L, ReadPace.intervalMs(2))
        assertEquals(1000L, ReadPace.intervalMs(3))
        assertEquals(1000L, ReadPace.intervalMs(6))
    }

    @Test
    fun waitIsRemainderOfIntervalAndNeverNegative() {
        assertEquals(0L, ReadPace.waitMs(1000, null, 0))
        assertEquals(150L, ReadPace.waitMs(1050, 1000, 0))
        assertEquals(0L, ReadPace.waitMs(1300, 1000, 0))
        assertEquals(200L, ReadPace.waitMs(1300, 1000, 2))
        assertEquals(700L, ReadPace.waitMs(1300, 1000, 3))
        // Saat geri gitti: beklenmez.
        assertEquals(0L, ReadPace.waitMs(900, 1000, 3))
    }

    @Test
    fun thermalLineNamesHeatPaceBackgroundAndSession() {
        assertEquals("ısı yüksek; okuma saniyede en çok 2; arka planda 12 dk 5 sn; oturum 40 dk",
            ReadPace.thermalLine(2, 725, 40))
        assertEquals("ısı kritik; okuma saniyede en çok 1; arka planda 42 sn; oturum 3 dk",
            ReadPace.thermalLine(3, 42, 3))
        assertEquals("ısı normal; okuma saniyede en çok 5; uygulama önde; oturum 0 dk",
            ReadPace.thermalLine(0, null, -1))
    }

    /**
     * CS-3KAQR6 (beta.126, realme RMX3630): ısı sürekli yüksekken telefon kapalıyken saniyede ~3 GTA 6 telefon araması
     * yapılıyor, hepsi ıskalıyordu. Isı yüksek/kritikken ve telefon kapalıyken katsayı 3 (330 ms × 3 ≈ 1 sn); telefon açıkken
     * ya da ısı normal/ortayken 1 (iPhone ReadPaceTests ile aynı).
     */
    @Test
    fun phoneSearchFactorOnlyWhenHotAndClosed() {
        assertEquals(1, ReadPace.phoneSearchFactor(0, false))
        assertEquals(1, ReadPace.phoneSearchFactor(1, false))
        assertEquals(3, ReadPace.phoneSearchFactor(2, false))
        assertEquals(3, ReadPace.phoneSearchFactor(3, false))
        assertEquals(1, ReadPace.phoneSearchFactor(2, true))
        assertEquals(1, ReadPace.phoneSearchFactor(3, true))
        assertTrue(GamePhoneTracker.INTERVAL_MS * ReadPace.HOT_PHONE_SEARCH_FACTOR <= 1000)
        assertEquals("telefon araması seyrek (ısı yüksek): telefon kapalıyken 990 ms arayla",
            ReadPace.phoneSearchLine(2, GamePhoneTracker.INTERVAL_MS))
        assertEquals("telefon araması seyrek (ısı kritik): telefon kapalıyken 990 ms arayla",
            ReadPace.phoneSearchLine(3, GamePhoneTracker.INTERVAL_MS))
    }

    /**
     * Normal ısıda arama sayısı değişmez; ısı yüksekken telefon kapalıyken seyrekleşir (~1 sn) ve günlüğe bir kez yazılır;
     * telefon görülünce hemen her zamanki aralığa (330 ms) döner, açık telefon her zamanki gibi izlenir.
     */
    @Test
    fun trackerSearchesSparselyWhenHotOnlyWhilePhoneIsClosed() {
        val image = TestPhoneImage.phone()
        val pose = GamePhoneGeometry.Pose(0.45, 0.15, 0.45, 0.83)
        var found = false
        var looks = 0
        val tracker = GamePhoneTracker { _: PhoneImage -> looks++; if (found) pose else null }
        val lines = mutableListOf<String>()
        tracker.onLog = { lines.add(it) }
        fun sampled(from: Long, to: Long): List<Long> = (from until to step 110L).filter { tracker.sample(image, it).sampled }
        fun hotLines() = lines.filter { it.startsWith("telefon araması seyrek") }

        // Normal ve orta ısı: 3,3 sn'de 10 arama (330 ms arayla), önceki gibi.
        assertEquals(10, sampled(0, 3300).size)
        tracker.thermal = 1
        assertEquals(10, sampled(3300, 6600).size)
        assertTrue(hotLines().isEmpty())

        // Isı yüksek, telefon kapalı: 990 ms arayla (3,3 sn'de 3), satır bir kez.
        tracker.thermal = 2
        val hot = sampled(6600, 9900)
        assertEquals(3, hot.size)
        assertTrue(hot.zipWithNext().all { (a, b) -> b - a == 990L })
        assertEquals(listOf("telefon araması seyrek (ısı yüksek): telefon kapalıyken 990 ms arayla"), hotLines())

        // Telefon belirdi: en çok ~1 sn içinde görülür, ardından 330 ms arayla doğrulanıp açılır ve öyle izlenir.
        found = true
        looks = 0
        val open = sampled(9900, 13_200)
        assertTrue(open[0] - 9900 <= 1000)
        assertTrue(open.zipWithNext().all { (a, b) -> b - a == 330L })
        assertNotNull(tracker.sample(image, open.last() + 330).pose)
        assertEquals(open.size + 1, looks)

        // Telefon indirildi, ısı hâlâ yüksek: kapanınca yeniden seyrek; satır yeniden yazılmaz.
        found = false
        val closed = sampled(13_300, 20_000)
        assertNull(tracker.sample(image, 20_000).pose)
        assertTrue(closed.zipWithNext().takeLast(3).all { (a, b) -> b - a == 990L })
        assertEquals(1, hotLines().size)

        // Isı düştü: aralık yine 330 ms; yeniden yükselince satır bir kez daha yazılır.
        tracker.thermal = 0
        assertEquals(10, sampled(21_000, 24_300).size)
        tracker.thermal = 3
        sampled(24_300, 27_600)
        assertEquals(2, hotLines().size)
        assertEquals("telefon araması seyrek (ısı kritik): telefon kapalıyken 990 ms arayla", hotLines().last())
        assertFalse(lines.isEmpty())
    }
}
