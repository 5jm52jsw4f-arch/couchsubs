// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.translation

import com.couchsubs.mobile.core.Fixtures
import com.couchsubs.mobile.core.SubtitleSegmenter
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Dil notu ("In Italian:") konuşan adı değildir, cümleyle çevrilir ve ad olarak korunmaz (#1735). Ortak deneme dosyası
 * fixtures/language-note.json (core/Tests/CouchSubsCoreTests/Fixtures kopyası); Mac/iPhone LanguageNoteTests.swift,
 * Windows LanguageNoteTests.cs aynı.
 */
class LanguageNoteTest {
    @Test
    fun languageNoteIsNotASpeakerLabel() {
        val fixture = JSONObject(Fixtures.text("language-note.json"))
        val split = fixture.getJSONArray("split")
        for (i in 0 until split.length()) {
            val item = split.getJSONObject(i)
            val line = item.getString("line")
            val rendered = SubtitleSegmenter.split(line).joinToString("") { if (it.translate) "[${it.text}]" else it.text }
            assertEquals(line, item.getString("out"), rendered)
        }
        val protectable = fixture.getJSONArray("protectable")
        for (i in 0 until protectable.length()) {
            val item = protectable.getJSONObject(i)
            val words = item.getJSONArray("words").let { array -> (0 until array.length()).map { array.getString(it) } }
            assertEquals(item.getString("name"), words, SpeakerNameGuard.protectable(item.getString("name")))
        }
    }
}
