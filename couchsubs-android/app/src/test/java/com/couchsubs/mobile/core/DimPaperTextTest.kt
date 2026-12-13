// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * #1774 (Lies of P, Windows beta.126): siyah düz panelde soluk gri ince serif yazı (silah özellikleri, eşya açıklaması, tuş
 * çubuğu) ve kâğıt zeminli eğitim kartı otomatik ekran yazısında hiç alan olmuyordu. Gerçek kareler ve beklenenler
 * testdata/frames/ocr/dim-paper-text.json; Mac/iPhone (DimPaperTextTests.swift) ve Windows (DimPaperTextTests.cs) aynı
 * dosyayı okur. Kareler Android'in Y düzlemi gibi sınırlı aralıkta (16–235) okunur.
 */
class DimPaperTextTest {
    private val directory: File = generateSequence(File(System.getProperty("user.dir")!!).absoluteFile) { it.parentFile }
        .map { File(it, "testdata/frames") }
        .first { File(it, "frames.json").isFile }

    private class Luma(val values: IntArray, val width: Int, val height: Int)

    private fun load(file: File): Luma {
        val buffered = Class.forName("javax.imageio.ImageIO").getMethod("read", File::class.java).invoke(null, file)
        val type = buffered.javaClass
        val width = type.getMethod("getWidth").invoke(buffered) as Int
        val height = type.getMethod("getHeight").invoke(buffered) as Int
        val rgb = type.getMethod("getRGB", Int::class.java, Int::class.java, Int::class.java, Int::class.java, IntArray::class.java,
            Int::class.java, Int::class.java).invoke(buffered, 0, 0, width, height, null, 0, width) as IntArray
        return Luma(IntArray(rgb.size) { i ->
            val c = rgb[i]
            16 + (299 * ((c shr 16) and 0xff) + 587 * ((c shr 8) and 0xff) + 114 * (c and 0xff)) / 1000 * 219 / 255
        }, width, height)
    }

    private val fixture by lazy { JSONObject(File(directory, "ocr/dim-paper-text.json").readText()) }

    private fun values(array: JSONArray) = DoubleArray(array.length()) { array.getDouble(it) }

    private fun detect(file: String, samples: Int = 12): Pair<ScreenTextDetector, List<ExtraArea>> {
        val luma = load(File(directory, file))
        val s = values(fixture.getJSONArray("subtitle"))
        val subtitle = CropRegion(s[1], s[3], s[0], s[2])
        val detector = ScreenTextDetector { 0L }
        var areas = emptyList<ExtraArea>()
        for (step in 0 until samples) {
            areas = detector.update(detector.sample(luma.width, luma.height) { x, y -> luma.values[y * luma.width + x] },
                emptyList(), 1_000L + step * ScreenTextDetector.SAMPLE_GAP_MS, subtitle)
        }
        return detector to areas
    }

    @Test
    fun dimAndPaperTextGetAreas() {
        val failures = mutableListOf<String>()
        val covered = fixture.getJSONArray("covered")
        for (i in 0 until covered.length()) {
            val frame = covered.getJSONObject(i)
            val file = frame.getString("file")
            val (detector, areas) = detect(file)
            if (frame.has("menu") && frame.getBoolean("menu") != detector.menu) failures.add("$file: menü ${detector.menu}")
            if (frame.optBoolean("card") && !detector.paperCardSeen) failures.add("$file: kâğıt kartı yok")
            val boxes = frame.getJSONObject("boxes")
            for (text in boxes.keys()) {
                val b = values(boxes.getJSONArray(text))
                val inside = areas.any { a ->
                    a.region.left <= b[0] + 0.005 && a.region.top <= b[1] + 0.005 &&
                        a.region.right >= b[2] - 0.005 && a.region.bottom >= b[3] - 0.005
                }
                if (!inside) failures.add("$file: \"$text\" hiçbir alanda değil: " +
                    areas.joinToString(" ") { "[%.3f %.3f %.3f %.3f]".format(it.region.left, it.region.top, it.region.right, it.region.bottom) })
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    /**
     * #1774 g1035 (beta.127): kart okunurken hiçbir şey değişmiyor; menü MENU_LIFE_MS sonunda bitip kartın yazısı alandan
     * çıkıyordu. Kart göründükçe menü ve kartın alanları sürer.
     */
    @Test
    fun paperCardKeepsMenuWhileShown() {
        val heldMs = fixture.getInt("heldMs")
        assertTrue(heldMs > ScreenTextDetector.MENU_LIFE_MS)
        val covered = fixture.getJSONArray("covered")
        val held = fixture.getJSONArray("held")
        val failures = mutableListOf<String>()
        for (h in 0 until held.length()) {
            val file = held.getString(h)
            val frame = (0 until covered.length()).map { covered.getJSONObject(it) }.single { it.getString("file") == file }
            val (detector, areas) = detect(file, (heldMs / ScreenTextDetector.SAMPLE_GAP_MS).toInt())
            if (!detector.menu) failures.add("$file: menü sürmeli")
            val boxes = frame.getJSONObject("boxes")
            for (text in boxes.keys()) {
                val b = values(boxes.getJSONArray(text))
                if (areas.none { a ->
                        a.region.left <= b[0] + 0.005 && a.region.top <= b[1] + 0.005 &&
                            a.region.right >= b[2] - 0.005 && a.region.bottom >= b[3] - 0.005
                    }) failures.add("$file: \"$text\" $heldMs ms sonra hiçbir alanda değil")
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun worldPaperAndDarkScenesAreNoPaperCard() {
        val files = fixture.getJSONArray("noCard")
        for (i in 0 until files.length()) assertFalse(files.getString(i), detect(files.getString(i)).first.paperCardSeen)
    }

    /** Kurallar: siyah panelde soluk yazı karosu; kâğıt zeminde koyu yazı karosu; dokulu zemin değil. */
    @Test
    fun tileRules() {
        assertTrue(ScreenTextDetector.dimText(12, 560, 560L * 22))
        assertFalse(ScreenTextDetector.dimText(12, 560, 560L * 60))
        assertFalse(ScreenTextDetector.dimText(5, 560, 560L * 22))
        assertTrue(ScreenTextDetector.paperText(520, 5f, 40))
        assertFalse(ScreenTextDetector.paperText(520, 20f, 40))
        assertEquals(ScreenTextDetector.PAPER_LOW, 100)
    }
}
