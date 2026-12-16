// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import android.content.Context
import com.couchsubs.mobile.Services
import com.couchsubs.mobile.core.SubtitleServer

/**
 * Samsung TV'nin adresi değişince altyazı akışına bağlanan TV uygulamasından yeni adresi öğrenme (#1862; Mac/iPhone
 * `SamsungTVFollow`, Windows `SamsungTvFollow` ile aynı kural; Android TV karşılığı [AndroidTvFollow], #1795).
 *
 * CS-KR3ECF (Redmi Note 8 Pro, Samsung Tizen 4.0): modem TV'ye her gün yeni adres veriyordu (.194 → .143 → .157 → … →
 * .172). TV uygulaması her gün yeni adresten bağlandı, "kayıtlı TV'den değil, başka TV'den bağlandı; güncelleme
 * önerilmiyor" yazıldı; ağ aramasıyla yeniden bulma (#1540) bu TV'yi bulamadığı için kayıt eski adreste kaldı, TV uygulaması
 * 3 hafta 0.9.88'de kaldı ve güncelleme hiç önerilmedi.
 *
 * Kural: kayıtlı TV Samsung iken başka adresten TV uygulaması bağlanırsa, kayıtlı adreste kayıtlı TV artık yoksa (8001'de
 * Samsung yanıtı yok ya da başka bir Samsung'un kimliği var) ve bağlanan adres 8001'de Samsung TV olarak tanınırsa kayıt o
 * adrese taşınır. Kimlik (Samsung `id` ya da `wifiMac`) iki tarafta da biliniyorsa eşleşmesi gerekir; bilinmiyorsa ağda
 * (kayıtlı adres dışında) başka Samsung TV olmamalıdır. Son dakikalarda kayıtsız iki farklı adresten TV uygulaması
 * bağlandıysa değiştirilmez. Taşıma eşli TV kaydını değiştirir ([TvRelocation.moveTo]): sdb ile açma, TV izni ve güncelleme
 * önerisi yeni adresi kullanır; TV'deki Host PC IP (#1686) telefonun adresidir, buna dokunulmaz.
 */
object SamsungTvFollow {
    /** "Samsung TV yeni adreste: eski → yeni (UUID ile)". */
    fun movedLine(old: String, new: String, how: TvIdentity.Match) = "Samsung TV yeni adreste: $old → $new (${how.text})"

    /**
     * Taşımanın yapılmama nedeni (CS-WPZ6CY: taşıma olmayınca günlükte hiçbir satır yoktu, neden görünmüyordu). Günlüğe
     * [refusedLine] ile yazılır; Mac/iPhone ve Windows'ta aynı kodlar ve metinler.
     */
    sealed class Refusal(val code: String, val text: String) {
        /** Kayıtlı TV Samsung değil (bağlanan adres 8001'de Samsung olarak yanıt verdiyse yazılır). */
        data class SavedNotSamsung(val brand: TvBrand) : Refusal("savedNotSamsung", "kayıtlı TV Samsung değil (${brandName(brand)})")
        /** Son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı (iki TV olabilir). */
        data class OtherAddresses(val hosts: List<String>) :
            Refusal("otherAddresses", "son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı (${hosts.joinToString(", ")})")
        data object StillAtSaved : Refusal("stillAtSaved", "kayıtlı adreste Samsung TV hâlâ yanıt veriyor")
        data object ReporterNotSamsung : Refusal("reporterNotSamsung", "bağlanan adres 8001'de Samsung TV olarak yanıt vermedi")
        data object IdentityMismatch : Refusal("identityMismatch", "kimlik eşleşmedi (UUID/MAC farklı)")
        data class OtherSamsung(val host: String) : Refusal("otherSamsung", "kimlik yok ve ağda başka Samsung TV var ($host)")
        data object RecordChanged : Refusal("recordChanged", "denetim sürerken kayıtlı TV değişti")
    }

    /** Denetimin sonucu: kayıt taşınacak ([moved]) ya da taşınmayacak ([refusal]). */
    data class Outcome(val moved: Pair<FoundTv, TvIdentity.Match>?, val refusal: Refusal?) {
        companion object {
            fun moved(tv: FoundTv, how: TvIdentity.Match) = Outcome(tv to how, null)
            fun refused(refusal: Refusal) = Outcome(null, refusal)
        }
    }

    /** Ağa çıkmadan önceki karar: bakılmaz (TV yok, adres boş, bağlanan kayıtlı TV), bakılır ya da nedeniyle taşınmaz. */
    sealed interface Precheck {
        data object Skip : Precheck
        data object Check : Precheck
        data class Refuse(val refusal: Refusal) : Precheck
    }

    private fun brandName(brand: TvBrand) = when (brand) {
        TvBrand.SAMSUNG -> "Samsung"
        TvBrand.LG -> "LG"
        TvBrand.ANDROID_TV -> "Android TV"
    }

    /** "Samsung TV yeni adreste değil: <neden> (kayıt X, bağlanan Y)". */
    fun refusedLine(refusal: Refusal, saved: String, reporter: String) =
        "Samsung TV yeni adreste değil: ${refusal.text} (kayıt ${saved.ifEmpty { "-" }}, bağlanan $reporter)"

    /**
     * Ağa çıkmadan önceki ön koşul. Kayıtlı TV Samsung değilse [Refusal.SavedNotSamsung] döner: bu neden yalnız bağlanan adres
     * 8001'de Samsung olarak yanıt verirse yazılır (LG ya da Android TV'nin kendi uygulaması bağlandıysa sessiz).
     */
    fun precheck(saved: FoundTv?, reporter: String, recentOthers: Set<String>): Precheck {
        val from = reporter.trim()
        if (saved == null || saved.host.isBlank() || from.isEmpty()) return Precheck.Skip
        if (SubtitleServer.isFromSavedTv(from, saved.host)) return Precheck.Skip
        if (saved.brand != TvBrand.SAMSUNG) return Precheck.Refuse(Refusal.SavedNotSamsung(saved.brand))
        val others = (recentOthers - from).sorted()
        return if (others.isEmpty()) Precheck.Check else Precheck.Refuse(Refusal.OtherAddresses(others))
    }

    /**
     * Ağa çıkmadan önceki ön koşul: kayıtlı TV Samsung, bağlanan adres kayıtlı adres değil ve son dakikalarda kayıtsız
     * başka bir adresten TV uygulaması bağlanmamış.
     */
    fun worthChecking(saved: FoundTv?, reporter: String, recentOthers: Set<String>): Boolean =
        precheck(saved, reporter, recentOthers) == Precheck.Check

    /** Taşınmama satırlarının seyreltilmesi: aynı adres ve aynı neden oturumda (süreç boyunca) bir kez yazılır. */
    class RefusalLog {
        private val written = mutableSetOf<String>()

        /** Bu adres ve neden için satır daha önce yazılmadıysa true (ve yazılmış sayılır). */
        @Synchronized fun shouldWrite(reporter: String, refusal: Refusal): Boolean = written.add("${reporter.trim()}|${refusal.code}")
    }

    /**
     * Bağlanan adresteki cihaz kayıtlı Samsung TV mi. [reporterTv]: o adresin 8001 tanıması (Samsung değilse null ya da başka
     * marka). [found]: ağdaki TV'ler (kimlikle karar verilemezse gerekir; null: aranmadı). Taşınacak kayıt (kayıttaki ad
     * korunur, kimlik tamamlanır) ve nasıl tanındığı; emin olunamazsa null.
     */
    fun verdict(saved: FoundTv, reporter: String, reporterTv: FoundTv?, found: List<FoundTv>?): Pair<FoundTv, TvIdentity.Match>? =
        decide(saved, reporter, reporterTv, found).moved

    /** [verdict] ile aynı karar; taşınmazsa nedeniyle. */
    fun decide(saved: FoundTv, reporter: String, reporterTv: FoundTv?, found: List<FoundTv>?): Outcome {
        if (reporterTv == null || reporterTv.brand != TvBrand.SAMSUNG || reporterTv.host != reporter) return Outcome.refused(Refusal.ReporterNotSamsung)
        val moved = TvIdentity.identified(saved.copy(host = reporter), reporterTv)
        TvIdentity.sameDevice(saved, reporterTv)?.let { same ->
            if (!same) return Outcome.refused(Refusal.IdentityMismatch)
            val byUuid = TvIdentity.normalizedUuid(saved.uuid) != null && TvIdentity.normalizedUuid(reporterTv.uuid) != null
            return Outcome.moved(moved, if (byUuid) TvIdentity.Match.UUID else TvIdentity.Match.MAC)
        }
        // Kimlikle karar verilemiyor: ağda başka Samsung TV varsa hangisi olduğu bilinemez. Kayıtlı adres sayılmaz: orada
        // kayıtlı TV'nin olmadığı [find] içinde denetlendi.
        found ?: return Outcome.refused(Refusal.OtherSamsung("-"))
        found.firstOrNull { it.brand == TvBrand.SAMSUNG && it.host != reporter && it.host != saved.host }
            ?.let { return Outcome.refused(Refusal.OtherSamsung(it.host)) }
        return Outcome.moved(moved, TvIdentity.Match.ONLY_ONE)
    }

    /** Kayıtlı adreste kayıtlı TV hâlâ var mı: orada Samsung yanıt veriyor ve kimliği aynı ya da bilinmiyor. */
    fun stillAtSavedAddress(saved: FoundTv, here: FoundTv?): Boolean =
        here != null && here.brand == TvBrand.SAMSUNG && here.host == saved.host && (TvIdentity.sameDevice(saved, here) ?: true)

    /**
     * Ağ adımları (bloklar): kayıtlı adreste kayıtlı TV hâlâ yanıt veriyorsa bir şey yapılmaz; bağlanan adres 8001'de
     * tanınır, kimlik yetmezse ağ aranır.
     */
    fun find(saved: FoundTv, reporter: String, identify: (String) -> FoundTv?, search: () -> List<FoundTv>): Pair<FoundTv, TvIdentity.Match>? =
        examine(saved, reporter, identify, search).moved

    /** [find] ile aynı ağ adımları; taşınmazsa nedeniyle (günlük satırı için). */
    fun examine(saved: FoundTv, reporter: String, identify: (String) -> FoundTv?, search: () -> List<FoundTv>): Outcome {
        if (stillAtSavedAddress(saved, identify(saved.host))) return Outcome.refused(Refusal.StillAtSaved)
        val reporterTv = identify(reporter)?.takeIf { it.brand == TvBrand.SAMSUNG } ?: return Outcome.refused(Refusal.ReporterNotSamsung)
        if (TvIdentity.hasIdentity(saved) && TvIdentity.hasIdentity(reporterTv)) return decide(saved, reporter, reporterTv, null)
        return decide(saved, reporter, reporterTv, search())
    }

    /** "Samsung TV yeni adreste değil" satırlarının seyreltilmesi. */
    private val refusals = RefusalLog()

    /** Kayıtsız adreslerin izi Android TV'deki ile aynı (10 dk pencere, aynı adrese dakikada en çok bir bakış). */
    private val tracker = AndroidTvFollow.Tracker()

    /** Testlerde ağa çıkılmaz. */
    @Volatile var identify: (String) -> FoundTv? = { host -> runCatching { PairedTv.identify(host) }.getOrNull() }
    @Volatile var search: () -> List<FoundTv> = { runCatching { TvDiscovery.search() }.getOrDefault(emptyList()) }

    /**
     * TV uygulaması kayıtlı TV'nin adresi dışından bağlandı ([TvAppUpdate.reported]): ön koşul tutarsa arka planda bakılır,
     * aynı Samsung TV ise kayıt taşınır ve sürüm bildirimi kayıtlı TV'ninki olarak yeniden işlenir (güncelleme önerilir).
     */
    fun reportedFromOther(context: Context, host: String, version: String) {
        val now = System.currentTimeMillis()
        val reporter = host.trim()
        val others = tracker.note(reporter, now)
        val saved = TvRelocation.savedTv()
        when (val first = precheck(saved, reporter, others)) {
            Precheck.Skip -> return
            is Precheck.Refuse -> {
                val refusal = first.refusal
                if (refusal !is Refusal.SavedNotSamsung) {
                    refused(context, refusal, saved?.host.orEmpty(), reporter)
                    return
                }
                // Kayıt Android TV, TV ise Samsung olabilir (#1862, CS-3C4DQ9: #1868'den önceki ağ araması Samsung'u Android TV
                // sayıyordu): koşullar tutarsa kayıt Samsung'a çevrilir, ardından Samsung kuralı işler.
                if (refusal.brand == TvBrand.ANDROID_TV && TvBrandRepair.worthChecking(saved, reporter)) {
                    if (!tracker.due(reporter, now)) return
                    Thread({
                        runCatching {
                            if (repair(context, saved!!, reporter, others) && follow(context, reporter)) TvAppUpdate.reported(context, version, host)
                        }.onFailure { error -> runCatching { TvRelocation.log(context).write("TV kaydı onarımı olmadı: ${error.message}") } }
                    }, "CouchSubsTvBrandRepair").apply { isDaemon = true }.start()
                    return
                }
                // Kayıtlı TV Samsung değil: yalnız bağlanan adres 8001'de Samsung ise yazılır (CS-WPZ6CY'de kayıt Android TV
                // görünüyordu, Samsung TV'nin yeni adresi hiç denenmedi ve günlükte iz kalmadı).
                if (!tracker.due(reporter, now)) return
                Thread({
                    runCatching {
                        if (identify(reporter)?.brand == TvBrand.SAMSUNG) refused(context, refusal, saved?.host.orEmpty(), reporter)
                    }
                }, "CouchSubsSamsungTvFollow").apply { isDaemon = true }.start()
                return
            }
            Precheck.Check -> if (!tracker.due(reporter, now)) return
        }
        Thread({
            runCatching {
                if (follow(context, reporter)) TvAppUpdate.reported(context, version, host)
            }.onFailure { error -> runCatching { TvRelocation.log(context).write("Samsung TV yeni adres denetimi olmadı: ${error.message}") } }
        }, "CouchSubsSamsungTvFollow").apply { isDaemon = true }.start()
    }

    /** "TV kaydı düzeltilmedi" satırlarının seyreltilmesi. */
    private val repairRefusals = TvBrandRepair.RefusalLog()

    /**
     * Bloklar. Android TV olarak kaydedilmiş Samsung TV (#1862, CS-3C4DQ9): koşullar tutarsa kayıt Samsung'a çevrilir ("TV kaydı
     * düzeltildi: Android TV → Samsung"), true döner; ardından [follow] kaydı bağlanan adrese taşır. Mac, iPhone ve Windows ile
     * aynı kural ([TvBrandRepair]).
     */
    internal fun repair(context: Context, saved: FoundTv, reporter: String, recentOthers: Set<String>): Boolean {
        val outcome = TvBrandRepair.examine(saved, reporter, recentOthers)
        val repaired = outcome.repaired ?: run {
            val why = outcome.refusal
            // Bağlanan Samsung değilse (Android TV'nin kendi uygulaması olabilir) satır yazılmaz.
            if (why != null && why != TvBrandRepair.Refusal.ReporterNotSamsung) {
                refused(context, Refusal.SavedNotSamsung(TvBrand.ANDROID_TV), saved.host, reporter)
                repairRefused(context, why, saved.host, reporter)
            }
            return false
        }
        val settings = Services.settings
        val current = settings.installedTv
        // Arada kayıt değiştiyse (eşleşme kaldırıldı, başka TV seçildi) eski kayıt onarılmaz.
        if (current == null || current.brand != TvBrand.ANDROID_TV || current.host != saved.host) {
            repairRefused(context, TvBrandRepair.Refusal.RecordChanged, saved.host, reporter)
            return false
        }
        TvRelocation.log(context).write(TvBrandRepair.repairedLine(saved.host))
        // Android TV'ye özgü ADB kapısı ve eski kimlik (DIAL UDN ya da Cast) bırakılır; Samsung kimliği 8001'den öğrenilir.
        settings.installedTv = current.copy(brand = TvBrand.SAMSUNG, port = 0, uuid = null, mac = null)
        if (settings.tvName == null || settings.tvName == "Android TV") settings.tvName = repaired.name
        TvAppUpdate.forget()
        return true
    }

    private fun repairRefused(context: Context, refusal: TvBrandRepair.Refusal, saved: String, reporter: String) {
        if (!repairRefusals.shouldWrite(reporter, refusal)) return
        TvRelocation.log(context).write(TvBrandRepair.refusedLine(refusal, saved, reporter))
    }

    /** Taşınmama nedeni günlüğe (aynı adres ve neden oturumda bir kez; Mac, iPhone, Windows ile aynı). */
    private fun refused(context: Context, refusal: Refusal, saved: String, reporter: String) {
        if (!refusals.shouldWrite(reporter, refusal)) return
        TvRelocation.log(context).write(refusedLine(refusal, saved, reporter))
    }

    /** Bloklar. Kayıt taşındıysa true; taşınmadıysa nedeni günlüğe yazılır. */
    internal fun follow(context: Context, reporter: String): Boolean {
        val saved = TvRelocation.savedTv() ?: return false
        val outcome = examine(saved, reporter, identify, search)
        val (moved, how) = outcome.moved ?: run {
            outcome.refusal?.let { refused(context, it, saved.host, reporter) }
            return false
        }
        // Arada kayıt değiştiyse (eşleşme kaldırıldı, başka TV seçildi) eski kayıt için taşınmaz.
        if (Services.settings.installedTv?.host != saved.host) {
            refused(context, Refusal.RecordChanged, saved.host, reporter)
            return false
        }
        TvRelocation.moveTo(moved, TvRelocation.log(context), TvRelocation.lgKeys(context), line = movedLine(saved.host, moved.host, how))
        return true
    }
}
