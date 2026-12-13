// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import XCTest
@testable import CouchSubsCore

final class SubtitleLogTests: XCTestCase {
    /// "oturum başladı" satırında altyazı alanı ve otomatik ekran yazısı görünür (iPhone 1.0.6 günlüğünde yoktu).
    func testAreaSummaryNamesThePresetAndBounds() {
        var settings = UserSettings()
        settings.autoScreenText = true
        XCTAssertEqual(SubtitleLog.areaSummary(settings),
                       "alan: bottom (0.62-0.97 x 0.14-0.86), otomatik ekran yazısı: açık, telefon: açık")
        settings.selectAreaPreset(.full)
        settings.autoScreenText = false
        XCTAssertEqual(SubtitleLog.areaSummary(settings),
                       "alan: full (0.00-1.00 x 0.00-1.00), otomatik ekran yazısı: kapalı, telefon: açık")
        // #1202: telefonun okunmadığı oturum günlükte görünür.
        settings.autoReadGamePhone = false
        XCTAssertEqual(SubtitleLog.areaSummary(settings),
                       "alan: full (0.00-1.00 x 0.00-1.00), otomatik ekran yazısı: kapalı, telefon: kapalı")
    }

    /// #1391: ekran yazısı türleri ve "Menülerde Türkçeyi yanına yaz" günlükte ve paylaşılan günlüğün başlığında görünür.
    func testScreenTextKindsAndBeside() {
        var settings = UserSettings()
        XCTAssertEqual(SubtitleLog.screenTextKinds(settings),
                       "ekran yazısı türleri: telefon açık, görev açık, yardım açık, menü kapalı, diğer kapalı, menülerde yanına yaz: kapalı")
        settings.screenTextPhone = false
        settings.screenTextMission = false
        settings.screenTextHelp = false
        settings.screenTextMenus = true
        settings.screenTextOther = true
        settings.screenTextBeside = true
        XCTAssertEqual(SubtitleLog.screenTextKinds(settings),
                       "ekran yazısı türleri: telefon kapalı, görev kapalı, yardım kapalı, menü açık, diğer açık, menülerde yanına yaz: açık")
        XCTAssertEqual(SubtitleLog.settingsSummary(settings),
                       SubtitleLog.areaSummary(settings) + ", " + SubtitleLog.screenTextKinds(settings) + ", "
                       + PackLogSummary.line(settings))
        // Paylaşılan günlüğün başlığı kayıtlı ayarlardan okunur; kayıt yoksa varsayılanlar.
        let defaults = TestDefaults.make("SubtitleLogTests")
        XCTAssertEqual(SubtitleLog.savedSettingsSummary(defaults), SubtitleLog.settingsSummary(UserSettings()))
        var saved = UserSettings()
        saved.screenTextBeside = true
        saved.screenTextMenus = true
        defaults.set(try! JSONEncoder().encode(saved), forKey: StoreKey.settings)
        XCTAssertEqual(SubtitleLog.savedSettingsSummary(defaults), SubtitleLog.settingsSummary(saved))
        XCTAssertTrue(SubtitleLog.savedSettingsSummary(defaults).contains("menü açık, diğer kapalı, menülerde yanına yaz: açık, oyun dili: "))
    }

    func testMenuStateLines() {
        XCTAssertEqual(ScreenTextDetector.menuLog(true), "ekran menüsü açık: altyazı bekletiliyor")
        XCTAssertEqual(ScreenTextDetector.menuLog(false), "ekran menüsü kapandı: altyazı gösteriliyor")
    }

    func testWritesOnlyWhileEnabledAndKeepsOneBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("altyazi-log-\(UUID())")
        let file = folder.appendingPathComponent("altyazi.log")
        defer { try? FileManager.default.removeItem(at: folder) }
        SubtitleLog.write("yazılmamalı")
        SubtitleLog.enable(file: file)
        SubtitleLog.write("#1 \"Get down!\" → paket:mafia")
        SubtitleLog.disable()
        SubtitleLog.write("bu da yazılmamalı")
        SubtitleLog.flush()
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("] #1 \"Get down!\" → paket:mafia\n"))
        XCTAssertFalse(text.contains("yazılmamalı"))
        XCTAssertTrue(text.hasPrefix("[20"))

        // Dosya 1 MB'yi geçince .1'e taşınır; ikinci taşımada eski yedek silinir (en çok ~2 MB).
        try Data(repeating: UInt8(ascii: "x"), count: SubtitleLog.maxBytes).write(to: file)
        SubtitleLog.enable(file: file)
        SubtitleLog.write("yeni dosya")
        SubtitleLog.flush()
        let backup = file.appendingPathExtension("1")
        XCTAssertEqual(try Data(contentsOf: backup).count, SubtitleLog.maxBytes)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("yeni dosya"))
        try Data(repeating: UInt8(ascii: "y"), count: SubtitleLog.maxBytes).write(to: file)
        SubtitleLog.write("üçüncü")
        SubtitleLog.disable()
        XCTAssertEqual(try Data(contentsOf: backup).first, UInt8(ascii: "y"))
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("üçüncü"))
    }

    func testDefaultFileIsNextToRemotePlayLog() {
        XCTAssertTrue(SubtitleLog.defaultFile.path.hasSuffix("Library/Logs/CouchSubs/altyazi.log"))
    }

    func testExcerptIsQuotedSingleLineAndShort() {
        XCTAssertEqual(SubtitleLog.excerpt("ENZO: Get down!\nNow!"), "\"ENZO: Get down! / Now!\"")
        let long = SubtitleLog.excerpt(String(repeating: "a", count: 300))
        XCTAssertEqual(long.count, SubtitleLog.excerptLength + 2)
        XCTAssertTrue(long.hasSuffix("…\""))
    }

    func testVideoStallTrackerReportsGapFromChiakiLines() {
        let clock = TestClock()
        let tracker = VideoStallTracker(clock: clock.read)
        XCTAssertNil(tracker.note("[chiaki info] Received IDR frame, resuming decode"))
        XCTAssertEqual(tracker.note("[chiaki info] FEC failed, waiting for IDR frame"), "görüntü durdu: FEC hatası, IDR karesi bekleniyor")
        XCTAssertNil(tracker.note("[chiaki warning] Video FEC failure, already waiting for requested IDR"))
        clock.now += 1234
        XCTAssertEqual(tracker.note("[chiaki info] Received IDR frame, resuming decode"), "görüntü sürdü: IDR karesi geldi (1234 ms boşluk)")
        XCTAssertNil(tracker.note("[chiaki info] StreamConnection requesting IDR frame"))
    }

    /// İstenen IDR hiç gelmeyince oturum yeniden kurulur; altyazı günlüğünde duraklamanın neden bitmediği görünür.
    func testVideoStallTrackerNotesTheSessionRebuiltForNoPicture() {
        let clock = TestClock()
        let tracker = VideoStallTracker(clock: clock.read)
        _ = tracker.note("[chiaki info] FEC failed, waiting for IDR frame")
        XCTAssertNil(tracker.note("[chiaki warning] Video FEC failure, already waiting for requested IDR"))
        clock.now += 8000
        XCTAssertEqual(tracker.note("PS5'ten 8 sn'dir görüntü gelmiyor (bağlantı açık); oturum yeniden kuruluyor"),
                       "görüntü gelmedi, IDR karesi gelmeyecek: PS5 oturumu yeniden kuruluyor (8000 ms boşluk)")
        // Yeni oturumun ilk duraklaması yeniden yazılır.
        XCTAssertEqual(tracker.note("[chiaki info] FEC failed, waiting for IDR frame"), "görüntü durdu: FEC hatası, IDR karesi bekleniyor")
    }

    /// Önbellekten dönen satır "önbellek", motorun yeni çevirdiği satır o motorun adıyla görünür.
    func testProbeTellsCacheHitsFromFreshTranslations() async {
        let cache = TranslationCache(engine: "deepl")
        let fresh = TranslationProbe()
        await TranslationProbe.$current.withValue(fresh) {
            if cache.value(for: "Run!") == nil { cache.store("Koş!", for: "Run!") }
        }
        XCTAssertEqual(fresh.outcome(), "çeviri:deepl")
        let cached = TranslationProbe()
        await TranslationProbe.$current.withValue(cached) {
            _ = cache.value(for: "Run!")
            cache.store("Koş!", for: "Run!")
        }
        XCTAssertEqual(cached.outcome(), "önbellek")
        XCTAssertEqual(TranslationProbe().outcome(fallbackEngine: "apple"), "çeviri:apple")
        XCTAssertEqual(cache.value(for: "Run!"), "Koş!")
    }
}
