// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Ekrandaki altyazının altına sonradan gelen başka konuşanın satırı üstteki cümleye eklenmez (GitHub #1735 g1250/g1317).
 * Kurallar ortak deneme dosyasından (fixtures/late-reply.json, core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac
 * LateReplyTests.swift ve Windows LateReplyTests.cs aynı dosyayı okur).
 */
class LateReplyTest {
    private val root = JSONObject(Fixtures.text("late-reply.json"))

    @Test
    fun headLines() {
        val cases = root.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val vector = cases.getJSONObject(i)
            val expected = if (vector.isNull("head")) null else vector.getInt("head")
            val source = vector.getString("source")
            assertEquals(source, expected, LateReply.headLines(source, vector.getString("shown")))
        }
    }

    @Test
    fun parts() {
        val parts = root.getJSONArray("parts")
        for (i in 0 until parts.length()) {
            val vector = parts.getJSONObject(i)
            val input = vector.getString("input")
            val result = LateReply.parts(input, vector.getInt("head"))
            assertEquals(input, if (vector.isNull("upper")) null else vector.getString("upper"), result?.first)
            assertEquals(input, if (vector.isNull("lower")) null else vector.getString("lower"), result?.second)
        }
    }

    @Test
    fun translatesTheTwoSpeakersApart() {
        val asked = mutableListOf<String>()
        val text = "Possible suspects spotted leaving Peacock Bay,\nNo. But it's not like she has a lot of options."
        val result = LateReply.translate(text, 1) { asked.add(it); "<$it>" }
        assertEquals(listOf("Possible suspects spotted leaving Peacock Bay,", "No. But it's not like she has a lot of options."), asked)
        assertEquals("<Possible suspects spotted leaving Peacock Bay,>\n<No. But it's not like she has a lot of options.>", result)
        assertEquals("<$text>", LateReply.translate(text, null) { "<$it>" })
    }
}
