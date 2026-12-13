// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Telefonda altyazı okumasının (yazı tanıma) sıklığı; telefon ısınınca seyrekleşir. X'te iki kullanıcı (biri iPhone 15
/// Pro) çeviri sürerken telefonun kasıp ısındığını bildirdi. Android en çok saniyede 5 okuyordu (`MAX_READS_PER_SECOND`,
/// "telefon ısınmasın"); iPhone'da sınır yoktu: PS5 görüntüsü saniyede 20 kare gelir, bir okuma biter bitmez sıradaki
/// kare okunur, yazı tanıma durmadan çalışıyordu. Isıya bakan bir yavaşlama da iki telefonda yoktu.
/// - Isı normal ya da orta: saniyede en çok 5 okuma (`baseIntervalMs`).
/// - Isı yüksek (iOS `.serious`, Android `THERMAL_STATUS_SEVERE`): saniyede 2 (`hotIntervalMs`).
/// - Isı kritik (iOS `.critical`, Android `THERMAL_STATUS_CRITICAL` ve üstü): saniyede 1 (`criticalIntervalMs`).
/// Isı basamağı `SessionHealth.thermalName` ile aynıdır (0 normal, 1 orta, 2 yüksek, 3 kritik). Android: ReadPace.kt.
public enum ReadPace {
    public static let baseIntervalMs = 200
    public static let hotIntervalMs = 500
    public static let criticalIntervalMs = 1000

    /// Isı basamağına göre iki okuma arasındaki en kısa süre (milisaniye).
    public static func intervalMs(thermal: Int) -> Int {
        switch thermal {
        case ..<2: baseIntervalMs
        case 2: hotIntervalMs
        default: criticalIntervalMs
        }
    }

    /// Sonraki okumaya kalan süre (milisaniye); 0 ise hemen okunur. `last`: son okumanın başladığı an. Saat geri gittiyse
    /// beklenmez.
    public static func waitMs(now: Int, last: Int?, thermal: Int) -> Int {
        guard let last, now >= last else { return 0 }
        return max(0, intervalMs(thermal: thermal) - (now - last))
    }

    /// Isı basamağı değişti ya da uygulama öne döndü: günlükteki tanı satırı. `backgroundSeconds`: uygulama şu an (ya da az
    /// önce) bu kadar süredir arka planda; nil ise önde.
    /// "ısı yüksek; okuma saniyede en çok 2; arka planda 12 dk 5 sn; oturum 40 dk"
    public static func thermalLine(thermal: Int, backgroundSeconds: Int?, sessionMinutes: Int) -> String {
        let perSecond = 1000 / intervalMs(thermal: thermal)
        var text = "ısı \(SessionHealth.thermalName(thermal)); okuma saniyede en çok \(perSecond)"
        if let backgroundSeconds {
            let seconds = max(0, backgroundSeconds)
            text += "; arka planda " + (seconds >= 60 ? "\(seconds / 60) dk \(seconds % 60) sn" : "\(seconds) sn")
        } else {
            text += "; uygulama önde"
        }
        return text + "; oturum \(max(0, sessionMinutes)) dk"
    }

    /// Isı yüksek ya da kritikken, telefon kapalıyken GTA 6 telefon aramasının aralık katsayısı: 330 ms × 3 ≈ 1 sn, telefonun
    /// açılması en çok ~1 sn geç yakalanır. CS-3KAQR6 (Android beta.126, realme RMX3630): ısı sürekli yüksekken telefon
    /// kapalıyken saniyede ~3 arama yapılıyor, hepsi ıskalıyor, çekirdeğin ~%8'i; yavaş telefonda bir arama ~104 ms
    /// (CS-5KWE5M). Telefon açıkken (ya da doğrulanmayı bekleyen gözlem varken) izleme değişmez; ısı normal ya da ortayken 1.
    public static let hotPhoneSearchFactor = 3

    /// Telefon aramasının ısıya göre aralık katsayısı (`GamePhoneTracker`, `SubtitlePipeline`; Android ReadPace.kt aynı).
    public static func phoneSearchFactor(thermal: Int, phoneOpen: Bool) -> Int {
        !phoneOpen && thermal >= 2 ? hotPhoneSearchFactor : 1
    }

    /// Telefon araması ısı yüzünden seyrekleşti: günlükte bir kez (ısı düşüp yeniden yükselene dek).
    /// "telefon araması seyrek (ısı yüksek): telefon kapalıyken 990 ms arayla"
    public static func phoneSearchLine(thermal: Int, intervalMs: Int) -> String {
        "telefon araması seyrek (ısı \(SessionHealth.thermalName(thermal))): telefon kapalıyken "
            + "\(intervalMs * hotPhoneSearchFactor) ms arayla"
    }

    #if canImport(Darwin)
    /// `ProcessInfo.ThermalState` → ısı basamağı (rawValue zaten 0 nominal … 3 kritik).
    public static func thermalLevel(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> Int {
        state.rawValue
    }
    #endif
}
