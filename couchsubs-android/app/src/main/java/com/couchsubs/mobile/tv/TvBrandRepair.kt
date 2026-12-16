// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import com.couchsubs.mobile.core.SubtitleServer
import com.couchsubs.mobile.core.TvAppPlatform

/**
 * Samsung TV'nin yanlışlıkla Android TV olarak kaydedilmiş kaydını onarma (#1862, CS-3C4DQ9; Mac/iPhone `TVBrandRepair`,
 * Windows `TvBrandRepair` ile aynı kural).
 *
 * #1868'den önce [TvDiscovery] Samsung Tizen TV'nin DIAL yanıtını Android TV sayıyordu; listeden seçilen Samsung TV "Android
 * TV" olarak kaydedildi. #1868 aramayı düzeltti ama eski yanlış kayıtlar kaldı: TV uygulaması (Samsung'da) yeni adresten
 * bağlandıkça "Samsung TV yeni adreste değil: kayıtlı TV Samsung değil (Android TV)" yazıldı, [SamsungTvFollow] hiç
 * çalışmadı, "TV uygulamasını güncelle" Android TV kurulumunu (5555) açtı, sdb/Host PC IP ve bekçi yanlış yoldan gitti.
 *
 * Kural: kayıtlı TV Android TV iken başka adresten TV uygulaması bağlanırsa kayıt Samsung'a çevrilir, şunların hepsi tutarsa:
 * bağlanan adres 8001'de Samsung TV olarak yanıt veriyor; bağlanan TV uygulaması kendini Tizen olarak bildiriyor
 * (`User-Agent`, [TvAppPlatform]); son dakikalarda kayıtsız başka adresten TV uygulaması bağlanmamış; kayıtlı adreste Android
 * TV yok (ADB 5555 bağlantı kabul etmiyor ve adres Android TV olarak tanınmıyor); ağda (bağlanan adres dışında) ADB'si açık
 * Android TV yok. Çevrilen kayıt kayıtlı adreste kalır, kimliği silinir (eski kimlik Samsung'un DIAL UDN'si ya da Cast
 * kimliğidir, 8001 kimliğiyle eşleşmez); ardından [SamsungTvFollow] kaydı bağlanan adrese taşır ve güncelleme önerisi işler.
 */
object TvBrandRepair {
    /** "TV kaydı düzeltildi: Android TV → Samsung (adres X)". */
    fun repairedLine(host: String) = "TV kaydı düzeltildi: Android TV → Samsung (adres $host)"

    /** Onarılmama nedeni (Mac/iPhone ve Windows ile aynı kodlar ve metinler). */
    sealed class Refusal(val code: String, val text: String) {
        /** Bağlanan adres 8001'de Samsung değil (günlüğe yazılmaz: Android TV'nin kendi uygulaması olabilir). */
        data object ReporterNotSamsung : Refusal("reporterNotSamsung", "bağlanan adres 8001'de Samsung TV olarak yanıt vermedi")
        data class NotTizen(val platform: TvAppPlatform?) :
            Refusal("notTizen", "bağlanan TV uygulaması kendini Samsung/Tizen olarak bildirmedi (${TvAppPlatform.label(platform)})")
        data class OtherAddresses(val hosts: List<String>) :
            Refusal("otherAddresses", "son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı (${hosts.joinToString(", ")})")
        data object AndroidTvAtSaved : Refusal("androidTVAtSaved", "kayıtlı adreste Android TV yanıt veriyor")
        data class AndroidTvOnNetwork(val host: String) : Refusal("androidTVOnNetwork", "ağda Android TV var ($host)")
        data object RecordChanged : Refusal("recordChanged", "denetim sürerken kayıtlı TV değişti")
    }

    /** "TV kaydı düzeltilmedi: <neden> (kayıt X, bağlanan Y)". */
    fun refusedLine(refusal: Refusal, saved: String, reporter: String) =
        "TV kaydı düzeltilmedi: ${refusal.text} (kayıt ${saved.ifEmpty { "-" }}, bağlanan $reporter)"

    /** Onarım sonucu: Samsung'a çevrilmiş kayıt ([repaired]) ya da neden ([refusal]). */
    data class Outcome(val repaired: FoundTv?, val refusal: Refusal?)

    /** Ağa çıkmadan önce: kayıtlı TV Android TV ve bağlanan adres kayıtlı adres değil. */
    fun worthChecking(saved: FoundTv?, reporter: String): Boolean {
        val from = reporter.trim()
        if (saved == null || saved.brand != TvBrand.ANDROID_TV || saved.host.isBlank() || from.isEmpty()) return false
        return !SubtitleServer.isFromSavedTv(from, saved.host)
    }

    /** Samsung'a çevrilmiş kayıt: kayıtlı adreste, ad korunur (varsayılan "Android TV" adı Samsung'un adıyla değişir), kimlik yok. */
    fun repaired(saved: FoundTv, reporterTv: FoundTv): FoundTv {
        val name = if (saved.name == "Android TV" || saved.name.isEmpty()) reporterTv.name.ifEmpty { "Samsung TV" } else saved.name
        return FoundTv(name, saved.host, TvBrand.SAMSUNG)
    }

    /** Ağ adımları (bloklar). [recentOthers]: son dakikalarda kayıtsız adreslerden bağlananlar (bağlanan dahil olabilir). */
    fun examine(saved: FoundTv, reporter: String, platform: TvAppPlatform?, recentOthers: Set<String>, adbOpen: (String) -> Boolean,
                identify: (String) -> FoundTv?, search: () -> List<FoundTv>): Outcome {
        val from = reporter.trim()
        val reporterTv = identify(from)?.takeIf { it.brand == TvBrand.SAMSUNG } ?: return Outcome(null, Refusal.ReporterNotSamsung)
        if (platform != TvAppPlatform.TIZEN) return Outcome(null, Refusal.NotTizen(platform))
        val others = (recentOthers - from).sorted()
        if (others.isNotEmpty()) return Outcome(null, Refusal.OtherAddresses(others))
        if (adbOpen(saved.host) || identify(saved.host)?.brand == TvBrand.ANDROID_TV) return Outcome(null, Refusal.AndroidTvAtSaved)
        // Yalnız ADB'si açık Android TV sayılır: ağdaki Chromecast ve DIAL yanıtı veren başka cihazlar Android TV görünebilir.
        search().firstOrNull { it.brand == TvBrand.ANDROID_TV && it.host != from && adbOpen(it.host) }
            ?.let { return Outcome(null, Refusal.AndroidTvOnNetwork(it.host)) }
        return Outcome(repaired(saved, reporterTv), null)
    }

    /** Testlerde ağa çıkılmaz. */
    @Volatile var adbOpen: (String) -> Boolean = { host -> AndroidTvFollow.adbOpen(host) }
    @Volatile var identify: (String) -> FoundTv? = { host -> runCatching { PairedTv.identify(host) }.getOrNull() }
    @Volatile var search: () -> List<FoundTv> = { runCatching { TvDiscovery.search() }.getOrDefault(emptyList()) }

    /** Gerçek ağ adımlarıyla [examine] (bağlanan TV uygulamasının sistemi sunucunun kaydından). */
    fun examine(saved: FoundTv, reporter: String, recentOthers: Set<String>): Outcome =
        examine(saved, reporter, TvAppPlatform.platformOf(reporter), recentOthers, adbOpen, identify, search)

    /** Onarılmama satırlarının seyreltilmesi: aynı adres ve aynı neden oturumda bir kez. */
    class RefusalLog {
        private val written = mutableSetOf<String>()

        @Synchronized fun shouldWrite(reporter: String, refusal: Refusal): Boolean = written.add("${reporter.trim()}|${refusal.code}")
    }
}
