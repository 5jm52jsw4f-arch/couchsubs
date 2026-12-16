// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// TV uygulamasının çalıştığı TV sistemi; altyazı akışına (`/events`) bağlanan isteğin `User-Agent` başlığından okunur. Her TV
/// uygulaması sürümü (eskiler de) bu başlığı gönderir: Tizen "(SMART-TV; Linux; Tizen 4.0)", webOS "(Web0S; Linux/SmartTV)",
/// Android TV WebView "(Linux; Android 11; …)". Windows ve Android'de aynı kural (`TvAppPlatform`).
public enum TVAppPlatform: String, Sendable, CaseIterable {
    case tizen
    case webOS = "webos"
    case android

    /// Başlıktan TV sistemi; tanınmazsa nil.
    public static func of(userAgent: String?) -> TVAppPlatform? {
        guard let agent = userAgent?.lowercased(), !agent.isEmpty else { return nil }
        if agent.contains("tizen") { return .tizen }
        if agent.contains("web0s") || agent.contains("webos") || agent.contains("netcast") { return .webOS }
        if agent.contains("android") { return .android }
        return nil
    }

    /// Günlükte görünen ad.
    public var label: String {
        switch self {
        case .tizen: "Samsung/Tizen"
        case .webOS: "LG/webOS"
        case .android: "Android TV"
        }
    }

    /// Altyazı akışına bağlanan TV uygulamalarının adrese göre sistemi (sunucu yazar, kayıt onarımı okur).
    public final class Registry: @unchecked Sendable {
        public static let shared = Registry()
        private let lock = NSLock()
        private var platforms: [String: TVAppPlatform] = [:]

        public init() {}

        /// Bu adresten bağlanan TV uygulamasının başlığı. Tanınmayan başlık eski bilgiyi siler.
        public func record(host: String, userAgent: String?) {
            let host = host.trimmingCharacters(in: .whitespaces)
            guard !host.isEmpty else { return }
            lock.withLock { platforms[host] = TVAppPlatform.of(userAgent: userAgent) }
        }

        public func platform(of host: String) -> TVAppPlatform? {
            lock.withLock { platforms[host.trimmingCharacters(in: .whitespaces)] }
        }
    }
}

/// Samsung TV'nin yanlışlıkla Android TV olarak kaydedilmiş kaydını onarma (#1862, CS-3C4DQ9; Windows `TvBrandRepair`,
/// Android `TvBrandRepair` ile aynı kural).
///
/// #1868'den önce Android'deki ağ araması Samsung Tizen TV'nin DIAL yanıtını Android TV sayıyordu; listeden seçilen Samsung TV
/// "Android TV" olarak kaydedildi. #1868 aramayı düzeltti ama eski yanlış kayıtlar kaldı: TV uygulaması (Samsung'da) yeni
/// adresten bağlandıkça "Samsung TV yeni adreste değil: kayıtlı TV Samsung değil (Android TV)" yazıldı, `SamsungTVFollow`
/// hiç çalışmadı, "TV uygulamasını güncelle" Android TV kurulumunu (5555) açtı, sdb/Host PC IP ve bekçi yanlış yoldan gitti.
///
/// Kural: kayıtlı TV Android TV iken başka adresten TV uygulaması bağlanırsa kayıt Samsung'a çevrilir, şunların hepsi
/// tutarsa: bağlanan adres 8001'de Samsung TV olarak yanıt veriyor; bağlanan TV uygulaması kendini Tizen olarak bildiriyor
/// (`User-Agent`); son dakikalarda kayıtsız başka adresten TV uygulaması bağlanmamış; kayıtlı adreste Android TV yok (ADB 5555
/// bağlantı kabul etmiyor ve adres Android TV olarak tanınmıyor); ağda (bağlanan adres dışında) ADB'si açık Android TV yok. Çevrilen kayıt
/// kayıtlı adreste kalır, kimliği silinir (eski kimlik Samsung'un DIAL UDN'si ya da Cast kimliğidir, 8001 kimliğiyle
/// eşleşmez); ardından `SamsungTVFollow` kaydı bağlanan adrese taşır ve güncelleme önerisi normal işler.
public enum TVBrandRepair {
    /// "TV kaydı düzeltildi: Android TV → Samsung (adres X)".
    public static func repairedLine(host: String) -> String {
        "TV kaydı düzeltildi: Android TV → Samsung (adres \(host))"
    }

    /// Onarılmama nedeni.
    public enum Refusal: Equatable, Sendable {
        /// Bağlanan adres 8001'de Samsung olarak yanıt vermedi (günlüğe yazılmaz: Android TV'nin kendi uygulaması olabilir).
        case reporterNotSamsung
        /// Bağlanan TV uygulaması kendini Tizen olarak bildirmedi (sistemi; bilinmiyorsa nil).
        case notTizen(TVAppPlatform?)
        /// Son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı.
        case otherAddresses([String])
        /// Kayıtlı adreste Android TV yanıt veriyor (ADB 5555 açık ya da Android TV olarak tanınıyor).
        case androidTVAtSaved
        /// Ağda (bağlanan adres dışında) ADB'si açık Android TV var.
        case androidTVOnNetwork(String)
        /// Denetim sürerken kayıtlı TV değişti.
        case recordChanged

        public var code: String {
            switch self {
            case .reporterNotSamsung: "reporterNotSamsung"
            case .notTizen: "notTizen"
            case .otherAddresses: "otherAddresses"
            case .androidTVAtSaved: "androidTVAtSaved"
            case .androidTVOnNetwork: "androidTVOnNetwork"
            case .recordChanged: "recordChanged"
            }
        }

        public var text: String {
            switch self {
            case .reporterNotSamsung: "bağlanan adres 8001'de Samsung TV olarak yanıt vermedi"
            case .notTizen(let platform): "bağlanan TV uygulaması kendini Samsung/Tizen olarak bildirmedi (\(platform?.label ?? "bilinmiyor"))"
            case .otherAddresses(let hosts): "son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı (\(hosts.joined(separator: ", ")))"
            case .androidTVAtSaved: "kayıtlı adreste Android TV yanıt veriyor"
            case .androidTVOnNetwork(let host): "ağda Android TV var (\(host))"
            case .recordChanged: "denetim sürerken kayıtlı TV değişti"
            }
        }
    }

    /// "TV kaydı düzeltilmedi: <neden> (kayıt X, bağlanan Y)".
    public static func refusedLine(_ refusal: Refusal, saved: String, reporter: String) -> String {
        "TV kaydı düzeltilmedi: \(refusal.text) (kayıt \(saved.isEmpty ? "-" : saved), bağlanan \(reporter))"
    }

    public enum Outcome: Equatable, Sendable {
        case repaired(LGTV)
        case refused(Refusal)

        public var repaired: LGTV? {
            if case .repaired(let tv) = self { return tv }
            return nil
        }
    }

    /// Ağa çıkmadan önce: kayıtlı TV Android TV ve bağlanan adres kayıtlı adres değil.
    public static func worthChecking(saved: LGTV?, reporter: String) -> Bool {
        let reporter = reporter.trimmingCharacters(in: .whitespaces)
        guard let saved, saved.brand == .androidTV, !saved.host.isEmpty, !reporter.isEmpty else { return false }
        return !SubtitleServer.isFromSavedTV(reporter: reporter, saved: saved.host)
    }

    /// Samsung'a çevrilmiş kayıt: kayıtlı adreste, kayıttaki ad korunur (varsayılan "Android TV" adı Samsung'un adıyla
    /// değişir), kimlik yok.
    public static func repaired(saved: LGTV, reporterTV: LGTV) -> LGTV {
        let name = saved.name == "Android TV" || saved.name.isEmpty
            ? (reporterTV.name.isEmpty ? "Samsung TV" : reporterTV.name) : saved.name
        return LGTV(name: name, host: saved.host, brand: .samsung)
    }

    /// Ağ adımları. `platform`: bağlanan TV uygulamasının bildirdiği sistem; `recentOthers`: son dakikalarda kayıtsız
    /// adreslerden bağlananlar (bağlanan dahil olabilir).
    public static func examine(saved: LGTV, reporter: String, platform: TVAppPlatform?, recentOthers: Set<String>,
                               adbOpen: @Sendable (String) async -> Bool,
                               identify: @Sendable (String) async -> LGTV?,
                               search: @Sendable () async -> [LGTV]) async -> Outcome {
        let reporter = reporter.trimmingCharacters(in: .whitespaces)
        guard let reporterTV = await identify(reporter), reporterTV.brand == .samsung else { return .refused(.reporterNotSamsung) }
        guard platform == .tizen else { return .refused(.notTizen(platform)) }
        let others = recentOthers.subtracting([reporter])
        guard others.isEmpty else { return .refused(.otherAddresses(others.sorted())) }
        if await adbOpen(saved.host) { return .refused(.androidTVAtSaved) }
        if await identify(saved.host)?.brand == .androidTV { return .refused(.androidTVAtSaved) }
        // Yalnız ADB'si açık Android TV sayılır: ağdaki Chromecast ve DIAL yanıtı veren başka cihazlar Android TV görünebilir.
        for other in await search() where other.brand == .androidTV && other.host != reporter {
            if await adbOpen(other.host) { return .refused(.androidTVOnNetwork(other.host)) }
        }
        return .repaired(repaired(saved: saved, reporterTV: reporterTV))
    }

    /// Gerçek ağ adımlarıyla `examine` (bağlanan adres 8001, kayıtlı adreste ADB ve Android TV tanıması, Android TV araması).
    public static func examine(saved: LGTV, reporter: String, recentOthers: Set<String>) async -> Outcome {
        await examine(saved: saved, reporter: reporter,
                      platform: TVAppPlatform.Registry.shared.platform(of: reporter), recentOthers: recentOthers,
                      adbOpen: { await DevModeInstaller.isPortOpen(host: $0, port: AndroidTVFollow.adbPort, timeout: .milliseconds(1500)) },
                      identify: { host in
                          if let samsung = await SamsungDiscovery.tv(at: host) { return samsung }
                          return await AndroidTVDiscovery.identify(host: host)
                      },
                      search: { await AndroidTVDiscovery.search() })
    }

    /// Onarılmama satırlarının seyreltilmesi: aynı adres ve aynı neden oturumda bir kez.
    public final class RefusalLog: @unchecked Sendable {
        private let lock = NSLock()
        private var written = Set<String>()

        public init() {}

        public func shouldWrite(reporter: String, refusal: Refusal) -> Bool {
            lock.withLock { written.insert("\(reporter.trimmingCharacters(in: .whitespaces))|\(refusal.code)").inserted }
        }
    }
}
