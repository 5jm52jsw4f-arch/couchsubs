// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * Günlüğün paket özeti (CS-23K2TN: oyun dili Japonca seçiliydi, paketler bu yüzden hiç kullanılmıyordu ama günlükte ne oyun
 * dili ne paketlerin durumu yazıyordu; "oturum başladı" satırı da ceviri.log kırpılınca gitmişti). Paylaşılan günlüğün
 * başlığına (her zaman en üstte) ve "oturum başladı" satırına eklenir:
 * `oyun dili: Japonca (ja), paketler: kapalı: oyun dili İngilizce değil, yüklü paket: 36 (gta-6 v19), seçili oyun: yok, paket sınırı: yok`.
 * Yüklü paket sayısı, paket sürümleri ve seçili oyun uygulamanın o anki durumundan ([noteInstalled], [noteVersions],
 * [noteGame]) okunur. Mac/iPhone (PackLogSummary.swift) ve Windows (PackLogSummary.cs) aynı biçim; ortak deneme dosyası
 * pack-log-summary.json.
 */
object PackLogSummary {
    enum class State { ON, OFF_SETTING, OFF_LANGUAGE }

    /** Sürümü yazılan paket (en çok sorulan). */
    const val VERSIONED_PACK = "gta-6"

    private val LANGUAGES = mapOf("en" to "İngilizce", "ja" to "Japonca", "de" to "Almanca", "fr" to "Fransızca", "es" to "İspanyolca")

    fun state(packsEnabled: Boolean, sourceLanguage: String): State = when {
        !packsEnabled -> State.OFF_SETTING
        sourceLanguage == "en" -> State.ON
        else -> State.OFF_LANGUAGE
    }

    /** Oyun dilinin Türkçe adı (Ayarlar'daki seçenekler); bilinmeyen dilde null. */
    fun languageName(code: String): String? = LANGUAGES[code]

    /**
     * Oyun dili değişince günlüğe giden satır; aynıysa null (CS-23K2TN: kullanıcı "o ayara dokunmadım" diyordu, günlükte
     * dilin ne zaman değiştiği görünmüyordu). Mac/iPhone ve Windows aynı: `ayar: oyun dili İngilizce (en) → Japonca (ja)`.
     */
    fun languageChange(old: String, new: String): String? {
        if (old == new) return null
        fun named(code: String) = languageName(code)?.let { "$it ($code)" } ?: code
        return "ayar: oyun dili ${named(old)} → ${named(new)}"
    }

    /** Özet satırı. [installed] null: paketler henüz okunmadı. */
    fun line(sourceLanguage: String, packsEnabled: Boolean, installed: Int?, gta6Version: Long?, game: String?, limit: String?): String {
        val language = languageName(sourceLanguage)?.let { "$it ($sourceLanguage)" } ?: sourceLanguage
        val packs = when (state(packsEnabled, sourceLanguage)) {
            State.ON -> "açık"
            State.OFF_SETTING -> "kapalı: ayar"
            State.OFF_LANGUAGE -> "kapalı: oyun dili İngilizce değil"
        }
        val count = installed?.toString() ?: "bilinmiyor"
        val version = gta6Version?.let { "$VERSIONED_PACK v$it" } ?: "$VERSIONED_PACK sürümü yok"
        return "oyun dili: $language, paketler: $packs, yüklü paket: $count ($version), " +
            "seçili oyun: ${nonEmpty(game) ?: "yok"}, paket sınırı: ${nonEmpty(limit) ?: "yok"}"
    }

    /** Paketlerin neden hiç kullanılmadığı ("çeviri kaynakları" özetinde paket 0 iken bir kez yazılır); kullanılıyorsa null. */
    fun unusedReason(sourceLanguage: String, packsEnabled: Boolean, installed: Int?): String? =
        when (state(packsEnabled, sourceLanguage)) {
            State.OFF_SETTING -> "paketler kullanılmıyor: ayarda kapalı"
            State.OFF_LANGUAGE ->
                "paketler kullanılmıyor: oyun dili ${languageName(sourceLanguage) ?: sourceLanguage} (paketler yalnız İngilizce oyunda)"
            State.ON -> if (installed == 0) "paketler kullanılmıyor: yüklü paket yok" else null
        }

    private fun nonEmpty(text: String?): String? = text?.trim()?.takeIf { it.isNotEmpty() }

    // Uygulamanın o anki durumu

    @Volatile private var installed: Int? = null
    @Volatile private var versions: Map<String, Long> = emptyMap()
    @Volatile private var game: Pair<String?, String?> = null to null

    /** Paketler (yeniden) okundu ([GamePackLibrary]). */
    fun noteInstalled(count: Int) {
        installed = count
    }

    /** Sunucudan inen paketlerin sürümleri (paket kimliği → sürüm; PackStore). */
    fun noteVersions(versions: Map<String, Long>) {
        this.versions = versions
    }

    /** Oynanan oyun ve elle seçilen oyunun paket sınırı (PlayedGame). */
    fun noteGame(game: String?, limit: String?) {
        this.game = game to limit
    }

    /** Ayarlar ve uygulamanın o anki durumuyla özet satırı. */
    fun line(sourceLanguage: String, packsEnabled: Boolean): String {
        val (current, limit) = game
        return line(sourceLanguage, packsEnabled, installed, versions[VERSIONED_PACK], current, limit)
    }

    /** Ayarlar ve uygulamanın o anki durumuyla [unusedReason]. */
    fun unusedReason(sourceLanguage: String, packsEnabled: Boolean): String? = unusedReason(sourceLanguage, packsEnabled, installed)
}
