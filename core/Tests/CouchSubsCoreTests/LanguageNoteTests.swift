// SPDX-License-Identifier: AGPL-3.0-only

@testable import CouchSubsCore
import Foundation
import XCTest

/// Dil notu ("In Italian:") konuşan adı değildir, cümleyle çevrilir ve ad olarak korunmaz (#1735). Ortak deneme dosyası
/// Fixtures/language-note.json; Windows LanguageNoteTests.cs ve Android LanguageNoteTest.kt aynı.
final class LanguageNoteTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Split: Decodable { let line: String; let out: String }
        struct Protectable: Decodable { let name: String; let words: [String] }
        let split: [Split]
        let protectable: [Protectable]
    }

    func testLanguageNoteIsNotASpeakerLabel() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("language-note.json")
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        for item in vectors.split {
            let rendered = SubtitleSegmenter.split(item.line).map { $0.translate ? "[\($0.text)]" : $0.text }.joined()
            XCTAssertEqual(rendered, item.out, item.line)
        }
        for item in vectors.protectable {
            XCTAssertEqual(SpeakerNames.protectable(fromLabel: item.name), item.words, item.name)
        }
    }
}
