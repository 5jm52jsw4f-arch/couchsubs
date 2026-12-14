// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * Ekrandaki altyazının altına sonradan gelen başka konuşanın satırı. GTA 6 aynı anda konuşan iki kişiyi (ya da konuşma ile
 * polis telsizini) alt alta gösterir; üstteki satır virgülle bitince ("Possible suspects spotted leaving Peacock Bay," /
 * "No. But it's not like she has a lot of options."; "Her and Abe were supposed to keep it all anonymous," / "I want every
 * road flooded…") alttaki satır sarma sayılıp üstteki cümleye ekleniyor, TV'de iki kişinin sözü tek cümle olarak
 * görünüyordu (GitHub #1735 g1250/g1317, Windows beta.127). Sarılan satırlar ekrana birlikte gelir; üstteki satır tek başına
 * okunup çevrildikten sonra altına büyük harfle başlayan satır geldiyse bu sarma değil yeni sözdür. Yalnız virgülle biten
 * üst satırda (cümle sonundan sonra [SubtitleSegmenter.startsReply] zaten ayırıyor). İki parça ayrı çevrilir, arada satır
 * sonu kalır. Mac/iPhone (LateReply.swift) ve Windows (LateReply.cs) aynı kuralı uygular; ortak deneme dosyası late-reply.json.
 */
object LateReply {
    /** Üst satırın tek başına gösterilmesinden sonra en çok bu kadar süre içinde gelen satır yeni söz sayılır. */
    const val WITHIN_MS = 3000L

    /** [source] ekrandaki [shown] satırlarıyla başlayıp altına büyük harfle başlayan yeni satır ekliyorsa üstteki satır sayısı. */
    fun headLines(source: String, shown: String): Int? {
        val upper = lines(shown)
        val all = lines(source)
        if (upper.isEmpty() || all.size <= upper.size || all.take(upper.size) != upper) return null
        val end = upper.last().trimEnd('"', '\'', '”', '’', ')', ']')
        if (!end.endsWith(',') || end.endsWith(",,")) return null
        val next = all[upper.size].trimStart('"', '\'', '“', '‘', '¿', '¡')
        if (next.isEmpty() || !next[0].isLetter() || !next[0].isUpperCase()) return null
        return upper.size
    }

    /** Çevrilecek metnin üstteki [head] satırı ve alttaki yeni söz; satır sayısı yetmiyorsa null. */
    fun parts(input: String, head: Int): kotlin.Pair<String, String>? {
        val all = lines(input)
        if (head <= 0 || all.size <= head) return null
        return all.take(head).joinToString("\n") to all.drop(head).joinToString("\n")
    }

    /** [head] verilmişse iki parça ayrı çevrilip satır sonuyla birleşir; değilse metin olduğu gibi çevrilir. */
    fun translate(input: String, head: Int?, translate: (String) -> String): String {
        val parts = head?.let { parts(input, it) } ?: return translate(input)
        val first = translate(parts.first)
        val second = translate(parts.second)
        return first + "\n" + second
    }

    private fun lines(text: String): List<String> =
        text.split('\n').map { it.trim(' ', '\t', '\r') }.filter { it.isNotEmpty() }
}
