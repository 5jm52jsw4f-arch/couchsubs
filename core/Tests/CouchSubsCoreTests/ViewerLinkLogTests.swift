// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import CouchSubsCore

/// İzleyici (OBS, ikinci ekran) bağlantı satırları (CS-JVARMM). Windows ve Android ile aynı metin ve kural.
final class ViewerLinkLogTests: XCTestCase {
    func testLinesNameKindPlaceAndDuration() {
        XCTAssertEqual(ViewerLinkLog.openedLine(kind: "obs", local: true, skipped: 0), "İzleyici bağlandı (obs, yerel)")
        XCTAssertEqual(ViewerLinkLog.openedLine(kind: "viewer", local: false, skipped: 3),
                       "İzleyici bağlandı (viewer, uzak); arada 3 yeniden bağlanma yazılmadı")
        XCTAssertEqual(ViewerLinkLog.closedLine(kind: "obs", local: true, why: "izleyici kapattı", openSeconds: 125),
                       "İzleyici koptu (obs, yerel, izleyici kapattı): 125 sn açıktı")
        XCTAssertEqual(ViewerLinkLog.kind("obs"), "obs")
        XCTAssertEqual(ViewerLinkLog.kind(SecondScreen.viewer), "viewer")
        for local in ["127.0.0.1", "::1", "::ffff:127.0.0.1", "::1%lo0", "localhost"] {
            XCTAssertTrue(ViewerLinkLog.isLocal(peer: local), local)
        }
        for remote in ["192.168.1.20", "fe80::1%en0", "::ffff:192.168.1.20"] {
            XCTAssertFalse(ViewerLinkLog.isLocal(peer: remote), remote)
        }
    }

    func testQuickReconnectsAreThinnedAndCountedPerViewer() {
        let log = ViewerLinkLog()
        XCTAssertEqual(log.opened(kind: "obs", local: true, nowMs: 1_000), "İzleyici bağlandı (obs, yerel)")
        // Aynı izleyici bir dakika içinde yeniden bağlandı: yazılmaz.
        XCTAssertNil(log.opened(kind: "obs", local: true, nowMs: 5_000))
        XCTAssertNil(log.opened(kind: "obs", local: true, nowMs: 60_999))
        // Başka tür ya da başka yer ayrı sayılır.
        XCTAssertEqual(log.opened(kind: "viewer", local: true, nowMs: 6_000), "İzleyici bağlandı (viewer, yerel)")
        XCTAssertEqual(log.opened(kind: "obs", local: false, nowMs: 7_000), "İzleyici bağlandı (obs, uzak)")
        // Bir dakika geçti: yazılır, atlananların sayısıyla.
        XCTAssertEqual(log.opened(kind: "obs", local: true, nowMs: 61_000),
                       "İzleyici bağlandı (obs, yerel); arada 2 yeniden bağlanma yazılmadı")
        XCTAssertEqual(log.opened(kind: "obs", local: true, nowMs: 200_000), "İzleyici bağlandı (obs, yerel)")
        XCTAssertFalse(ViewerLinkLog.logsClose(openedLogged: false, openSeconds: 10))
        XCTAssertTrue(ViewerLinkLog.logsClose(openedLogged: false, openSeconds: 60))
        XCTAssertTrue(ViewerLinkLog.logsClose(openedLogged: true, openSeconds: 0))
    }

    func testServerStartsAtLaunchOnlyForObsOrASeenViewer() {
        XCTAssertFalse(ViewerLinkLog.startsServerAtLaunch(outputIsObs: false, viewerSeen: false))
        XCTAssertTrue(ViewerLinkLog.startsServerAtLaunch(outputIsObs: true, viewerSeen: false))
        XCTAssertTrue(ViewerLinkLog.startsServerAtLaunch(outputIsObs: false, viewerSeen: true))
    }

    /// OBS ve ikinci ekran bağlanınca `onViewer` türüyle çağrılır (Mac "izleyici kullanıldı" diye kaydeder); TV çağırmaz.
    func testOnViewerFiresForObsAndSecondScreenNotForTV() async throws {
        let server = SubtitleServer(port: 0, key: "k1")
        let seen = Locked<[String]>([])
        server.onViewer = { kind in seen.mutate { $0.append(kind) } }
        let port = try await server.start()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)/events?"
        let (tv, _) = try await URLSession.shared.bytes(from: URL(string: base + "k=k1")!)
        let (obs, _) = try await URLSession.shared.bytes(from: URL(string: base + "viewer=obs&k=k1")!)
        let (second, _) = try await URLSession.shared.bytes(from: URL(string: base + "viewer=second&k=k1")!)
        for _ in 0..<200 where seen.value.count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(seen.value.sorted(), ["obs", "viewer"])
        XCTAssertEqual(server.connectedClients, 1)
        _ = (tv, obs, second)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.lock(); defer { lock.unlock() }; return stored }
    func mutate(_ change: (inout Value) -> Void) { lock.lock(); defer { lock.unlock() }; change(&stored) }
}
