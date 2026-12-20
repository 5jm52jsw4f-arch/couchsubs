// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import CouchSubsCore

/// Samsung TV kendi konsol girişine geçip CouchSubs TV uygulamasını arka plana atıyor (Anynet+, CS-NP2RR2). Ortak deneme
/// dosyası Fixtures/source-switch-loop.json (Windows `SamsungSourceSwitchTests`, Android `SamsungSourceSwitchTest` aynı
/// dosyayı okur).
final class SamsungSourceSwitchTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Parse: Decodable {
            let event: String
            let open: Int?
        }
        struct Step: Decodable {
            let at: Double
            let event: String?
            let age: String?
            let detects: Bool?
            let holds: Bool?
            let looping: Bool?
            let reset: Bool?
        }
        struct Case: Decodable {
            let name: String
            let steps: [Step]
        }
        let parse: [Parse]
        let cases: [Case]
    }

    private func fixture() throws -> Fixture {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("source-switch-loop.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testParse() throws {
        let fixture = try fixture()
        XCTAssertGreaterThan(fixture.parse.count, 5)
        for item in fixture.parse {
            XCTAssertEqual(SamsungSourceSwitch.hiddenAfter(item.event), item.open, item.event)
        }
    }

    func testFixtureCases() throws {
        let fixture = try fixture()
        XCTAssertGreaterThan(fixture.cases.count, 5)
        for item in fixture.cases {
            let loop = SamsungSourceSwitch()
            for (index, step) in item.steps.enumerated() {
                let label = "\(item.name) #\(index)"
                let now = 1_800_000_000 + step.at
                if step.reset == true { loop.reset() }
                if let event = step.event {
                    XCTAssertEqual(loop.note(event: event, age: step.age, now: now), step.detects ?? false, label)
                }
                if let holds = step.holds { XCTAssertEqual(loop.holdsOpen(now: now), holds, label) }
                if let looping = step.looping { XCTAssertEqual(loop.isLooping, looping, label) }
            }
        }
    }

    func testLogLineAndWarning() {
        let line = SamsungSourceSwitch.logLine(count: 2)
        XCTAssertTrue(line.hasPrefix("Samsung: TV uygulaması açıldıktan en çok 3 sn sonra arka plana düştü (2 dk'da 2 kez)"), line)
        XCTAssertTrue(line.contains("Anynet+"))
        XCTAssertTrue(SamsungSourceSwitch.warning.contains("Anynet+ (HDMI-CEC)"))
        XCTAssertTrue(SamsungSourceSwitch.warning.contains("External Device Manager"))
    }
}
