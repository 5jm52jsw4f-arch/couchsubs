// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * İki altyazı kartına bölünen cümle. GTA 6 uzun cümleyi art arda iki karta bölüyor: "He was a pathetic pussy that couldn't
 * take a bump" / "without shitting his pants.", "Niko: I haven't killed anybody" / "Niko: since 2012." Her kart ayrı
 * çevriliyor, TV'de cümle yarım ("Kimseyi öldürmedim" / "2012'den beri.") görünüyordu (GitHub #1735 g1126, Windows beta.127).
 * Önceki kart cümleyi bitirmeden (nokta, ünlem, soru, üç nokta, tire olmadan) kalktıysa ve hemen ardından gelen kart küçük
 * harfle, bilinen bir İngilizce sözcükle başlıyorsa ikincisi öncekinin devamıdır: iki kart birlikte çevrilir, ikinci kartta
 * cümlenin tamamının Türkçesi görünür. Başka konuşanın kartı (farklı ad) birleşmez. Mac/iPhone (CardContinuation.swift) ve
 * Windows (CardContinuation.cs) aynı kuralı uygular; ortak deneme dosyası card-continuation.json.
 */
object CardContinuation {
    /** Önceki kartın ilk gönderilmesinden sonra en çok bu kadar süre içinde gelen kart devam sayılır. */
    const val WITHIN_MS = 4000L
    /** Birleşen cümlenin en çok uzunluğu. */
    internal const val MAX_CHARS = 300

    /** [source] kartı [shown] kartının süren cümlesiyse önüne eklenecek metin (öncekinin adsız, tek satır cümlesi); değilse null. */
    fun leadIn(source: String, shown: String): String? {
        val before = SpeakerPrefix.split(shown)
        val after = SpeakerPrefix.split(source)
        if (before != null && after != null && !before.name.equals(after.name, ignoreCase = true)) return null
        val head = flat(before?.body ?: shown)
        val tail = flat(after?.body ?: source)
        if (head.isEmpty() || tail.isEmpty() || head.length + tail.length + 1 > MAX_CHARS) return null
        val end = head.trimEnd('"', '\'', '”', '’')
        if (end.isEmpty() || !(end.last().isLetterOrDigit() || end.last() == ',')) return null
        if (head.endsWith(",,")) return null
        if (!tail[0].isLetter() || !tail[0].isLowerCase()) return null
        val word = tail.takeWhile { it.isLetter() || it == '\'' || it == '’' }.lowercase()
        if (word.length < 2 || !(word in OcrLetters.knownWords || word.filter { it.isLetter() } in OcrLetters.knownWords)) return null
        // Önceki kartın sonunun yeniden okunuşu devam değildir.
        val a = TextMatch.normalize(head)
        val b = TextMatch.normalize(tail)
        if (b.isEmpty() || a.contains(b)) return null
        return head
    }

    /** Kartın birleşmiş cümlesi: önceki kartla birleştiyse adı (varsa) ve iki kartın tek satır cümlesi. */
    fun cardText(source: String, leadIn: String?): String {
        if (leadIn == null) return source
        val split = SpeakerPrefix.split(source)
        val sentence = "$leadIn ${flat(split?.body ?: source)}"
        return if (split == null) sentence else "${split.name}: $sentence"
    }

    /** Satırları tek satıra indirilmiş metin. */
    fun flat(text: String): String = text.split('\n', '\r').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" ")
}
