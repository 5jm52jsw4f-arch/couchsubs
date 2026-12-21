// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * Sessizlik bekçisi: altyazı alanında konuşmaya benzeyen satır ([isSpeech]) [SILENCE_MS] boyunca okunup hiçbir çeviri
 * gönderilmediyse o satır süzgeçler atlanarak doğrudan çevrilir. En çok [SILENCE_MS]'de bir satır gönderir; aynı satırı bir
 * kez. İlke: fazladan bir HUD çevirisi kabul, diyaloğun kaybolması kabul değil (Mac/iPhone SilenceWatch.swift, Windows
 * SilenceWatch.cs ile aynı kurallar).
 */
class SilenceWatch {
    companion object {
        const val SILENCE_MS = 10_000L
        /** Konuşma sayılmak için en az bu kadar sözcük. */
        const val MIN_WORDS = 3
        /** Rakam taşıyan satır ancak bu kadar sözcükle konuşma sayılır (sayaç, para, saat gibi HUD yazıları geçmesin). */
        const val DIGIT_WORDS = 5
        /** Açık zeminde koyu yazı sayılıp atılan satır son atılışından bu kadar süre bekçiye aday olmaz ([paper]). */
        const val PAPER_HOLD_MS = 30_000L
        /** Okunuşu bu oranda benzeyen satır aynı kâğıt yazısı sayılır ([SceneTextMemory.SIMILARITY] ile aynı). */
        const val PAPER_SIMILARITY = 0.75

        /**
         * Konuşmaya benzeyen satır: en az üç sözcük, küçük harf içerir ve cümle sonu noktalamasıyla biter ya da konuşan
         * adıyla başlar. Tek sözcük, BÜYÜK HARF etiket ve rakamlı kısa HUD yazısı geçmez.
         */
        fun isSpeech(raw: String): Boolean {
            val text = raw.trim()
            val words = text.split(Regex("\\s+")).count { it.isNotEmpty() }
            if (words < MIN_WORDS || text.none { it.isLowerCase() }) return false
            if (text.any { it.isDigit() } && words < DIGIT_WORDS) return false
            return SubtitleStabilizer.endsSentence(text) || SpeakerPrefix.split(text) != null
        }

        /**
         * Konuşma satırı (sözcük sınırı yok): küçük harf içerir ve cümle sonu ya da yarım cümle noktalamasıyla (, - — : ;)
         * biter ya da konuşan adıyla başlar. "Tabii.", "N'aber, Jay?", "Of, siktir-" geçer; BÜYÜK HARF menü etiketi
         * ("RESTORE DEFAULT"), noktalamasız menü/HUD yazısı ("Resume Game", "1.00km") geçmez. Menü sırasında bekletilen
         * satırların menü kapanınca gönderilmesi ve okunan altyazının menü algısını bitirmesi bunu kullanır (#1240;
         * Windows ve Mac/iPhone aynı).
         */
        fun isSpokenLine(raw: String): Boolean {
            val text = raw.trim()
            if (text.none { it.isLowerCase() }) return false
            if (SpeakerPrefix.split(text) != null) return true
            val words = text.split(Regex("\\s+")).count { it.isNotEmpty() }
            if (text.any { it.isDigit() } && words < MIN_WORDS) return false
            val end = text.trimEnd('"', '\'', '”', '’', '»', ')', ']')
            return SubtitleStabilizer.endsSentence(text) || (end.isNotEmpty() && end.last() in ",-–—:;")
        }
    }

    private var since: Long? = null
    private var lastFired: Long? = null
    private val done = mutableSetOf<String>()
    private val paperLines = mutableMapOf<String, Long>()

    /** Hat bir çeviri gönderdi: sessizlik bitti. */
    fun sent() { since = null }

    /** Okunan satırlardan çevrilmesi gereken (süre dolduysa); yoksa null. */
    fun due(lines: List<String>, time: Long): String? {
        paperLines.entries.removeAll { time - it.value > PAPER_HOLD_MS || time < it.value }
        val candidate = lines.filter { isSpeech(it) && TextMatch.normalize(it) !in done && !onPaper(it) }.maxByOrNull { it.length }
        if (candidate == null) {
            since = null
            return null
        }
        val start = since ?: run { since = time; return null }
        if (time - start < SILENCE_MS || lastFired?.let { time - it < SILENCE_MS } == true) return null
        return candidate
    }

    /** Satır gönderildi; aynı satır yeniden gönderilmez, bekçi yeniden [SILENCE_MS] bekler. */
    fun fired(text: String, time: Long) {
        done.add(TextMatch.normalize(text))
        lastFired = time
        since = time
    }

    /**
     * Açık zeminde koyu yazı ([InkTone]: yükleme ekranının kâğıdı, duvardaki ilan) sayılıp atılan satırlar (#1913, Metro 2033
     * Redux): yükleme ekranındaki ipucu paragrafı her karede kâğıt yazısı sayılıp atılıyordu; 10 sn sonra satırlar sabit satır
     * (HUD) süzgecine geçince bekçi tutanı "sabit satır" sanıp paragrafın tek satırını ("ideal criteria are disposed of.")
     * altyazı diye çevirtiyordu. Bu satırlar [PAPER_HOLD_MS] boyunca aday olmaz. Oyunun altyazısı koyu yazıysa [DarkInkStyle]
     * InkTone'u kapatır ve [forgetPaper] çağrılır. Windows (Paper) ve Mac/iPhone (paper) aynı.
     */
    fun paper(lines: List<String>, time: Long) {
        for (line in lines) {
            val key = TextMatch.normalize(line)
            if (key.isNotEmpty()) paperLines[key] = time
        }
    }

    /** Oyunun altyazısı koyu yazı sayıldı: kâğıt yazısı diye tutulan satırlar unutulur. */
    fun forgetPaper() = paperLines.clear()

    private fun onPaper(line: String): Boolean {
        if (paperLines.isEmpty()) return false
        val key = TextMatch.normalize(line)
        return paperLines.keys.any { it == key || TextMatch.isSimilar(key, it, PAPER_SIMILARITY) }
    }
}
