// SPDX-License-Identifier: AGPL-3.0-only

@testable import CouchSubsCore
import Foundation
import XCTest

/// Ekrandaki altyazının altına sonradan gelen başka konuşanın satırı üstteki cümleye eklenmez (GitHub #1735 g1250/g1317).
/// Kurallar ortak deneme dosyasından (Fixtures/late-reply.json; Windows LateReplyTests.cs ve Android LateReplyTest.kt aynı).
final class LateReplyTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Case: Decodable { let shown: String; let source: String; let head: Int? }
        struct Part: Decodable { let input: String; let head: Int; let upper: String?; let lower: String? }
        let cases: [Case]
        let parts: [Part]
    }

    private func vectors() throws -> Vectors {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("late-reply.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    func testHeadLines() throws {
        for vector in try vectors().cases {
            XCTAssertEqual(LateReply.headLines(source: vector.source, shown: vector.shown), vector.head, vector.source)
        }
    }

    func testParts() throws {
        for vector in try vectors().parts {
            let parts = LateReply.parts(vector.input, head: vector.head)
            XCTAssertEqual(parts?.head, vector.upper, vector.input)
            XCTAssertEqual(parts?.tail, vector.lower, vector.input)
        }
    }

    func testTranslatesTheTwoSpeakersApart() async throws {
        var asked: [String] = []
        let text = "Possible suspects spotted leaving Peacock Bay,\nNo. But it's not like she has a lot of options."
        let result = try await LateReply.translate(text, head: 1) { sentence in
            asked.append(sentence)
            return "<\(sentence)>"
        }
        XCTAssertEqual(asked, ["Possible suspects spotted leaving Peacock Bay,", "No. But it's not like she has a lot of options."])
        XCTAssertEqual(result, "<Possible suspects spotted leaving Peacock Bay,>\n<No. But it's not like she has a lot of options.>")
        let whole = try await LateReply.translate(text, head: nil) { "<\($0)>" }
        XCTAssertEqual(whole, "<\(text)>")
    }
}
