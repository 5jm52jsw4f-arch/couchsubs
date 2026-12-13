// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * Bir altyazı çevirisinde çevirmenin ne yaptığını sayar (yalnız günlük için; çeviriyi değiştirmez): önbellekten dönen
 * parçalar, sözlüğün tam satır karşılıkları ve motorun yeni çevirdiği parçalar (motor adıyla). Okuma hattı çeviriyi
 * [current] ayarlıyken çalıştırır; çeviri aynı iş parçacığında yürüdüğü için ([ThreadLocal]) ek alan ve ekran
 * çevirmenleri sayılmaz. Mac/iPhone ve Windows'taki `TranslationProbe` ile aynı.
 */
class TranslationProbe {
    private var hits = 0
    private var glossary = 0
    private val fresh = mutableListOf<String>()

    @Synchronized fun noteHit() { hits++ }

    @Synchronized fun noteGlossary() { glossary++ }

    @Synchronized fun noteFresh(engine: String) { fresh.add(engine) }

    /** Satırın kaynağı: motor yeni çevirdiyse [TranslationSources.ENGINE] (son motorun adıyla), yoksa sözlük, önbellek. */
    @Synchronized
    fun origin(): Pair<String, String?> = when {
        fresh.isNotEmpty() -> TranslationSources.ENGINE to fresh.last()
        glossary > 0 -> TranslationSources.GLOSSARY to null
        hits > 0 -> TranslationSources.CACHE to null
        else -> TranslationSources.ENGINE to null
    }

    companion object {
        private val local = ThreadLocal<TranslationProbe?>()

        /** Bu iş parçacığında süren altyazı çevirisinin sayacı; yoksa null. */
        var current: TranslationProbe?
            get() = local.get()
            set(value) = local.set(value)
    }
}

/**
 * Altyazı satırlarının nereden geldiğinin [WINDOW_MS]'lik özeti (CS-UPX35S: "hazır paket varken çeviri bozuk" bildirimi
 * günlükte çözülebilsin). Pencere dolunca tek satır yazılır:
 * `çeviri kaynakları (30 sn): 12 satır; paket 8, önbellek 1, sözlük 0, aslı 1, motor 2 (ücretsiz 2); motora giden: "…", "…"`.
 * Motora giden ilk [SAMPLES] satırın ilk [EXCERPT] karakteri yazılır (oyunun metni; kişisel veri yok). İş parçacığı
 * güvenli. Mac/iPhone ve Windows (TranslationSources) aynı biçim.
 */
class TranslationSources(private val windowMs: Long = WINDOW_MS) {
    private val counts = LinkedHashMap<String, Int>()
    private val engines = LinkedHashMap<String, Int>()
    private val samples = mutableListOf<String>()
    private var start: Long? = null
    private var unusedNoted = false

    /**
     * Paketlerin neden kullanılmadığı ([PackLogSummary.unusedReason]); verilirse paket 0 olan ilk özetin sonuna bir kez
     * eklenir: `…; paketler kullanılmıyor: oyun dili Japonca (paketler yalnız İngilizce oyunda)` (CS-23K2TN).
     */
    @get:Synchronized @set:Synchronized
    var packsUnused: String? = null
        set(value) {
            if (value != field) unusedNoted = false
            field = value
        }

    /** Gösterilen bir satır; pencere dolduysa yazılacak özet satırı döner (içinde bu satır da vardır). */
    @Synchronized
    fun record(origin: String, engine: String?, source: String, nowMs: Long): String? {
        val begun = start ?: nowMs.also { start = it }
        counts[origin] = (counts[origin] ?: 0) + 1
        if (origin == ENGINE) {
            if (engine != null) engines[engine] = (engines[engine] ?: 0) + 1
            if (samples.size < SAMPLES) samples.add(excerpt(source))
        }
        if (nowMs - begun < windowMs) return null
        var line = summary((nowMs - begun) / 1000)
        val unused = packsUnused
        if ((counts[PACK] ?: 0) == 0 && unused != null && !unusedNoted) {
            unusedNoted = true
            line += "; $unused"
        }
        counts.clear()
        engines.clear()
        samples.clear()
        start = null
        return line
    }

    private fun summary(seconds: Long): String {
        val total = counts.values.sum()
        val parts = ORIGINS.joinToString(", ") { "$it ${counts[it] ?: 0}" }
        val named = if (engines.isEmpty()) "" else " (" + engines.entries.joinToString(", ") { "${it.key} ${it.value}" } + ")"
        val sent = if (samples.isEmpty()) "" else "; motora giden: " + samples.joinToString(", ") { "\"$it\"" }
        return "çeviri kaynakları ($seconds sn): $total satır; $parts$named$sent"
    }

    companion object {
        const val WINDOW_MS = 30_000L
        const val SAMPLES = 3
        const val EXCERPT = 40
        const val PACK = "paket"
        const val CACHE = "önbellek"
        const val GLOSSARY = "sözlük"
        const val ORIGINAL = "aslı"
        const val ENGINE = "motor"
        /** Özetteki sıra; motor en sonda, adları ardından ayraç içinde. */
        private val ORIGINS = listOf(PACK, CACHE, GLOSSARY, ORIGINAL, ENGINE)

        /** Satırın ilk [EXCERPT] karakteri (satır sonları boşluk, tırnak kesmeye döner). */
        fun excerpt(source: String): String {
            val flat = source.replace('\n', ' ').replace('"', '\'').trim()
            return if (flat.length > EXCERPT) flat.take(EXCERPT) + "…" else flat
        }
    }
}
