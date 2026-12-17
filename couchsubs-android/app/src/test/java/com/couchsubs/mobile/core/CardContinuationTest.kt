// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * İki altyazı kartına bölünen cümle birlikte çevrilir (GitHub #1735 g1126). Kurallar ortak deneme dosyasından
 * (fixtures/card-continuation.json, core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac CardContinuationTests.swift ve
 * Windows CardContinuationTests.cs aynı dosyayı okur).
 */
class CardContinuationTest {
    @Test
    fun leadIn() {
        val cases = JSONObject(Fixtures.text("card-continuation.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val vector = cases.getJSONObject(i)
            val source = vector.getString("source")
            val expected = if (vector.isNull("leadIn")) null else vector.getString("leadIn")
            assertEquals(source, expected, CardContinuation.leadIn(source, vector.getString("shown"),
                if (vector.has("shownLead")) vector.getString("shownLead") else null))
        }
    }

    private val direct = object : java.util.concurrent.AbstractExecutorService() {
        override fun execute(command: Runnable) = command.run()
        override fun shutdown() {}
        override fun shutdownNow() = mutableListOf<Runnable>()
        override fun isShutdown() = false
        override fun isTerminated() = false
        override fun awaitTermination(timeout: Long, unit: java.util.concurrent.TimeUnit) = true
    }

    private fun replay(cards: List<String>, gap: Long = 150): kotlin.Pair<List<String>, List<String>> {
        val asked = mutableListOf<String>()
        val sent = mutableListOf<String>()
        val sender = object : SubtitleSender {
            override fun sendSubtitle(text: String, durationMs: Int, box: TextBox?, replaces: Boolean) { sent.add(text) }
            override fun clear() {}
        }
        var now = 0L
        val pipeline = SubtitlePipeline(TextTranslator { asked.add(it); "Çeviri ${asked.size}." }, sender, { now }, direct).apply {
            packWait = 0; cleanWait = 0
        }
        val frames = cards.flatMap { listOf(it, it, it, "") }
        for ((index, frame) in frames.withIndex()) {
            val lines = if (frame.isEmpty()) emptyList() else listOf(TextLine(frame, TextBox(0.2, 0.8, 0.8, 0.9)))
            pipeline.process(Reading(lines), CropRegion().box, ByteArray(1) { (index % 7 * 36).toByte() })
            now += if (frame.isEmpty()) gap else 150
        }
        return kotlin.Pair(asked, sent)
    }

    /** Niko sahnesi (g1126): ikinci kart cümlenin tamamıyla çevrilir; başka konuşanın kartı ve geç gelen kart birleşmez. */
    @Test
    fun secondCardIsTranslatedWithTheFirst() {
        val (asked, sent) = replay(listOf("Niko: I haven't killed anybody", "Niko: since 2012."))
        assertEquals(listOf("I haven't killed anybody", "I haven't killed anybody since 2012."), asked)
        assertEquals(listOf("Niko: Çeviri 1.", "Niko: Çeviri 2."), sent)
        assertEquals(listOf("I haven't killed anybody", "since 2012."), replay(listOf("Niko: I haven't killed anybody", "Giorgio: since 2012.")).first)
        assertEquals(listOf("I haven't killed anybody", "since 2012."), replay(listOf("I haven't killed anybody", "since 2012."), gap = 5000).first)
    }

    /** Telefon görüşmesi (g1035-1217): tam cümle olan kartlar ayrı çevrilir, önceki kart yeniden gösterilmez; zincir büyümez. */
    @Test
    fun phoneCallCardsAreNotRepeated() {
        val cards = listOf("Hey, buddy, I was just thinking.", "You remember that time we went out to the Rusty", "and I met that bachelorette party", "and I got all kinds of fucked up and got a tattoo.")
        assertEquals(cards, replay(cards).first)
        assertEquals(listOf("He was a pathetic pussy", "He was a pathetic pussy without shitting his pants", "without shitting his pants since 2012."),
            replay(listOf("He was a pathetic pussy", "without shitting his pants", "since 2012.")).first)
    }
}
