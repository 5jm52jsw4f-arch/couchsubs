// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import CouchSubsCore

/// Günlüğün paket özeti ve paketlerin kullanılmama nedeni (CS-23K2TN). Ortak deneme dosyası Fixtures/pack-log-summary.json
/// (Windows PackLogSummaryTests.cs ve Android PackLogSummaryTest.kt aynı dosyayı okur).
final class PackLogSummaryTests: XCTestCase {
    private func fixture() throws -> [String: Any] {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("pack-log-summary.json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    func testLines() throws {
        for item in try fixture()["cases"] as! [[String: Any]] {
            let source = item["sourceLanguage"] as! String
            let enabled = item["packsEnabled"] as! Bool
            let installed = item["installed"] as? Int
            XCTAssertEqual(PackLogSummary.line(sourceLanguage: source, packsEnabled: enabled, installed: installed,
                                               gta6Version: (item["gta6Version"] as? Int).map(Int64.init),
                                               game: item["game"] as? String, limit: item["limit"] as? String),
                           item["line"] as? String, "\(item)")
            XCTAssertEqual(PackLogSummary.unusedReason(sourceLanguage: source, packsEnabled: enabled, installed: installed),
                           item["unused"] as? String, "\(item)")
        }
    }

    /// Kaynak özeti paket 0 iken nedeni bir kez yazar.
    func testSourcesNoteReasonOnce() throws {
        let root = try fixture()["sources"] as! [String: Any]
        let sources = TranslationSources(windowMs: root["windowMs"] as! Int)
        sources.packsUnused = root["reason"] as? String
        for item in root["records"] as! [[String: Any]] {
            let line = sources.record(origin: item["origin"] as! String, engine: item["engine"] as? String,
                                      source: item["source"] as! String, at: item["at"] as! Int)
            XCTAssertEqual(line, item["line"] as? String, "\(item)")
        }
    }

    /// Ayarlardan: Japonca oyun dili paketleri kapatır.
    func testFromSettings() {
        var settings = UserSettings()
        settings.sourceLanguage = "ja"
        XCTAssertEqual(PackLogSummary.unusedReason(settings),
                       "paketler kullanılmıyor: oyun dili Japonca (paketler yalnız İngilizce oyunda)")
        XCTAssertTrue(PackLogSummary.line(settings).hasPrefix("oyun dili: Japonca (ja), paketler: kapalı: oyun dili İngilizce değil, "))
        XCTAssertTrue(SubtitleLog.settingsSummary(settings).contains("oyun dili: Japonca (ja)"))
    }

    /// Oyun dili değişince günlüğe satır gider (Windows ve Android ile aynı metin).
    func testLanguageChange() {
        XCTAssertEqual(PackLogSummary.languageChange(from: "en", to: "ja"), "ayar: oyun dili İngilizce (en) → Japonca (ja)")
        XCTAssertEqual(PackLogSummary.languageChange(from: "ja", to: "xx"), "ayar: oyun dili Japonca (ja) → xx")
        XCTAssertNil(PackLogSummary.languageChange(from: "en", to: "en"))
    }
}
