// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import kotlin.math.abs

/**
 * Az önce gösterilen satırın cümle sınırından kesilmiş önü ya da sonu. GTA 6 çatışmalarında altyazı kalabalık ve hareketli
 * sahnenin üstünde durur; yazı tanıma bir iki karede satırın yalnız bir cümlesini okur. Kullanıcı bildirimi (GitHub #1735
 * g1406-1217, Windows beta.129): "Really? We gotta go!" ardından "We gotta go!" ve "Really?", "Don't! Just don't! Why would
 * you kill me! I'm nice!" ardından (araya "They went in there!" girmişken) aynısı ve "Don't!" yeni satır sayılıp TV'de ayrı
 * ayrı yeniden gösteriliyordu; tam satır hemen geri geliyordu. Okuma tek satırdır, konuşan adı taşımaz ve önceki satırın
 * (adı atılmış) cümlelerinin baştan ya da sondan bir kısmıdır ya da cümlelerin aynısıdır; tam satırdaki yerinde durur: önü
 * tam satırın sol kenarında, sonu sağ kenarında (ekranın ortasına göre simetrik kutuda tam satırı kaplar; oyunun ayrı
 * söylediği kısa replik ortalanır, dar kalır). Cümle ortasından kesilen parça ("I swear to God, you kill me!" / "You kill
 * me!"), başa sözcük eklenmiş okuma ve yeri bilinmeyen okuma yenidir. Süre ve bölgenin temizlenmediği şartını hat koyar.
 * Mac/iPhone (SentencePart.isPartReread) ve Windows (SentencePart.IsPartReread) aynı; örnekler fixtures/sentence-part.json.
 */
object SentencePart {
    /** Önü ya da sonu, ortalanmış kutuda tam satırın kenarından en çok bu kadar (önceki satırın genişliğine oranla) uzakta olabilir. */
    internal const val EDGE_SHARE = 0.1

    fun isPartReread(source: String, box: TextBox?, previous: String, previousBox: TextBox?): Boolean {
        if (box == null || previousBox == null || source.contains('\n') || previous.contains('\n')) return false
        if (SpeakerPrefix.split(source) != null || !(box.top < previousBox.bottom && previousBox.top < box.bottom)) return false
        val part = TextMatch.normalize(source)
        if (part.none { it.isLetter() }) return false
        val named = SpeakerPrefix.split(previous)
        val sentences = sentences(named?.body ?: previous)
        if (sentences.isEmpty()) return false
        val whole = TextMatch.normalize(sentences.joinToString(" "))
        // Hat kutuyu ekranın ortasına göre simetrik yapar (centeredOnScreen): ortalanmış satırın yarım okunuşu da tam satırın
        // kutusuna döner, oyunun ayrı söylediği kısa replik dar kalır.
        val own = box.centeredOnScreen()
        val full = previousBox.centeredOnScreen()
        val tol = maxOf(0.005, (full.right - full.left) * EDGE_SHARE)
        val atLeft = abs(own.left - full.left) <= tol && own.right <= full.right + tol
        val atRight = abs(own.right - full.right) <= tol && own.left >= full.left - tol
        if (part == whole) return named == null || atRight
        for (count in 1 until sentences.size) {
            if (named == null && atLeft && part == TextMatch.normalize(sentences.take(count).joinToString(" "))) return true
            if (atRight && part == TextMatch.normalize(sentences.takeLast(count).joinToString(" "))) return true
        }
        return false
    }

    /** Cümle sonu imiyle (. ! ? …) biten ve ardından boşluk gelen yerlerden bölünmüş cümleler. */
    internal fun sentences(text: String): List<String> {
        val result = mutableListOf<String>()
        val current = StringBuilder()
        for (i in text.indices) {
            current.append(text[i])
            val next = if (i + 1 < text.length) text[i + 1] else ' '
            if (text[i] in ".!?…" && next.isWhitespace()) {
                val piece = current.toString().trim()
                if (piece.isNotEmpty()) result.add(piece)
                current.clear()
            }
        }
        val rest = current.toString().trim()
        if (rest.isNotEmpty()) result.add(rest)
        return result
    }
}
