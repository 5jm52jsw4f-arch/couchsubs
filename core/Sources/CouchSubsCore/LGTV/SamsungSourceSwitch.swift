// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Samsung TV, CouchSubs TV uygulamasını açılır açılmaz kendi konsol girişine geçip arka plana atıyor mu (Anynet+ /
/// HDMI-CEC ya da Otomatik Kaynak Değiştirme).
///
/// CS-NP2RR2 (iPhone 1.0.29, Samsung Tizen 3.0 2017, TV 0.9.146): TV uygulaması PS5'in HDMI girişini açıyor, ~1,8 sn
/// sonra TV kendisi PS5 girişine geçiyor ve uygulama arka plana düşüyordu. TV uygulamasının olay satırlarında hep aynı
/// sıra vardı: "hdmi open 1 (start)" → "hdmi open 2 (input changed)" → "link drop (app hidden; open 2s, …)". Telefon
/// uygulamayı her seferinde yeniden açıyor, döngü dakikalarca sürüyordu; ana ekran nedeni söylemiyordu.
///
/// Uygulama açıldıktan en çok `shortOpen` sn sonra arka plana düşmesi `window` içinde `needed` kez olursa döngü sayılır:
/// ana ekran Anynet+'ı kapatmayı söyler, günlüğe bir satır düşer ve bekçi TV uygulamasını son kısa düşüşten sonra
/// `reopenEvery` boyunca açmaz (`holdsOpen`; sürekli yeniden açmak yerine 5 dk'da bir dener). Uzun açık kalıp düşen
/// uygulama ("open 40s") döngüyü bitirir; "Otomatik açmayı dene" sıfırlar. Windows (`SamsungSourceSwitch`) ve Android
/// (`SamsungSourceSwitch`) aynı; ortak deneme dosyası Fixtures/source-switch-loop.json.
public final class SamsungSourceSwitch: @unchecked Sendable {
    /// Uygulama en çok bu kadar saniye açık kalıp arka plana düştüyse kısa düşüş sayılır.
    public static let shortOpen = 3
    /// Kısa düşüşlerin sayıldığı pencere (saniye).
    public static let window: TimeInterval = 120
    /// Pencerede bu kadar kısa düşüş döngü sayılır.
    public static let needed = 2
    /// TV aynı düşüşü yeniden bağlanınca bir daha bildirebilir ("(11 sn önce)"); bu kadar yakın iki düşüş tek sayılır.
    public static let duplicate: TimeInterval = 6
    /// Son kısa düşüşten sonra bekçi TV uygulamasını bu kadar saniye açmaz.
    public static let reopenEvery: TimeInterval = 300

    private let lock = NSLock()
    private var drops: [TimeInterval] = []
    private var lastShort: TimeInterval?
    private var looping = false

    public init() {}

    /// Olay satırındaki "link drop (app hidden; open Ns, …)" için N (uygulamanın arka plana düşmeden önce kaç saniye açık
    /// kaldığı); başka olaylarda ve açılış anı bilinmiyorsa ("open -") nil.
    public static func hiddenAfter(_ event: String) -> Int? {
        let prefix = "link drop (app hidden; open "
        guard event.hasPrefix(prefix) else { return nil }
        let digits = event.dropFirst(prefix.count).prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count <= 6,
              event.dropFirst(prefix.count + digits.count).hasPrefix("s") else { return nil }
        return Int(digits)
    }

    /// TV'nin olay satırı (`GET /tvlog`, `m` ve `a` = kaç sn önce). Döngü bu satırla başladıysa true (bir kez).
    /// `now`: saniye (duvar saati).
    @discardableResult
    public func note(event: String, age: String?, now: TimeInterval) -> Bool {
        guard let open = Self.hiddenAfter(event) else { return false }
        var at = now
        if let age, !age.isEmpty, age.count <= 6, age.allSatisfy({ $0.isASCII && $0.isNumber }), let seconds = Int(age) {
            at = now - TimeInterval(seconds)
        }
        return lock.withLock {
            guard open <= Self.shortOpen else {
                // Uygulama uzun açık kaldı: TV kendiliğinden kaynağa geçmiyor (ya da kullanıcı çıktı).
                drops.removeAll()
                lastShort = nil
                looping = false
                return false
            }
            drops.removeAll { at - $0 > Self.window || $0 - at > Self.window }
            if drops.contains(where: { abs($0 - at) < Self.duplicate }) { return false }
            drops.append(at)
            lastShort = max(lastShort ?? at, at)
            guard !looping, drops.count >= Self.needed else { return false }
            looping = true
            return true
        }
    }

    /// Döngü tanındı ("Otomatik açmayı dene" ya da uzun açık kalan uygulama bitirene dek).
    public var isLooping: Bool { lock.withLock { looping } }

    /// Kısa düşüş sayısı (pencere içinde; günlük satırı için).
    public var count: Int { lock.withLock { drops.count } }

    /// Bekçi TV uygulamasını şimdi açmasın mı: döngü tanındı ve son kısa düşüşün üstünden `reopenEvery` geçmedi.
    public func holdsOpen(now: TimeInterval) -> Bool {
        lock.withLock {
            guard looping, let lastShort else { return false }
            return now - lastShort < Self.reopenEvery
        }
    }

    /// "Otomatik açmayı dene": döngü unutulur, bekçi hemen açar.
    public func reset() {
        lock.withLock {
            drops.removeAll()
            lastShort = nil
            looping = false
        }
    }

    /// subtitles.log satırı (döngü tanınınca bir kez).
    public static func logLine(count: Int) -> String {
        "Samsung: TV uygulaması açıldıktan en çok \(shortOpen) sn sonra arka plana düştü (\(Int(window / 60)) dk'da \(count) kez): "
            + "TV kendi konsol girişine geçiyor (Anynet+ / HDMI-CEC ya da Otomatik Kaynak Değiştirme); ana ekranda Anynet+ uyarısı, "
            + "otomatik açma \(Int(reopenEvery / 60)) dk'da bire indi"
    }

    /// Ana ekrandaki uyarı (İngilizce anahtar; Localizable.xcstrings TR/EN, Windows aynı anahtarı okur, Android
    /// strings.xml `tv_open_source_switch`).
    public static let warning = "The TV switches to the PS5 input by itself and closes CouchSubs. On the TV, turn off Anynet+ (HDMI-CEC) in External Device Manager."
}
