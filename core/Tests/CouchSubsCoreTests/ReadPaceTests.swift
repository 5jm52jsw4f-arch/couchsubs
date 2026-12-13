// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation
import XCTest
@testable import CouchSubsCore

/// iPhone'da altyazı okuması sınırsızdı (bir okuma bitince sıradaki kare hemen okunuyordu); telefon ısınıyordu (X, iPhone
/// 15 Pro). Okuma saniyede en çok 5, ısı yüksekken 2, kritikken 1 (Android ReadPaceTest ile aynı).
final class ReadPaceTests: XCTestCase {
    func testIntervalSlowsDownWithHeat() {
        XCTAssertEqual(ReadPace.intervalMs(thermal: 0), 200)
        XCTAssertEqual(ReadPace.intervalMs(thermal: 1), 200)
        XCTAssertEqual(ReadPace.intervalMs(thermal: 2), 500)
        XCTAssertEqual(ReadPace.intervalMs(thermal: 3), 1000)
        XCTAssertEqual(ReadPace.intervalMs(thermal: 6), 1000)
        XCTAssertEqual(ReadPace.thermalLevel(.serious), 2)
        XCTAssertEqual(ReadPace.thermalLevel(.critical), 3)
    }

    func testWaitIsRemainderOfIntervalAndNeverNegative() {
        XCTAssertEqual(ReadPace.waitMs(now: 1000, last: nil, thermal: 0), 0)
        XCTAssertEqual(ReadPace.waitMs(now: 1050, last: 1000, thermal: 0), 150)
        XCTAssertEqual(ReadPace.waitMs(now: 1300, last: 1000, thermal: 0), 0)
        XCTAssertEqual(ReadPace.waitMs(now: 1300, last: 1000, thermal: 2), 200)
        XCTAssertEqual(ReadPace.waitMs(now: 1300, last: 1000, thermal: 3), 700)
        // Saat geri gitti: beklenmez.
        XCTAssertEqual(ReadPace.waitMs(now: 900, last: 1000, thermal: 3), 0)
    }

    func testThermalLineNamesHeatPaceBackgroundAndSession() {
        XCTAssertEqual(ReadPace.thermalLine(thermal: 2, backgroundSeconds: 725, sessionMinutes: 40),
                       "ısı yüksek; okuma saniyede en çok 2; arka planda 12 dk 5 sn; oturum 40 dk")
        XCTAssertEqual(ReadPace.thermalLine(thermal: 3, backgroundSeconds: 42, sessionMinutes: 3),
                       "ısı kritik; okuma saniyede en çok 1; arka planda 42 sn; oturum 3 dk")
        XCTAssertEqual(ReadPace.thermalLine(thermal: 0, backgroundSeconds: nil, sessionMinutes: -1),
                       "ısı normal; okuma saniyede en çok 5; uygulama önde; oturum 0 dk")
    }

    /// CS-3KAQR6 (Android beta.126, realme RMX3630): ısı sürekli yüksekken telefon kapalıyken saniyede ~3 GTA 6 telefon
    /// araması yapılıyor, hepsi ıskalıyordu. Isı yüksek/kritikken ve telefon kapalıyken katsayı 3 (330 ms × 3 ≈ 1 sn);
    /// telefon açıkken ya da ısı normal/ortayken 1 (Android ReadPaceTest ile aynı).
    func testPhoneSearchFactorOnlyWhenHotAndClosed() {
        XCTAssertEqual(ReadPace.phoneSearchFactor(thermal: 0, phoneOpen: false), 1)
        XCTAssertEqual(ReadPace.phoneSearchFactor(thermal: 1, phoneOpen: false), 1)
        XCTAssertEqual(ReadPace.phoneSearchFactor(thermal: 2, phoneOpen: false), 3)
        XCTAssertEqual(ReadPace.phoneSearchFactor(thermal: 3, phoneOpen: false), 3)
        XCTAssertEqual(ReadPace.phoneSearchFactor(thermal: 2, phoneOpen: true), 1)
        XCTAssertEqual(ReadPace.phoneSearchFactor(thermal: 3, phoneOpen: true), 1)
        XCTAssertLessThanOrEqual(GamePhoneTracker.intervalMs * ReadPace.hotPhoneSearchFactor, 1000)
        XCTAssertEqual(ReadPace.phoneSearchLine(thermal: 2, intervalMs: GamePhoneTracker.intervalMs),
                       "telefon araması seyrek (ısı yüksek): telefon kapalıyken 990 ms arayla")
        XCTAssertEqual(ReadPace.phoneSearchLine(thermal: 3, intervalMs: GamePhoneTracker.intervalMs),
                       "telefon araması seyrek (ısı kritik): telefon kapalıyken 990 ms arayla")
    }

    /// Normal ısıda arama sayısı değişmez; ısı yüksekken telefon kapalıyken seyrekleşir (~1 sn) ve günlüğe bir kez yazılır;
    /// telefon görülünce hemen her zamanki aralığa (330 ms) döner, açık telefon her zamanki gibi izlenir.
    func testTrackerSearchesSparselyWhenHotOnlyWhilePhoneIsClosed() {
        let image = GamePhoneTestFrame.phone()
        let pose = GamePhoneGeometry.Pose(topX: 0.45, topY: 0.15, bottomX: 0.45, bottomY: 0.83)
        var found = false
        var looks = 0
        let tracker = GamePhoneTracker(locate: { _ in looks += 1; return found ? pose : nil })
        var lines: [String] = []
        tracker.onLog = { lines.append($0) }
        func sampled(from: Int, to: Int) -> [Int] {
            stride(from: from, to: to, by: 110).filter { tracker.sample(image, now: $0).sampled }
        }

        // Normal ve orta ısı: 3,3 sn'de 10 arama (330 ms arayla), önceki gibi.
        XCTAssertEqual(sampled(from: 0, to: 3300).count, 10)
        tracker.thermal = 1
        XCTAssertEqual(sampled(from: 3300, to: 6600).count, 10)
        XCTAssertFalse(lines.contains { $0.hasPrefix("telefon araması seyrek") })

        // Isı yüksek, telefon kapalı: 990 ms arayla (3,3 sn'de 3), satır bir kez.
        tracker.thermal = 2
        let hot = sampled(from: 6600, to: 9900)
        XCTAssertEqual(hot.count, 3)
        XCTAssertTrue(zip(hot, hot.dropFirst()).allSatisfy { $1 - $0 == 990 })
        XCTAssertEqual(lines.filter { $0.hasPrefix("telefon araması seyrek") },
                       ["telefon araması seyrek (ısı yüksek): telefon kapalıyken 990 ms arayla"])

        // Telefon belirdi: en çok ~1 sn içinde görülür, ardından 330 ms arayla doğrulanıp açılır ve öyle izlenir.
        found = true
        looks = 0
        let open = sampled(from: 9900, to: 13_200)
        XCTAssertLessThanOrEqual(open[0] - 9900, 1000)
        XCTAssertTrue(zip(open, open.dropFirst()).allSatisfy { $1 - $0 == 330 })
        XCTAssertNotNil(tracker.sample(image, now: open.last! + 330).pose)
        XCTAssertEqual(looks, open.count + 1)

        // Telefon indirildi, ısı hâlâ yüksek: kapanınca yeniden seyrek; satır yeniden yazılmaz.
        found = false
        let closed = sampled(from: 13_300, to: 20_000)
        XCTAssertNil(tracker.sample(image, now: 20_000).pose)
        XCTAssertTrue(zip(closed, closed.dropFirst()).suffix(3).allSatisfy { $1 - $0 == 990 })
        XCTAssertEqual(lines.filter { $0.hasPrefix("telefon araması seyrek") }.count, 1)

        // Isı düştü: aralık yine 330 ms; yeniden yükselince satır bir kez daha yazılır.
        tracker.thermal = 0
        XCTAssertEqual(sampled(from: 21_000, to: 24_300).count, 10)
        tracker.thermal = 3
        _ = sampled(from: 24_300, to: 27_600)
        XCTAssertEqual(lines.filter { $0.hasPrefix("telefon araması seyrek") }.count, 2)
        XCTAssertEqual(lines.last { $0.hasPrefix("telefon araması seyrek") },
                       "telefon araması seyrek (ısı kritik): telefon kapalıyken 990 ms arayla")
    }
}
