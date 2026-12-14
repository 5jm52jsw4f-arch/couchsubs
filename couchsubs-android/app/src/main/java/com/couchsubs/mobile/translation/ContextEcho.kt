// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.translation

/**
 * DeepL'e bağlamla giden çok kısa satırın yanıtı bağlamdaki öteki satırın çevirisi mi (GitHub #1735 g1605: oyun başında
 * "Giorgio!" yalnız ad; bağlamda "Yeah, if we're training we should probably try and find the gym." / "He said it was
 * on the other side of the building." / "Meet Giorgio" vardı. DeepL bu kısa satır için bağlamdaki konuşmayı çevirip
 * döndürdü; yanıt önbelleğe yazıldı ve sonraki "Lucia: Giorgio!" ekranda başka bir konuşma olarak göründü). Kaynak en
 * çok 3 sözcükse ve yanıt bundan belirgin uzunsa (en az `max(s+3, 2s+1)` sözcük ve kaynağın iki katından 8 harf fazla)
 * yanıt şüphelidir: cümle bağlamsız yeniden istenir, önbellekteki böyle kayıt yok sayılır. Satır başındaki konuşan
 * etiketi ("Lucia: …") ikisinde de sayılmaz. Kurallar ortak deneme dosyasından (fixtures/context-echo.json); Mac/iPhone
 * (ContextEcho.isSuspect) ve Windows (ContextEcho.IsSuspect) aynı.
 */
object ContextEcho {
    /** Bu kadar sözcükten uzun kaynak denetlenmez: uzun cümlede DeepL bağlamı çevirmiyor. */
    const val MAX_SOURCE_WORDS = 3

    private val leadingLabel = Regex("""^\s*\p{L}+[:：]""")

    fun isSuspect(source: String, translation: String): Boolean {
        val body = leadingLabel.replaceFirst(source, "")
        val output = leadingLabel.replaceFirst(translation, "")
        val sourceWords = words(body)
        if (sourceWords == 0 || sourceWords > MAX_SOURCE_WORDS) return false
        if (words(output) < maxOf(sourceWords + 3, 2 * sourceWords + 1)) return false
        return letters(output) >= 2 * letters(body) + 8
    }

    /** Harf ya da rakam taşıyan, boşlukla ayrılmış parça sayısı. */
    private fun words(text: String) = text.split(Regex("""\s+""")).count { part -> part.any { it.isLetterOrDigit() } }

    private fun letters(text: String) = text.count { it.isLetter() }
}
