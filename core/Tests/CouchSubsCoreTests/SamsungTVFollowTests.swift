// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import CouchSubsCore

/// Samsung TV'nin yeni adresini bağlanan TV uygulamasından öğrenme (#1862, CS-KR3ECF). Ortak deneme dosyası
/// Fixtures/samsung-follow.json (Windows `SamsungTvFollowTests`, Android `SamsungTvFollowTest` aynı dosyayı okur).
final class SamsungTVFollowTests: XCTestCase {
    private let saved = LGTV(name: "Salon TV", host: "192.168.1.182", brand: .samsung)

    private struct Fixture: Decodable {
        struct TV: Decodable {
            let name: String?
            let host: String?
            let brand: String?
            let uuid: String?
            let mac: String?
        }
        struct Expect: Decodable {
            let host: String
            let match: String
        }
        struct Case: Decodable {
            let name: String
            let saved: TV
            let reporter: String
            let identify: [String: TV]
            let network: [TV]?
            let expect: Expect?
            let reason: String?
        }
        struct Line: Decodable {
            let reason: String
            let brand: String?
            let others: [String]?
            let other: String?
            let saved: String
            let reporter: String
            let line: String
        }
        let cases: [Case]
        let lines: [Line]
    }

    private static func tv(_ raw: Fixture.TV, host: String? = nil) -> LGTV {
        LGTV(name: raw.name ?? "Salon TV", host: host ?? raw.host ?? "", brand: TVBrand(rawValue: raw.brand ?? "samsung") ?? .samsung,
             uuid: raw.uuid, mac: raw.mac)
    }

    func testFixtureCases() async throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("samsung-follow.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(fixture.cases.count, 5)
        for item in fixture.cases {
            let saved = Self.tv(item.saved)
            let known = Dictionary(uniqueKeysWithValues: item.identify.map { ($0.key, Self.tv($0.value, host: $0.key)) })
            let network = item.network?.map { Self.tv($0) }
            let name = item.name
            let outcome = await SamsungTVFollow.examine(saved: saved, reporter: item.reporter,
                                                        identify: { known[$0] },
                                                        search: {
                                                            guard let network else { XCTFail("\(name): ağ aranmamalıydı"); return [] }
                                                            return network
                                                        })
            let result = outcome.moved
            if let expect = item.expect {
                XCTAssertEqual(result?.0.host, expect.host, name)
                XCTAssertEqual(result?.0.name, "Salon TV", name)
                XCTAssertEqual(result?.0.brand, .samsung, name)
                let match: TVIdentity.Match? = switch expect.match {
                case "uuid": .uuid
                case "mac": .mac
                case "onlyOne": .onlyOne
                default: nil
                }
                XCTAssertEqual(result?.1, match, name)
            } else {
                XCTAssertNil(result, name)
                guard case .refused(let refusal) = outcome else { XCTFail(name); continue }
                XCTAssertEqual(refusal.code, item.reason, name)
            }
        }
    }

    /// CS-WPZ6CY: taşıma olmayınca günlükte nedeni yazan satır (Windows ve Android aynı metni yazar).
    func testRefusedLinesMatchTheSharedFixture() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("samsung-follow.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(fixture.lines.count, 7)
        for item in fixture.lines {
            let refusal: SamsungTVFollow.Refusal = switch item.reason {
            case "savedNotSamsung": .savedNotSamsung(TVBrand(rawValue: item.brand ?? "") ?? .lg)
            case "otherAddresses": .otherAddresses(item.others ?? [])
            case "stillAtSaved": .stillAtSaved
            case "reporterNotSamsung": .reporterNotSamsung
            case "identityMismatch": .identityMismatch
            case "otherSamsung": .otherSamsung(item.other ?? "")
            default: .recordChanged
            }
            XCTAssertEqual(refusal.code, item.reason)
            XCTAssertEqual(SamsungTVFollow.refusedLine(refusal, saved: item.saved, reporter: item.reporter), item.line)
        }
    }

    /// CS-WPZ6CY: kayıt Android TV görünüyordu, Samsung kuralı hiç denenmedi ve günlükte iz kalmadı.
    func testPrecheckGivesTheReason() {
        XCTAssertEqual(SamsungTVFollow.precheck(saved: saved, reporter: "192.168.1.172", recentOthers: ["192.168.1.172"]), .check)
        XCTAssertEqual(SamsungTVFollow.precheck(saved: saved, reporter: "192.168.1.182", recentOthers: []), .skip)
        XCTAssertEqual(SamsungTVFollow.precheck(saved: nil, reporter: "192.168.1.172", recentOthers: []), .skip)
        XCTAssertEqual(SamsungTVFollow.precheck(saved: LGTV(name: "Android TV", host: "192.168.1.172", brand: .androidTV),
                                                reporter: "192.168.1.103", recentOthers: []),
                       .refuse(.savedNotSamsung(.androidTV)))
        XCTAssertEqual(SamsungTVFollow.precheck(saved: saved, reporter: "192.168.1.172",
                                                recentOthers: ["192.168.1.172", "192.168.1.160", "192.168.1.150"]),
                       .refuse(.otherAddresses(["192.168.1.150", "192.168.1.160"])))
    }

    /// Aynı adres ve aynı neden oturumda bir kez yazılır.
    func testRefusalLogWritesEachReasonOncePerAddress() {
        let log = SamsungTVFollow.RefusalLog()
        XCTAssertTrue(log.shouldWrite(reporter: "192.168.1.103", refusal: .stillAtSaved))
        XCTAssertFalse(log.shouldWrite(reporter: "192.168.1.103", refusal: .stillAtSaved))
        XCTAssertFalse(log.shouldWrite(reporter: " 192.168.1.103", refusal: .stillAtSaved))
        XCTAssertTrue(log.shouldWrite(reporter: "192.168.1.103", refusal: .reporterNotSamsung))
        XCTAssertTrue(log.shouldWrite(reporter: "192.168.1.104", refusal: .stillAtSaved))
    }

    /// Taşınan kayıt bağlanan TV'nin kimliğini öğrenir.
    func testMovedRecordLearnsIdentity() async {
        let result = await SamsungTVFollow.find(saved: saved, reporter: "192.168.1.172",
                                                identify: { $0 == "192.168.1.172" ? LGTV(name: "Samsung", host: $0, brand: .samsung, uuid: "abc-1") : nil },
                                                search: { [LGTV(name: "Samsung", host: "192.168.1.172", brand: .samsung, uuid: "abc-1")] })
        XCTAssertEqual(result?.0, LGTV(name: "Salon TV", host: "192.168.1.172", brand: .samsung, uuid: "abc-1"))
    }

    func testWorthCheckingOnlyForAnotherAddressOfASavedSamsung() {
        XCTAssertTrue(SamsungTVFollow.worthChecking(saved: saved, reporter: "192.168.1.172", recentOthers: ["192.168.1.172"]))
        XCTAssertFalse(SamsungTVFollow.worthChecking(saved: saved, reporter: "192.168.1.182", recentOthers: []))
        XCTAssertFalse(SamsungTVFollow.worthChecking(saved: saved, reporter: "", recentOthers: []))
        XCTAssertFalse(SamsungTVFollow.worthChecking(saved: LGTV(name: "Android TV", host: "192.168.1.182", brand: .androidTV),
                                                     reporter: "192.168.1.172", recentOthers: []))
        XCTAssertFalse(SamsungTVFollow.worthChecking(saved: LGTV(name: "LG", host: "192.168.1.182", brand: .lg),
                                                     reporter: "192.168.1.172", recentOthers: []))
        XCTAssertFalse(SamsungTVFollow.worthChecking(saved: nil, reporter: "192.168.1.172", recentOthers: []))
        // İki kayıtsız adresten TV uygulaması bağlandı: hangisi olduğu bilinemez.
        XCTAssertFalse(SamsungTVFollow.worthChecking(saved: saved, reporter: "192.168.1.172",
                                                     recentOthers: ["192.168.1.172", "192.168.1.150"]))
        // Android TV kuralı Samsung kaydında çalışmaz.
        XCTAssertFalse(AndroidTVFollow.worthChecking(saved: saved, reporter: "192.168.1.172", recentOthers: []))
    }

    func testMovedLine() {
        XCTAssertEqual(SamsungTVFollow.movedLine(from: "192.168.1.182", to: "192.168.1.172", how: .onlyOne),
                       "Samsung TV yeni adreste: 192.168.1.182 → 192.168.1.172 (ağdaki tek TV)")
    }
}
