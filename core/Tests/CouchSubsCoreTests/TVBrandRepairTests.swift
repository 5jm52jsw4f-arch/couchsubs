// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import CouchSubsCore

/// Android TV olarak kaydedilmiş Samsung TV'nin kaydını onarma (#1862, CS-3C4DQ9). Ortak deneme dosyası
/// Fixtures/tv-brand-repair.json (Windows `TvBrandRepairTests`, Android `TvBrandRepairTest` aynı dosyayı okur).
final class TVBrandRepairTests: XCTestCase {
    private struct Fixture: Decodable {
        struct TV: Decodable {
            let name: String?
            let host: String?
            let brand: String?
            let uuid: String?
        }
        struct Platform: Decodable {
            let ua: String
            let platform: String?
        }
        struct Expect: Decodable {
            let name: String
            let host: String
        }
        struct Case: Decodable {
            let name: String
            let saved: TV
            let reporter: String
            let platform: String?
            let others: [String]
            let adbOpen: [String]
            let identify: [String: TV]
            let network: [TV]?
            let expect: Expect?
            let reason: String?
        }
        struct Repaired: Decodable {
            let host: String
            let line: String
        }
        struct Line: Decodable {
            let reason: String
            let platform: String?
            let others: [String]?
            let other: String?
            let saved: String
            let reporter: String
            let line: String
        }
        let platforms: [Platform]
        let cases: [Case]
        let repaired: Repaired
        let lines: [Line]
    }

    private func fixture() throws -> Fixture {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("tv-brand-repair.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private static func tv(_ raw: Fixture.TV, host: String? = nil, brand: TVBrand) -> LGTV {
        LGTV(name: raw.name ?? "", host: host ?? raw.host ?? "", brand: raw.brand.flatMap(TVBrand.init(rawValue:)) ?? brand, uuid: raw.uuid)
    }

    func testPlatformFromUserAgent() throws {
        let fixture = try fixture()
        XCTAssertGreaterThan(fixture.platforms.count, 4)
        for item in fixture.platforms {
            XCTAssertEqual(TVAppPlatform.of(userAgent: item.ua)?.rawValue, item.platform, item.ua)
        }
        XCTAssertNil(TVAppPlatform.of(userAgent: nil))
    }

    func testFixtureCases() async throws {
        let fixture = try fixture()
        XCTAssertGreaterThan(fixture.cases.count, 8)
        for item in fixture.cases {
            let saved = Self.tv(item.saved, brand: .androidTV)
            let known = Dictionary(uniqueKeysWithValues: item.identify.map { ($0.key, Self.tv($0.value, host: $0.key, brand: .samsung)) })
            let open = Set(item.adbOpen)
            let network = item.network?.map { Self.tv($0, brand: .samsung) }
            let name = item.name
            let outcome = await TVBrandRepair.examine(
                saved: saved, reporter: item.reporter, platform: item.platform.flatMap(TVAppPlatform.init(rawValue:)),
                recentOthers: Set(item.others),
                adbOpen: { open.contains($0) },
                identify: { known[$0] },
                search: {
                    guard let network else { XCTFail("\(name): ağ aranmamalıydı"); return [] }
                    return network
                })
            if let expect = item.expect {
                XCTAssertEqual(outcome.repaired, LGTV(name: expect.name, host: expect.host, brand: .samsung), name)
                XCTAssertNil(outcome.repaired?.uuid, name)
            } else {
                guard case .refused(let refusal) = outcome else { XCTFail(name); continue }
                XCTAssertEqual(refusal.code, item.reason, name)
            }
        }
    }

    func testLinesMatchTheSharedFixture() throws {
        let fixture = try fixture()
        XCTAssertEqual(TVBrandRepair.repairedLine(host: fixture.repaired.host), fixture.repaired.line)
        XCTAssertEqual(fixture.lines.count, 6)
        for item in fixture.lines {
            let refusal: TVBrandRepair.Refusal = switch item.reason {
            case "notTizen": .notTizen(item.platform.flatMap(TVAppPlatform.init(rawValue:)))
            case "otherAddresses": .otherAddresses(item.others ?? [])
            case "androidTVAtSaved": .androidTVAtSaved
            case "androidTVOnNetwork": .androidTVOnNetwork(item.other ?? "")
            case "reporterNotSamsung": .reporterNotSamsung
            default: .recordChanged
            }
            XCTAssertEqual(refusal.code, item.reason)
            XCTAssertEqual(TVBrandRepair.refusedLine(refusal, saved: item.saved, reporter: item.reporter), item.line)
        }
    }

    func testWorthCheckingOnlyForAnAndroidTVRecordAndAnotherAddress() {
        let saved = LGTV(name: "Android TV", host: "192.168.1.172", brand: .androidTV)
        XCTAssertTrue(TVBrandRepair.worthChecking(saved: saved, reporter: "192.168.1.103"))
        XCTAssertFalse(TVBrandRepair.worthChecking(saved: saved, reporter: "192.168.1.172"))
        XCTAssertFalse(TVBrandRepair.worthChecking(saved: LGTV(name: "Samsung TV", host: "192.168.1.172", brand: .samsung), reporter: "192.168.1.103"))
        XCTAssertFalse(TVBrandRepair.worthChecking(saved: nil, reporter: "192.168.1.103"))
    }

    /// Sunucu `/events` isteğinin `User-Agent`'ını okur; kayıt adrese göre tutulur.
    func testServerRequestCarriesTheUserAgent() {
        let head = "GET /events?v=0.9.144 HTTP/1.1\r\nHost: 192.168.1.157:8787\r\nUser-Agent: Mozilla/5.0 (SMART-TV; LINUX; Tizen 4.0) AppleWebKit/538.1\r\n\r\n"
        let request = SubtitleAccess.parse(head)
        XCTAssertEqual(TVAppPlatform.of(userAgent: request?.userAgent), .tizen)
        let registry = TVAppPlatform.Registry()
        registry.record(host: "192.168.1.103", userAgent: request?.userAgent)
        XCTAssertEqual(registry.platform(of: "192.168.1.103"), .tizen)
        registry.record(host: "192.168.1.103", userAgent: nil)
        XCTAssertNil(registry.platform(of: "192.168.1.103"))
    }

    func testRefusalLogWritesEachReasonOncePerAddress() {
        let log = TVBrandRepair.RefusalLog()
        XCTAssertTrue(log.shouldWrite(reporter: "192.168.1.103", refusal: .androidTVAtSaved))
        XCTAssertFalse(log.shouldWrite(reporter: "192.168.1.103", refusal: .androidTVAtSaved))
        XCTAssertTrue(log.shouldWrite(reporter: "192.168.1.103", refusal: .notTizen(nil)))
    }
}
