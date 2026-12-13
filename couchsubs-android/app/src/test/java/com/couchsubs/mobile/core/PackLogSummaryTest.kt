// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Günlüğün paket özeti ve paketlerin kullanılmama nedeni (CS-23K2TN). Ortak deneme dosyası fixtures/pack-log-summary.json
 * (core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac/iPhone PackLogSummaryTests.swift ve Windows PackLogSummaryTests.cs
 * aynı dosyayı okur).
 */
class PackLogSummaryTest {
    private fun fixture(): JSONObject {
        val stream = javaClass.classLoader!!.getResourceAsStream("fixtures/pack-log-summary.json")!!
        return JSONObject(stream.bufferedReader(Charsets.UTF_8).readText())
    }

    private fun JSONObject.text(name: String): String? = if (isNull(name)) null else getString(name)

    @Test fun lines() {
        val cases = fixture().getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val source = item.getString("sourceLanguage")
            val enabled = item.getBoolean("packsEnabled")
            val installed = if (item.isNull("installed")) null else item.getInt("installed")
            val version = if (item.isNull("gta6Version")) null else item.getLong("gta6Version")
            assertEquals(item.toString(), item.text("line"),
                PackLogSummary.line(source, enabled, installed, version, item.text("game"), item.text("limit")))
            assertEquals(item.toString(), item.text("unused"), PackLogSummary.unusedReason(source, enabled, installed))
        }
    }

    /** Kaynak özeti paket 0 iken nedeni bir kez yazar. */
    @Test fun sourcesNoteReasonOnce() {
        val root = fixture().getJSONObject("sources")
        val sources = TranslationSources(root.getLong("windowMs"))
        sources.packsUnused = root.text("reason")
        val records = root.getJSONArray("records")
        for (i in 0 until records.length()) {
            val item = records.getJSONObject(i)
            assertEquals(item.toString(), item.text("line"),
                sources.record(item.getString("origin"), item.text("engine"), item.getString("source"), item.getLong("at")))
        }
    }

    /** Oyun dili değişince günlüğe satır gider (Mac/iPhone ve Windows ile aynı metin). */
    @Test fun languageChange() {
        assertEquals("ayar: oyun dili İngilizce (en) → Japonca (ja)", PackLogSummary.languageChange("en", "ja"))
        assertEquals("ayar: oyun dili Japonca (ja) → xx", PackLogSummary.languageChange("ja", "xx"))
        assertEquals(null, PackLogSummary.languageChange("en", "en"))
    }
}
