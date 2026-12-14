// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.translation

import com.couchsubs.mobile.core.Fixtures
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * GitHub #1735 g1605: DeepL çok kısa satırda ("Giorgio!") bağlamdaki öteki konuşmayı çevirip döndürüyordu; yanıt
 * önbellekte kalıp "Lucia: Giorgio!" ekranda başka bir konuşma olarak görünüyordu. Kurallar ortak deneme dosyasından
 * (fixtures/context-echo.json, core/Tests/CouchSubsCoreTests/Fixtures kopyası; Mac ContextEchoTests.swift ve Windows
 * ContextEchoTests.cs aynı dosyayı okur).
 */
class ContextEchoTest {
    /** Bağlam varken "Giorgio!" için bağlamdaki konuşmayı döndürür, yoksa "[tr] cümle". */
    private class EchoingDeepL : Http {
        val bodies = mutableListOf<JSONObject>()
        override fun send(method: String, url: String, headers: Map<String, String>, body: String?, timeoutMs: Int): Pair<Int, String> {
            val json = JSONObject(body.orEmpty())
            bodies += json
            val texts = json.getJSONArray("text")
            val context = json.has("context")
            val list = (0 until texts.length()).joinToString(",") {
                val text = texts.getString(it)
                val reply = if (context && text == "Giorgio!") "Binanın diğer tarafında olduğunu söyledi." else "[tr] $text"
                JSONObject().put("text", reply).toString()
            }
            return 200 to "{\"translations\":[$list]}"
        }
    }

    @Test fun fixture() {
        val cases = JSONObject(Fixtures.text("context-echo.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val vector = cases.getJSONObject(i)
            val source = vector.getString("source")
            val translation = vector.getString("translation")
            assertEquals("$source → $translation", vector.getBoolean("suspect"), ContextEcho.isSuspect(source, translation))
        }
    }

    @Test fun shortLineIsAskedAgainWithoutContext() {
        val http = EchoingDeepL()
        val cache = TranslationCache()
        val translator = DeepLTranslator("abc:fx", { "yerel: $it" }, http, cache)
        translator.translate("He said it was on the other side of the building.")
        assertEquals("[tr] Giorgio!", translator.translate("Giorgio!"))
        assertEquals(3, http.bodies.size)
        assertTrue(http.bodies[1].has("context"))
        assertFalse(http.bodies[2].has("context"))
        assertEquals("Giorgio!", http.bodies[2].getJSONArray("text").getString(0))
        assertEquals("[tr] Giorgio!", cache.get("Giorgio!"))
    }

    @Test fun staleEchoInTheCacheIsTranslatedAgain() {
        val http = EchoingDeepL()
        val cache = TranslationCache()
        cache.store("Giorgio!", "Binanın diğer tarafında olduğunu söyledi.")
        val translator = DeepLTranslator("abc:fx", { "yerel: $it" }, http, cache)
        assertEquals("Lucia: [tr] Giorgio!", translator.translate("Lucia: Giorgio!"))
        assertEquals(1, http.bodies.size)
        assertEquals("Lucia: [tr] Giorgio!", translator.translate("Lucia: Giorgio!"))
        assertEquals(1, http.bodies.size)
    }
}
