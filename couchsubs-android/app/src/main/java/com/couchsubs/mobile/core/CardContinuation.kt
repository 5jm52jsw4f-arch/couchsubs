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
 * Tek başına anlamlı cümle ("and I met that bachelorette party", "but I know you didn't plan on seeing me.") birleşmez ve
 * zincir büyümez (yalnız hemen önceki kart eklenir): telefon görüşmesinde üç kartın her birinde önceki kartların Türkçesi
 * yeniden gösteriliyordu (GitHub #1735 g1035-1217, Windows beta.129).
 */
object CardContinuation {
    /** Önceki kartın ilk gönderilmesinden sonra en çok bu kadar süre içinde gelen kart devam sayılır. */
    const val WITHIN_MS = 4000L
    /** Birleşen cümlenin en çok uzunluğu. */
    internal const val MAX_CHARS = 300

    private val connectives = setOf("and", "but", "so", "or", "then", "because", "cause", "plus", "yet")
    private val openers = setOf("now", "then", "maybe", "really", "if", "when", "yeah")
    private val subjects = setOf("i", "you", "he", "she", "it", "we", "they", "there")
    /** Yalnız kısaltmayla ("that's", "what's") özne sayılanlar; "that you..." yan cümledir. */
    private val contractedSubjects = setOf("that", "this", "what", "who", "everybody", "everyone", "nobody", "somebody", "someone")
    private val contractions = setOf("m", "re", "s", "ve", "ll", "d")

    /**
     * [source] kartı [shown] kartının süren cümlesiyse önüne eklenecek metin (öncekinin adsız, tek satır cümlesi); değilse null.
     * [shownLead]: önceki kartın kendi önüne eklenmiş metin; [source] aynı kartın uzamış ya da yeniden okunuşuysa o kullanılır.
     */
    fun leadIn(source: String, shown: String, shownLead: String? = null): String? {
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
        if (b.isEmpty()) return null
        // Aynı kart uzadı ya da harf farkıyla yeniden okundu: kendi önüne eklenmez.
        if (b.contains(a) || TextMatch.isSimilar(a, b)) return shownLead
        if (a.contains(b) || standsAlone(tail, head) || looksGarbled(tail)) return null
        return head
    }

    /**
     * Kart bozuk okunmuş mu: ilk üç parçasından biri tek küçük harf kırıntısı ("a", "i" değil) ya da en az iki tümü büyük
     * harfli sözcük taşıyor ("Go to the" / "in r HOO, WOW"; #1735 g1211-1220). Windows ve Mac/iPhone aynı.
     */
    internal fun looksGarbled(tail: String): Boolean {
        val parts = tail.split(' ').filter { it.isNotEmpty() }.map { it.trim(',', '.', '!', '?', ';', ':', '…', '"', '\'') }
        if (parts.take(3).any { it.length == 1 && it[0].isLowerCase() && it != "a" && it != "i" }) return true
        return parts.count { part -> part.length >= 2 && part.all { it.isLetter() && it.isUpperCase() } && part != "OK" } >= 2
    }

    /**
     * Kart kendi öznesiyle başlayan tam cümle mi: bağlaç + özne ("and I met", "but now you've gotta") ya da virgülle biten
     * karttan sonra özne ("we're gonna have to").
     */
    internal fun standsAlone(tail: String, head: String): Boolean {
        val words = tail.lowercase().replace('’', '\'').split(' ').filter { it.isNotEmpty() }
        var index = 0
        if (words[0] in connectives) {
            index = 1
            if (words.size > 1 && words[1].removeSuffix(",") in openers) index = 2
        } else if (!head.endsWith(",")) return false
        if (words.size <= index + 1 || words[index + 1].none { it.isLetterOrDigit() }) return false
        if (words[index] == "y'all") return true
        val parts = words[index].split("'", limit = 2)
        if (parts.size == 1) return parts[0] in subjects
        return parts[1] in contractions && parts[0] in subjects || parts[1] == "s" && parts[0] in contractedSubjects
    }

    /** Satırları tek satıra indirilmiş metin. */
    fun flat(text: String): String = text.split('\n', '\r').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" ")
}
