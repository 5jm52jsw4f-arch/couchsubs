// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import java.util.Collections
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Yazı tanımanın altyazıda yaptığı iki okuma hatası (GTA 6): Latin satırda tek tük Kiril/Yunan harf ve iki kez okunan
 * konuşan adı. Kurallar ortak deneme dosyasından (fixtures/ocr-misreads.json, core/Tests/CouchSubsCoreTests/Fixtures
 * kopyası; Mac OcrMisreadTests.swift ve Windows OcrMisreadTests.cs aynı dosyayı okur).
 */
class OcrMisreadTest {
    private val root = JSONObject(Fixtures.text("ocr-misreads.json"))

    private fun objects(name: String) = root.getJSONArray(name).let { array -> (0 until array.length()).map { array.getJSONObject(it) } }

    /**
     * Küçük harfli İspanyolca sözcükteki aksan ("espérate") OCR izi değil; okunur İspanyolca karışık ya da kısa ünlemli
     * replik ("Cabrön! What's your deal?", "Furrité!") bekletilse de atılmaz; çöp atılır (#1735 g1118).
     */
    @Test fun foreignAndExclaimedRepliesAreKept() {
        val foreign = root.getJSONObject("foreign")
        fun lines(name: String) = foreign.getJSONArray(name).let { array -> (0 until array.length()).map { array.getString(it) } }
        for (line in lines("clean")) org.junit.Assert.assertFalse(line, Rereads.looksMisread(line))
        org.junit.Assert.assertTrue(Rereads.looksMisread("Cabrön! What's your deal?"))
        for (line in lines("kept")) org.junit.Assert.assertFalse(line, Rereads.discards(line))
        for (line in lines("dropped")) org.junit.Assert.assertTrue(line, Rereads.discards(line))
        org.junit.Assert.assertTrue(Rereads.exclaimed("Gimme a boop!"))
        org.junit.Assert.assertTrue(Rereads.exclaimed("Furrité!"))
        org.junit.Assert.assertFalse(Rereads.exclaimed("fir nivi"))
        org.junit.Assert.assertFalse(Rereads.exclaimed("Defend inve ears!"))
    }

    /** Adlardaki aksan ("César:", "But César, like…") bozuk okuma sayılmaz; gerçek çöp ("Yasmåfii?") bozuk (#1735 g1033). */
    @Test fun accentedNamesAreNotMisreads() {
        val accents = root.getJSONObject("accents")
        val clean = accents.getJSONArray("clean")
        for (i in 0 until clean.length()) {
            val line = clean.getString(i)
            org.junit.Assert.assertFalse(line, Rereads.looksMisread(line))
            org.junit.Assert.assertFalse(line, Rereads.discards(line))
        }
        val damaged = accents.getJSONArray("damaged")
        for (i in 0 until damaged.length()) org.junit.Assert.assertTrue(damaged.getString(i), Rereads.looksMisread(damaged.getString(i)))
    }

    /**
     * Küçük harfli sözcükteki aksan okunurlukta iz değil (#1816) ama bulanık paket aramasında izdir: OCR'ın aksanlı okuduğu
     * İngilizce satır ("issüés") beta.126'daki gibi gevşek eşikle pakette bulunur (beta.127 gerilemesi).
     */
    @Test fun accentedMisreadsStayDamagedForPackSearch() {
        fun lines(section: String, name: String) =
            root.getJSONObject(section).getJSONArray(name).let { array -> (0 until array.length()).map { array.getString(it) } }
        for (line in lines("fuzzySearch", "lines")) {
            org.junit.Assert.assertFalse(line, PackFuzzy.damaged(line))
            org.junit.Assert.assertTrue(line, PackFuzzy.searchDamaged(line))
        }
        for (line in lines("foreign", "clean")) org.junit.Assert.assertTrue(line, PackFuzzy.searchDamaged(line))
        for (line in lines("accents", "clean")) org.junit.Assert.assertFalse(line, PackFuzzy.searchDamaged(line))
        for (line in lines("accents", "damaged")) org.junit.Assert.assertTrue(line, PackFuzzy.searchDamaged(line))
    }

    @Test fun strayLookalikeLettersBecomeLatin() {
        for (vector in objects("latin")) {
            assertEquals(vector.getString("in"), vector.getString("out"), LatinLookalikes.fold(vector.getString("in")))
        }
    }

    /** Yazı tanımanın harf hataları (#1576 beta.121): sondaki ünlemin kesme okunuşu, "VV", "-r HE", bölünmüş "Y o". */
    @Test fun letterMisreadsAreRepaired() {
        for (vector in objects("letters")) {
            assertEquals(vector.getString("in"), vector.getString("out"), OcrLetters.repair(vector.getString("in")))
        }
    }

    /** Ekran yazısında yalnız harf karışmaları düzelir (#1576 Mortal Shell II "NFW WEAPON ACQUIRED"); ünlem kuralı altyazıya özgü. */
    @Test fun screenTextGetsOnlyLetterRepairs() {
        assertEquals("NEW WEAPON ACQUIRED", OcrLetters.repairCaps("NFW WEAPON ACQUIRED"))
        assertEquals("YOU'RE NOT READY", OcrLetters.repairCaps("YOU RE NOT READY"))
        assertEquals("Smash 'n' Grabs", OcrLetters.repairCaps("Smash 'n' Grabs"))
        assertEquals("Watch your hands'", OcrLetters.repairCaps("Watch your hands'"))
    }

    /**
     * Eşya alma bildirimi altyazının başına yapışınca atılır (#1713 Dark Souls Remastered); tek başına bildirim, üç noktasız
     * ya da küçük harfli sayı satırı dokunulmaz.
     */
    @Test fun pickupNoticeIsCutFromSpeech() {
        assertEquals("...I would hate to harm you after death...So, go now...",
            OcrNoise.withoutLeadingMark("5 Estus Flask...I would hate to harm you after death...So, go now..."))
        assertEquals("...Oh, and take this, too.", OcrNoise.withoutLeadingMark("1 Undead Asylum F2 East Key ...Oh, and take this, too."))
        assertEquals("5 Estus Flask", OcrNoise.withoutLeadingMark("5 Estus Flask"))
        assertEquals("3 men came...They took it all.", OcrNoise.withoutLeadingMark("3 men came...They took it all."))
        assertEquals("2 Days Later. We found him.", OcrNoise.withoutLeadingMark("2 Days Later. We found him."))
        assertEquals("5 Estus Flask...OK", OcrNoise.withoutLeadingMark("5 Estus Flask...OK"))
    }

    @Test fun repeatedSpeakerNameIsCollapsed() {
        for (vector in objects("repeatedName")) {
            assertEquals(vector.getString("in"), vector.getString("out"), SpeakerPrefix.collapsingRepeatedName(vector.getString("in")))
        }
    }

    /** Altyazı hattı okumayı çevirmeden önce düzeltir: çevirmene adsız, Latin harfli cümle gider. */
    @Test fun pipelineTranslatesTheCorrectedLine() {
        for (vector in objects("pipeline")) {
            val read = vector.getString("read")
            assertEquals(read, listOf(vector.getString("requested")), translate(List(6) { read }))
        }
    }

    /** Aynı yerde art arda gelen bozuk okunuş az önce çevrilen satırın yerine yeniden çevrilmez (GTA 5, CS-5EVH2Y). */
    @Test fun misreadVariantIsNotTranslatedAgain() {
        for (hold in listOf(false, true)) for (vector in objects("variants")) {
            val reads = vector.getJSONArray("reads").let { array -> (0 until array.length()).map { array.getString(it) } }
            val requested = vector.getJSONArray("requested").let { array -> (0 until array.length()).map { array.getString(it) } }
            assertEquals("$hold: " + reads.joinToString(" | "), requested, translate(reads.flatMap { read -> List(4) { read } }, hold))
        }
    }

    private fun translate(frames: List<String>, hold: Boolean = false): List<String> {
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
            for (frame in frames) {
                // Ortalanmış altyazı gibi: kutu yazının uzunluğuyla genişler (kısa satır tam satırın kutusunu kaplamaz).
                val half = minOf(0.4, frame.length * 0.0075)
                pipeline.process(Reading(listOf(TextLine(frame, TextBox(0.5 - half, 0.85, 0.5 + half, 0.90)))), TextBox(0.0, 0.0, 1.0, 1.0))
                executor.submit {}.get(5, TimeUnit.SECONDS)
                time += 150
            }
            return requested.toList()
        } finally {
            executor.shutdownNow()
        }
    }
}
