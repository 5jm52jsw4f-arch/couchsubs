// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import java.util.Collections
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Az önce gösterilen satırın cümle sınırından kesilmiş önü ya da sonu yeni satır sayılmaz (GitHub #1735 g1406-1217).
 * Kurallar ortak deneme dosyasından (fixtures/sentence-part.json, core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac
 * SentencePartTests.swift ve Windows SentencePartTests.cs aynı dosyayı okur).
 */
class SentencePartTest {
    private fun box(root: JSONObject, key: String): TextBox? {
        if (root.isNull(key)) return null
        val a: JSONArray = root.getJSONArray(key)
        return TextBox(a.getDouble(0), a.getDouble(1), a.getDouble(2), a.getDouble(3))
    }

    @Test
    fun sharedVectors() {
        val cases = JSONObject(Fixtures.text("sentence-part.json")).getJSONArray("cases")
        assertTrue(cases.length() > 0)
        for (i in 0 until cases.length()) {
            val vector = cases.getJSONObject(i)
            val actual = SentencePart.isPartReread(vector.getString("source"), box(vector, "box"),
                vector.getString("previous"), box(vector, "previousBox"))
            assertEquals(vector.getString("name"), vector.getBoolean("reread"), actual)
        }
    }

    /** Günlükteki sıra hatta: tam satır, sonu, tam satır, önü → yalnız tam satır çevrilir; ortalanmış ayrı "Really?" çevrilir. */
    @Test
    fun pipelineDoesNotRetranslateHalfReads() {
        val full = "Really? We gotta go!" to TextBox(0.35, 0.85, 0.65, 0.90)
        val tail = "We gotta go!" to TextBox(0.465, 0.85, 0.65, 0.90)
        val head = "Really?" to TextBox(0.35, 0.85, 0.46, 0.90)
        val centered = "Really?" to TextBox(0.445, 0.85, 0.555, 0.90)
        for (hold in listOf(false, true)) {
            assertEquals("$hold", listOf("Really? We gotta go!"), requested(listOf(full, tail, full, head), hold))
            assertEquals("$hold", listOf("Really? We gotta go!", "Really?"), requested(listOf(full, centered), hold))
        }
    }

    private fun requested(reads: List<Pair<String, TextBox>>, hold: Boolean): List<String> {
        val executor = Executors.newSingleThreadExecutor()
        val requested = Collections.synchronizedList(mutableListOf<String>())
        val translator = object : TextTranslator {
            override fun translate(text: String): String {
                requested.add(text)
                return "TR: $text"
            }
        }
        val sender = object : SubtitleSender {
            override fun sendSubtitle(text: String, durationMs: Int, box: TextBox?, replaces: Boolean) {}
            override fun clear() {}
        }
        var time = 0L
        val pipeline = SubtitlePipeline(translator, sender, { time }, executor).also { it.holdReadings = hold }
        try {
            for ((text, place) in reads.flatMap { read -> List(4) { read } }) {
                pipeline.process(Reading(listOf(TextLine(text, place))), TextBox(0.0, 0.0, 1.0, 1.0))
                executor.submit {}.get(5, TimeUnit.SECONDS)
                time += 150
            }
            return requested.toList()
        } finally {
            executor.shutdownNow()
        }
    }
}
