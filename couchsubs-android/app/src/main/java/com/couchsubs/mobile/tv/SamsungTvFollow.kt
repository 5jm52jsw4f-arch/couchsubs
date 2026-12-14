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
     * Ağa çıkmadan önceki ön koşul: kayıtlı TV Samsung, bağlanan adres kayıtlı adres değil ve son dakikalarda kayıtsız
     * başka bir adresten TV uygulaması bağlanmamış.
     */
    fun worthChecking(saved: FoundTv?, reporter: String, recentOthers: Set<String>): Boolean {
        val from = reporter.trim()
        if (saved == null || saved.brand != TvBrand.SAMSUNG || saved.host.isBlank() || from.isEmpty()) return false
        if (SubtitleServer.isFromSavedTv(from, saved.host)) return false
        return (recentOthers - from).isEmpty()
    }

    /**
     * Bağlanan adresteki cihaz kayıtlı Samsung TV mi. [reporterTv]: o adresin 8001 tanıması (Samsung değilse null ya da başka
     * marka). [found]: ağdaki TV'ler (kimlikle karar verilemezse gerekir; null: aranmadı). Taşınacak kayıt (kayıttaki ad
     * korunur, kimlik tamamlanır) ve nasıl tanındığı; emin olunamazsa null.
     */
    fun verdict(saved: FoundTv, reporter: String, reporterTv: FoundTv?, found: List<FoundTv>?): Pair<FoundTv, TvIdentity.Match>? {
        if (reporterTv == null || reporterTv.brand != TvBrand.SAMSUNG || reporterTv.host != reporter) return null
        val moved = TvIdentity.identified(saved.copy(host = reporter), reporterTv)
        TvIdentity.sameDevice(saved, reporterTv)?.let { same ->
            if (!same) return null
            val byUuid = TvIdentity.normalizedUuid(saved.uuid) != null && TvIdentity.normalizedUuid(reporterTv.uuid) != null
            return moved to if (byUuid) TvIdentity.Match.UUID else TvIdentity.Match.MAC
        }
        // Kimlikle karar verilemiyor: ağda başka Samsung TV varsa hangisi olduğu bilinemez. Kayıtlı adres sayılmaz: orada
        // kayıtlı TV'nin olmadığı [find] içinde denetlendi.
        found ?: return null
        if (found.any { it.brand == TvBrand.SAMSUNG && it.host != reporter && it.host != saved.host }) return null
        return moved to TvIdentity.Match.ONLY_ONE
    }

    /** Kayıtlı adreste kayıtlı TV hâlâ var mı: orada Samsung yanıt veriyor ve kimliği aynı ya da bilinmiyor. */
    fun stillAtSavedAddress(saved: FoundTv, here: FoundTv?): Boolean =
        here != null && here.brand == TvBrand.SAMSUNG && here.host == saved.host && (TvIdentity.sameDevice(saved, here) ?: true)

    /**
     * Ağ adımları (bloklar): kayıtlı adreste kayıtlı TV hâlâ yanıt veriyorsa bir şey yapılmaz; bağlanan adres 8001'de
     * tanınır, kimlik yetmezse ağ aranır.
     */
    fun find(saved: FoundTv, reporter: String, identify: (String) -> FoundTv?, search: () -> List<FoundTv>): Pair<FoundTv, TvIdentity.Match>? {
        if (stillAtSavedAddress(saved, identify(saved.host))) return null
        val reporterTv = identify(reporter)?.takeIf { it.brand == TvBrand.SAMSUNG } ?: return null
        if (TvIdentity.hasIdentity(saved) && TvIdentity.hasIdentity(reporterTv)) return verdict(saved, reporter, reporterTv, null)
        return verdict(saved, reporter, reporterTv, search())
    }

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
        val others = tracker.note(host.trim(), now)
        if (!worthChecking(TvRelocation.savedTv(), host, others) || !tracker.due(host.trim(), now)) return
        Thread({
            runCatching {
                if (follow(context, host.trim())) TvAppUpdate.reported(context, version, host)
            }
        }, "CouchSubsSamsungTvFollow").apply { isDaemon = true }.start()
    }

    /** Bloklar. Kayıt taşındıysa true. */
    internal fun follow(context: Context, reporter: String): Boolean {
        val saved = TvRelocation.savedTv() ?: return false
        val (moved, how) = find(saved, reporter, identify, search) ?: return false
        // Arada kayıt değiştiyse (eşleşme kaldırıldı, başka TV seçildi) eski kayıt için taşınmaz.
        if (Services.settings.installedTv?.host != saved.host) return false
        TvRelocation.moveTo(moved, TvRelocation.log(context), TvRelocation.lgKeys(context), line = movedLine(saved.host, moved.host, how))
        return true
    }
}
