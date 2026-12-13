// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Günlüğün paket özeti (CS-23K2TN: oyun dili Japonca seçiliydi, paketler bu yüzden hiç kullanılmıyordu ama günlükte ne oyun
/// dili ne paketlerin durumu yazıyordu; "oturum başladı" satırı da dosya kırpılınca gitmişti). Paylaşılan günlüğün başlığına
/// (her zaman en üstte) ve "oturum başladı" satırına eklenir:
/// `oyun dili: Japonca (ja), paketler: kapalı: oyun dili İngilizce değil, yüklü paket: 36 (gta-6 v19), seçili oyun: yok, paket sınırı: yok`.
/// Yüklü paket sayısı, paket sürümleri ve seçili oyun uygulamanın o anki durumundan (`noteInstalled`, `noteVersions`,
/// `noteGame`) okunur. Windows (PackLogSummary.cs) ve Android (PackLogSummary.kt) aynı biçim; ortak deneme dosyası
/// Fixtures/pack-log-summary.json.
public enum PackLogSummary {
    /// Paketlerin bu ayarlarla durumu.
    public enum State: Equatable, Sendable {
        case on
        /// Ayarlar'da Kapalı.
        case offSetting
        /// Paketler İngilizce→Türkçedir; oyunun dili başkaysa aranmaz.
        case offLanguage
    }

    /// Sürümü yazılan paket (en çok sorulan).
    public static let versionedPack = "gta-6"

    public static func state(packsEnabled: Bool, sourceLanguage: String) -> State {
        if !packsEnabled { return .offSetting }
        return sourceLanguage == "en" ? .on : .offLanguage
    }

    /// Oyun dilinin Türkçe adı (Ayarlar'daki seçenekler); bilinmeyen dilde kodun kendisi.
    public static func languageName(_ code: String) -> String? {
        ["en": "İngilizce", "ja": "Japonca", "de": "Almanca", "fr": "Fransızca", "es": "İspanyolca"][code]
    }

    /// Oyun dili değişince günlüğe giden satır; aynıysa nil (CS-23K2TN: kullanıcı "o ayara dokunmadım" diyordu, günlükte dilin
    /// ne zaman değiştiği görünmüyordu). Windows ve Android aynı: `ayar: oyun dili İngilizce (en) → Japonca (ja)`.
    public static func languageChange(from old: String, to new: String) -> String? {
        guard old != new else { return nil }
        func named(_ code: String) -> String { languageName(code).map { "\($0) (\(code))" } ?? code }
        return "ayar: oyun dili \(named(old)) → \(named(new))"
    }

    /// Özet satırı. `installed` nil: paketler henüz okunmadı.
    public static func line(sourceLanguage: String, packsEnabled: Bool, installed: Int?, gta6Version: Int64?,
                            game: String?, limit: String?) -> String {
        let language = languageName(sourceLanguage).map { "\($0) (\(sourceLanguage))" } ?? sourceLanguage
        let packs: String
        switch state(packsEnabled: packsEnabled, sourceLanguage: sourceLanguage) {
        case .on: packs = "açık"
        case .offSetting: packs = "kapalı: ayar"
        case .offLanguage: packs = "kapalı: oyun dili İngilizce değil"
        }
        let count = installed.map(String.init) ?? "bilinmiyor"
        let version = gta6Version.map { "\(versionedPack) v\($0)" } ?? "\(versionedPack) sürümü yok"
        return "oyun dili: \(language), paketler: \(packs), yüklü paket: \(count) (\(version)), "
            + "seçili oyun: \(nonEmpty(game) ?? "yok"), paket sınırı: \(nonEmpty(limit) ?? "yok")"
    }

    /// Paketlerin neden hiç kullanılmadığı ("çeviri kaynakları" özetinde paket 0 iken bir kez yazılır); kullanılıyorsa nil.
    public static func unusedReason(sourceLanguage: String, packsEnabled: Bool, installed: Int?) -> String? {
        switch state(packsEnabled: packsEnabled, sourceLanguage: sourceLanguage) {
        case .offSetting: return "paketler kullanılmıyor: ayarda kapalı"
        case .offLanguage:
            return "paketler kullanılmıyor: oyun dili \(languageName(sourceLanguage) ?? sourceLanguage) (paketler yalnız İngilizce oyunda)"
        case .on: return installed == 0 ? "paketler kullanılmıyor: yüklü paket yok" : nil
        }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    // MARK: Uygulamanın o anki durumu

    private final class Snapshot: @unchecked Sendable {
        let lock = NSLock()
        var installed: Int?
        var versions: [String: Int64] = [:]
        var game: String?
        var limit: String?
    }

    private static let snapshot = Snapshot()

    /// Paketler (yeniden) okundu (`GamePackLibrary`).
    public static func noteInstalled(count: Int) { snapshot.lock.withLock { snapshot.installed = count } }

    /// Sunucudan inen paketlerin sürümleri (paket kimliği → sürüm; `PackUpdater`, iPhone `PackStore`).
    public static func noteVersions(_ versions: [String: Int64]) { snapshot.lock.withLock { snapshot.versions = versions } }

    /// Oynanan oyun ve elle seçilen oyunun paket sınırı (`GameChoice`).
    public static func noteGame(_ game: String?, limit: String?) {
        snapshot.lock.withLock { (snapshot.game, snapshot.limit) = (game, limit) }
    }

    /// Ayarlar ve uygulamanın o anki durumuyla özet satırı.
    public static func line(_ settings: UserSettings) -> String {
        let (installed, version, game, limit) = snapshot.lock.withLock {
            (snapshot.installed, snapshot.versions[versionedPack], snapshot.game, snapshot.limit)
        }
        return line(sourceLanguage: settings.sourceLanguage, packsEnabled: settings.gamePacks, installed: installed,
                    gta6Version: version, game: game, limit: limit)
    }

    /// Ayarlar ve uygulamanın o anki durumuyla `unusedReason`.
    public static func unusedReason(_ settings: UserSettings) -> String? {
        unusedReason(sourceLanguage: settings.sourceLanguage, packsEnabled: settings.gamePacks,
                     installed: snapshot.lock.withLock { snapshot.installed })
    }
}
