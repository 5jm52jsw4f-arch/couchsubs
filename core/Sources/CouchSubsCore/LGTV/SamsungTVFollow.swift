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

    /// Taşımanın yapılmama nedeni (CS-WPZ6CY: taşıma olmayınca günlükte hiçbir satır yoktu, neden görünmüyordu). Günlüğe
    /// `refusedLine` ile yazılır; Windows ve Android'de aynı kodlar ve metinler.
    public enum Refusal: Equatable, Sendable {
        /// Kayıtlı TV Samsung değil (bağlanan adres 8001'de Samsung olarak yanıt verdiyse yazılır).
        case savedNotSamsung(TVBrand)
        /// Son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı (iki TV olabilir).
        case otherAddresses([String])
        /// Kayıtlı adreste kayıtlı Samsung TV hâlâ yanıt veriyor.
        case stillAtSaved
        /// Bağlanan adres 8001'de Samsung TV olarak yanıt vermedi.
        case reporterNotSamsung
        /// Kimlik (UUID ya da MAC) iki tarafta biliniyor ve farklı.
        case identityMismatch
        /// Kimlikle karar verilemedi ve ağda başka Samsung TV var.
        case otherSamsung(String)
        /// Denetim sürerken kayıtlı TV değişti.
        case recordChanged

        /// Seyreltme anahtarı (aynı adres ve aynı neden oturumda bir kez yazılır).
        public var code: String {
            switch self {
            case .savedNotSamsung: "savedNotSamsung"
            case .otherAddresses: "otherAddresses"
            case .stillAtSaved: "stillAtSaved"
            case .reporterNotSamsung: "reporterNotSamsung"
            case .identityMismatch: "identityMismatch"
            case .otherSamsung: "otherSamsung"
            case .recordChanged: "recordChanged"
            }
        }

        public var text: String {
            switch self {
            case .savedNotSamsung(let brand): "kayıtlı TV Samsung değil (\(SamsungTVFollow.brandName(brand)))"
            case .otherAddresses(let hosts): "son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı (\(hosts.joined(separator: ", ")))"
            case .stillAtSaved: "kayıtlı adreste Samsung TV hâlâ yanıt veriyor"
            case .reporterNotSamsung: "bağlanan adres 8001'de Samsung TV olarak yanıt vermedi"
            case .identityMismatch: "kimlik eşleşmedi (UUID/MAC farklı)"
            case .otherSamsung(let host): "kimlik yok ve ağda başka Samsung TV var (\(host))"
            case .recordChanged: "denetim sürerken kayıtlı TV değişti"
            }
        }
    }

    /// Denetimin sonucu: kayıt taşınacak ya da taşınmayacak (nedeniyle).
    public enum Outcome: Equatable, Sendable {
        case moved(LGTV, TVIdentity.Match)
        case refused(Refusal)

        /// Taşınacak kayıt; taşınmayacaksa nil.
        public var moved: (LGTV, TVIdentity.Match)? {
            if case .moved(let tv, let how) = self { return (tv, how) }
            return nil
        }
    }

    /// Ağa çıkmadan önceki karar: bakılmaz (TV yok, adres boş, bağlanan kayıtlı TV), bakılır ya da nedeniyle taşınmaz.
    public enum Precheck: Equatable, Sendable {
        case skip
        case check
        case refuse(Refusal)
    }

    static func brandName(_ brand: TVBrand) -> String {
        switch brand {
        case .samsung: "Samsung"
        case .lg: "LG"
        case .androidTV: "Android TV"
        }
    }

    /// "Samsung TV yeni adreste değil: <neden> (kayıt X, bağlanan Y)".
    public static func refusedLine(_ refusal: Refusal, saved: String, reporter: String) -> String {
        "Samsung TV yeni adreste değil: \(refusal.text) (kayıt \(saved.isEmpty ? "-" : saved), bağlanan \(reporter))"
    }

    /// Ağa çıkmadan önceki ön koşul. Kayıtlı TV Samsung değilse `.refuse(.savedNotSamsung)` döner: bu neden yalnız bağlanan
    /// adres 8001'de Samsung olarak yanıt verirse yazılır (LG ya da Android TV'nin kendi uygulaması bağlandıysa sessiz).
    public static func precheck(saved: LGTV?, reporter: String, recentOthers: Set<String>) -> Precheck {
        let reporter = reporter.trimmingCharacters(in: .whitespaces)
        guard let saved, !saved.host.isEmpty, !reporter.isEmpty,
              !SubtitleServer.isFromSavedTV(reporter: reporter, saved: saved.host) else { return .skip }
        guard saved.brand == .samsung else { return .refuse(.savedNotSamsung(saved.brand)) }
        let others = recentOthers.subtracting([reporter])
        return others.isEmpty ? .check : .refuse(.otherAddresses(others.sorted()))
    }

    /// Ağa çıkmadan önceki ön koşul: kayıtlı TV Samsung, bağlanan adres kayıtlı adres değil ve son dakikalarda kayıtsız
    /// başka bir adresten TV uygulaması bağlanmamış.
    public static func worthChecking(saved: LGTV?, reporter: String, recentOthers: Set<String>) -> Bool {
        precheck(saved: saved, reporter: reporter, recentOthers: recentOthers) == .check
    }

    /// Taşınmama satırlarının seyreltilmesi: aynı adres ve aynı neden oturumda (süreç boyunca) bir kez yazılır.
    public final class RefusalLog: @unchecked Sendable {
        private let lock = NSLock()
        private var written = Set<String>()

        public init() {}

        /// Bu adres ve neden için satır daha önce yazılmadıysa true (ve yazılmış sayılır).
        public func shouldWrite(reporter: String, refusal: Refusal) -> Bool {
            lock.withLock { written.insert("\(reporter.trimmingCharacters(in: .whitespaces))|\(refusal.code)").inserted }
        }
    }

    /// Bağlanan adresteki cihaz kayıtlı Samsung TV mi. `reporterTV`: o adresin 8001 tanıması (Samsung değilse nil ya da başka
    /// marka). `found`: ağdaki TV'ler (kimlikle karar verilemezse gerekir; nil: aranmadı). Taşınacak kayıt (kayıttaki ad
    /// korunur, kimlik tamamlanır) ve nasıl tanındığı; emin olunamazsa nil.
    public static func verdict(saved: LGTV, reporter: String, reporterTV: LGTV?, found: [LGTV]?) -> (LGTV, TVIdentity.Match)? {
        decide(saved: saved, reporter: reporter, reporterTV: reporterTV, found: found).moved
    }

    /// `verdict` ile aynı karar, taşınmazsa nedeniyle.
    public static func decide(saved: LGTV, reporter: String, reporterTV: LGTV?, found: [LGTV]?) -> Outcome {
        guard let reporterTV, reporterTV.brand == .samsung, reporterTV.host == reporter else { return .refused(.reporterNotSamsung) }
        let moved = saved.withHost(reporter).identified(from: reporterTV)
        if let same = TVIdentity.sameDevice(saved, reporterTV) {
            guard same else { return .refused(.identityMismatch) }
            return .moved(moved, saved.uuid != nil && reporterTV.uuid != nil ? .uuid : .mac)
        }
        // Kimlikle karar verilemiyor: ağda başka Samsung TV varsa hangisi olduğu bilinemez. Kayıtlı adres sayılmaz: orada
        // kayıtlı TV'nin olmadığı `find` içinde denetlendi.
        guard let found else { return .refused(.otherSamsung("-")) }
        if let other = found.first(where: { $0.brand == .samsung && $0.host != reporter && $0.host != saved.host }) {
            return .refused(.otherSamsung(other.host))
        }
        return .moved(moved, .onlyOne)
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
        await examine(saved: saved, reporter: reporter, identify: identify, search: search).moved
    }

    /// `find` ile aynı ağ adımları; taşınmazsa nedeniyle (günlük satırı için).
    public static func examine(saved: LGTV, reporter: String,
                               identify: @Sendable (String) async -> LGTV?,
                               search: @Sendable () async -> [LGTV]) async -> Outcome {
        guard !stillAtSavedAddress(saved: saved, here: await identify(saved.host)) else { return .refused(.stillAtSaved) }
        guard let reporterTV = await identify(reporter), reporterTV.brand == .samsung else { return .refused(.reporterNotSamsung) }
        if saved.hasIdentity, reporterTV.hasIdentity { return decide(saved: saved, reporter: reporter, reporterTV: reporterTV, found: nil) }
        return decide(saved: saved, reporter: reporter, reporterTV: reporterTV, found: await search())
    }

    /// Gerçek ağ adımlarıyla `find` (8001 `/api/v2/` ve Samsung araması).
    public static func find(saved: LGTV, reporter: String) async -> (LGTV, TVIdentity.Match)? {
        await examine(saved: saved, reporter: reporter).moved
    }

    /// Gerçek ağ adımlarıyla `examine`.
    public static func examine(saved: LGTV, reporter: String) async -> Outcome {
        await examine(saved: saved, reporter: reporter,
                      identify: { await SamsungDiscovery.tv(at: $0) },
                      search: { await SamsungDiscovery.search() })
    }

    /// Kayıtlı TV Samsung değilken bağlanan adres 8001'de Samsung olarak yanıt veriyor mu (yalnız günlük satırı için).
    public static func reporterIsSamsung(_ reporter: String) async -> Bool {
        await SamsungDiscovery.tv(at: reporter)?.brand == .samsung
    }
}
