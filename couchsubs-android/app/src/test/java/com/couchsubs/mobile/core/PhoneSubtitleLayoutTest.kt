// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.junit.Assert.assertEquals
import org.junit.Test

/** "Bu telefonda" ekranında parmakla yer ve yazı boyu: iPhone'daki SubtitlePositionTests ile aynı durumlar. */
class PhoneSubtitleLayoutTest {
    @Test fun dragAndPinchStayInBounds() {
        assertEquals(-0.2f, PhoneSubtitleLayout.offset(0f, -200f, 1000f), 1e-6f)
        assertEquals(-PhoneSubtitleLayout.LARGEST_OFFSET, PhoneSubtitleLayout.offset(-0.3f, -500f, 1000f))
        assertEquals(0.1f, PhoneSubtitleLayout.offset(0.1f, 50f, 0f))
        assertEquals(0f, PhoneSubtitleLayout.clampOffset(Float.NaN))
        assertEquals(1.5f, PhoneSubtitleLayout.scale(1f, 1.5f))
        assertEquals(PhoneSubtitleLayout.LARGEST_SCALE, PhoneSubtitleLayout.scale(1.5f, 4f))
        assertEquals(PhoneSubtitleLayout.SMALLEST_SCALE, PhoneSubtitleLayout.scale(1f, 0.1f))
        assertEquals(1.2f, PhoneSubtitleLayout.scale(1.2f, Float.NaN))
        assertEquals(1f, PhoneSubtitleLayout.clampScale(-1f))
    }

    /** #1903: büyük yazıda uzun çeviri ekrana sığana dek küçülür; sığan yazı küçülmez. iPhone: testPhoneSubtitleFits. */
    @Test fun longSubtitleShrinksToFitTheScreen() {
        assertEquals(1f, PhoneSubtitleLayout.fitScale(800f) { 600f * it })
        // Satırlar küçüldükçe yeniden bölünür: yükseklik çarpandan hızlı düşer.
        val fit = PhoneSubtitleLayout.fitScale(800f) { f -> 1400f * f * f }
        assert(fit < 1f && 1400f * fit * fit <= 800f) { "fit $fit" }
        assertEquals(PhoneSubtitleLayout.SMALLEST_FIT, PhoneSubtitleLayout.fitScale(800f) { 1e9f })
        assertEquals(1f, PhoneSubtitleLayout.fitScale(0f) { 5000f })
    }

    /** #1903: yukarı taşınan altyazı ekrandan çıkmaz, altı ekranın içinde kesilmez. */
    @Test fun movedSubtitleStaysOnScreen() {
        // 1000 px ekranda 300 px yazı ortada (350-650): 200 px yukarı serbest, 500 px istenirse üst kenara oturur.
        assertEquals(-200f, PhoneSubtitleLayout.shift(-200f, 350f, 650f, 1000f), 1e-3f)
        assertEquals(-350f, PhoneSubtitleLayout.shift(-500f, 350f, 650f, 1000f), 1e-3f)
        assertEquals(350f, PhoneSubtitleLayout.shift(400f, 350f, 650f, 1000f), 1e-3f)
        // Ekran boyu yazı taşınmaz, ekranın tamamını kullanır.
        assertEquals(0f, PhoneSubtitleLayout.shift(-150f, 0f, 1000f, 1000f), 1e-3f)
        assertEquals(30f, PhoneSubtitleLayout.shift(Float.NaN, -30f, 1030f, 1000f), 1e-3f)
    }
}
