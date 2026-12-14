// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Samsung TV'nin adresi değişince altyazı akışına bağlanan TV uygulamasından yeni adresi öğrenme (#1862; Windows
/// `SamsungTvFollow`, Android `SamsungTvFollow` ile aynı kural; Android TV karşılığı `AndroidTVFollow`, #1795).
///
/// CS-KR3ECF (Android, Samsung Tizen 4.0): modem TV'ye her gün yeni adres veriyordu (.194 → .143 → .157 → … → .172). TV
/// uygulaması her gün yeni adresten altyazı akışına bağlandı, telefon her seferinde "kayıtlı TV'den değil, başka TV'den
/// bağlandı; güncelleme önerilmiyor" yazdı; ağ aramasıyla yeniden bulma (#1540) bu TV'yi bulamadığı için kayıt eski adreste
/// kaldı, TV uygulaması 3 hafta 0.9.88'de kaldı ve güncelleme hiç önerilmedi.
///
/// Kural: kayıtlı TV Samsung iken başka adresten TV uygulaması bağlanırsa, kayıtlı adreste kayıtlı TV artık yoksa (8001'de
/// Samsung yanıtı yok ya da başka bir Samsung'un kimliği var) ve bağlanan adres 8001'de Samsung TV olarak tanınırsa kayıt o
/// adrese taşınır. Kimlik (Samsung `id` ya da `wifiMac`) iki tarafta da biliniyorsa eşleşmesi gerekir; bilinmiyorsa ağda
/// (kayıtlı adres dışında) başka Samsung TV olmamalıdır. Son dakikalarda kayıtsız iki farklı adresten TV uygulaması
/// bağlandıysa (iki TV) değiştirilmez. Taşıma eşli TV kaydını değiştirir: sdb ile açma ve güncelleme önerisi yeni adresi
/// kullanır; TV'deki Host PC IP (#1686) telefonun adresidir, buna dokunulmaz.
public enum SamsungTVFollow {
    /// Kayıtsız adreslerin izi Android TV'deki ile aynı (10 dk pencere, aynı adrese dakikada en çok bir bakış).
    public typealias Tracker = AndroidTVFollow.Tracker

    /// "Samsung TV yeni adreste: eski → yeni (UUID ile)".
    public static func movedLine(from old: String, to new: String, how: TVIdentity.Match) -> String {
        "Samsung TV yeni adreste: \(old) → \(new) (\(how.rawValue))"
    }

    /// Ağa çıkmadan önceki ön koşul: kayıtlı TV Samsung, bağlanan adres kayıtlı adres değil ve son dakikalarda kayıtsız
    /// başka bir adresten TV uygulaması bağlanmamış.
    public static func worthChecking(saved: LGTV?, reporter: String, recentOthers: Set<String>) -> Bool {
        let reporter = reporter.trimmingCharacters(in: .whitespaces)
        guard let saved, saved.brand == .samsung, !saved.host.isEmpty, !reporter.isEmpty,
              !SubtitleServer.isFromSavedTV(reporter: reporter, saved: saved.host) else { return false }
        return recentOthers.subtracting([reporter]).isEmpty
    }

    /// Bağlanan adresteki cihaz kayıtlı Samsung TV mi. `reporterTV`: o adresin 8001 tanıması (Samsung değilse nil ya da başka
    /// marka). `found`: ağdaki TV'ler (kimlikle karar verilemezse gerekir; nil: aranmadı). Taşınacak kayıt (kayıttaki ad
    /// korunur, kimlik tamamlanır) ve nasıl tanındığı; emin olunamazsa nil.
    public static func verdict(saved: LGTV, reporter: String, reporterTV: LGTV?, found: [LGTV]?) -> (LGTV, TVIdentity.Match)? {
        guard let reporterTV, reporterTV.brand == .samsung, reporterTV.host == reporter else { return nil }
        let moved = saved.withHost(reporter).identified(from: reporterTV)
        if let same = TVIdentity.sameDevice(saved, reporterTV) {
            guard same else { return nil }
            return (moved, saved.uuid != nil && reporterTV.uuid != nil ? .uuid : .mac)
        }
        // Kimlikle karar verilemiyor: ağda başka Samsung TV varsa hangisi olduğu bilinemez. Kayıtlı adres sayılmaz: orada
        // kayıtlı TV'nin olmadığı `find` içinde denetlendi.
        guard let found else { return nil }
        guard !found.contains(where: { $0.brand == .samsung && $0.host != reporter && $0.host != saved.host }) else { return nil }
        return (moved, .onlyOne)
    }

    /// Kayıtlı adreste kayıtlı TV hâlâ var mı: orada Samsung yanıt veriyor ve kimliği aynı ya da bilinmiyor.
    static func stillAtSavedAddress(saved: LGTV, here: LGTV?) -> Bool {
        guard let here, here.brand == .samsung, here.host == saved.host else { return false }
        return TVIdentity.sameDevice(saved, here) ?? true
    }

    /// Ağ adımları: kayıtlı adreste kayıtlı TV hâlâ yanıt veriyorsa bir şey yapılmaz; bağlanan adres 8001'de tanınır, kimlik
    /// yetmezse ağ aranır.
    public static func find(saved: LGTV, reporter: String,
                            identify: @Sendable (String) async -> LGTV?,
                            search: @Sendable () async -> [LGTV]) async -> (LGTV, TVIdentity.Match)? {
        guard !stillAtSavedAddress(saved: saved, here: await identify(saved.host)) else { return nil }
        guard let reporterTV = await identify(reporter), reporterTV.brand == .samsung else { return nil }
        if saved.hasIdentity, reporterTV.hasIdentity { return verdict(saved: saved, reporter: reporter, reporterTV: reporterTV, found: nil) }
        return verdict(saved: saved, reporter: reporter, reporterTV: reporterTV, found: await search())
    }

    /// Gerçek ağ adımlarıyla `find` (8001 `/api/v2/` ve Samsung araması).
    public static func find(saved: LGTV, reporter: String) async -> (LGTV, TVIdentity.Match)? {
        await find(saved: saved, reporter: reporter,
                   identify: { await SamsungDiscovery.tv(at: $0) },
                   search: { await SamsungDiscovery.search() })
    }
}
