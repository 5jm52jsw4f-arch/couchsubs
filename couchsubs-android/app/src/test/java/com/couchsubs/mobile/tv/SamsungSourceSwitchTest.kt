// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Samsung TV kendi konsol girişine geçip CouchSubs TV uygulamasını arka plana atıyor (Anynet+, CS-NP2RR2). Ortak deneme
 * dosyası fixtures/source-switch-loop.json (core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac/iPhone ve Windows
 * `SamsungSourceSwitchTests` aynı dosyayı okur).
 */
class SamsungSourceSwitchTest {
    private fun fixture(): JSONObject {
        val stream = javaClass.classLoader!!.getResourceAsStream("fixtures/source-switch-loop.json")!!
        return JSONObject(stream.bufferedReader(Charsets.UTF_8).readText())
    }

    private fun JSONObject.text(name: String): String? = if (has(name) && !isNull(name)) getString(name) else null

    @Test fun parse() {
        val parse = fixture().getJSONArray("parse")
        assertTrue(parse.length() > 5)
        for (i in 0 until parse.length()) {
            val item = parse.getJSONObject(i)
            val expected = if (item.isNull("open")) null else item.getInt("open")
            assertEquals(item.getString("event"), expected, SamsungSourceSwitch.hiddenAfter(item.getString("event")))
        }
    }

    @Test fun fixtureCases() {
        val cases = fixture().getJSONArray("cases")
        assertTrue(cases.length() > 5)
        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val loop = SamsungSourceSwitch()
            val steps = item.getJSONArray("steps")
            for (j in 0 until steps.length()) {
                val step = steps.getJSONObject(j)
                val label = "${item.getString("name")} #$j"
                val now = 1_800_000_000.0 + step.getDouble("at")
                if (step.optBoolean("reset", false)) loop.reset()
                step.text("event")?.let { assertEquals(label, step.optBoolean("detects", false), loop.note(it, step.text("age"), now)) }
                if (step.has("holds")) assertEquals(label, step.getBoolean("holds"), loop.holdsOpen(now))
                if (step.has("looping")) assertEquals(label, step.getBoolean("looping"), loop.isLooping)
            }
        }
    }

    @Test fun logLine() {
        val line = SamsungSourceSwitch.logLine(2)
        assertTrue(line, line.startsWith("Samsung: TV uygulaması açıldıktan en çok 3 sn sonra arka plana düştü (2 dk'da 2 kez)"))
        assertTrue(line.contains("Anynet+"))
    }
}
