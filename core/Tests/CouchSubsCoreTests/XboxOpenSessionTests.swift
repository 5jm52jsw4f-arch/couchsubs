// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import CouchSubsCore

/// Açık kalan Xbox oturumunun kimliği uygulama yeniden açılınca da bilinir (#1876). Android XboxOpenSessionTest ve Windows
/// XboxOpenSessionTests ile aynı.
final class XboxOpenSessionTests: XCTestCase {
    private final class Disk { var value: String? }

    private func make(_ disk: Disk) -> XboxOpenSession {
        XboxOpenSession(load: { disk.value }, save: { disk.value = $0 })
    }

    func testSessionLeftOpenIsKnownAfterRestart() {
        let disk = Disk()
        make(disk).opened("a")
        XCTAssertEqual(make(disk).leftover, "a")
    }

    func testClosedSessionIsForgotten() {
        let disk = Disk()
        let session = make(disk)
        session.opened("a")
        session.closed("a")
        XCTAssertNil(session.leftover)
        XCTAssertNil(disk.value)
    }

    func testLateCloseOfThePreviousSessionKeepsTheNewOne() {
        let session = make(Disk())
        session.opened("a")
        session.opened("b")
        session.closed("a")
        XCTAssertEqual(session.leftover, "b")
    }

    /// Xbox kapatılan oturumun kimliğini yeni oturuma yeniden verebilir (#1679 günlüğü).
    func testSameIdCanBeOpenedAgain() {
        let session = make(Disk())
        session.opened("a")
        session.closed("a")
        session.opened("a")
        XCTAssertEqual(session.leftover, "a")
    }
}
