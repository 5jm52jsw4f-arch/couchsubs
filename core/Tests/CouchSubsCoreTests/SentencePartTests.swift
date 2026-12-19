// SPDX-License-Identifier: AGPL-3.0-only

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CouchSubsCore
import Foundation
import XCTest

/// Az önce gösterilen satırın cümle sınırından kesilmiş önü ya da sonu yeni satır sayılmaz (GitHub #1735 g1406-1217).
/// Kurallar ortak deneme dosyasından (Fixtures/sentence-part.json; Windows SentencePartTests.cs ve Android
/// SentencePartTest.kt aynı dosyayı okur).
final class SentencePartTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Case: Decodable {
            let name: String
            let previous: String
            let previousBox: [Double]?
            let source: String
            let box: [Double]?
            let reread: Bool
        }
        let cases: [Case]
    }

    private static func box(_ values: [Double]?) -> TextBox? {
        values.map { TextBox(left: $0[0], top: $0[1], right: $0[2], bottom: $0[3]) }
    }

    func testSharedVectors() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("sentence-part.json")
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        XCTAssertFalse(vectors.cases.isEmpty)
        for vector in vectors.cases {
            XCTAssertEqual(SentencePart.isPartReread(vector.source, box: Self.box(vector.box), of: vector.previous,
                                                     previousBox: Self.box(vector.previousBox)), vector.reread, vector.name)
        }
    }

    #if canImport(CoreGraphics)
    /// Günlükteki sıra hatta: tam satır, sonu, tam satır, önü → yalnız tam satır çevrilir; ortalanmış ayrı "Really?" çevrilir.
    @MainActor
    func testPipelineDoesNotRetranslateHalfReads() async throws {
        let full = ("Really? We gotta go!", TextBox(left: 0.35, top: 0.85, right: 0.65, bottom: 0.90))
        let tail = ("We gotta go!", TextBox(left: 0.465, top: 0.85, right: 0.65, bottom: 0.90))
        let head = ("Really?", TextBox(left: 0.35, top: 0.85, right: 0.46, bottom: 0.90))
        let centered = ("Really?", TextBox(left: 0.445, top: 0.85, right: 0.555, bottom: 0.90))
        for hold in [false, true] {
            let halves = try await requested([full, tail, full, head], hold: hold)
            XCTAssertEqual(halves, ["Really? We gotta go!"], "\(hold)")
            let separate = try await requested([full, centered], hold: hold)
            XCTAssertEqual(separate, ["Really? We gotta go!", "Really?"], "\(hold)")
        }
    }

    @MainActor
    private func requested(_ reads: [(String, TextBox)], hold: Bool) async throws -> [String] {
        var time = 0
        let image = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let frames = reads.flatMap { Array(repeating: $0, count: 4) }
        let translator = PartTranslator()
        let pipeline = SubtitlePipeline(reader: PartReader(frames), translator: translator, server: PartSender(), clock: { time })
        pipeline.holdReadings = hold
        for _ in frames {
            await pipeline.process(image, region: CropRegion())
            await pipeline.waitForTranslations()
            time += 150
        }
        return translator.requested
    }
    #endif
}

#if canImport(CoreGraphics)
private final class PartReader: TextReader, @unchecked Sendable {
    var lines: [(String, TextBox)]
    init(_ lines: [(String, TextBox)]) { self.lines = lines }
    func read(_ image: CGImage) throws -> String { lines.first?.0 ?? "" }
    func readLines(_ image: CGImage, deep: Bool) throws -> Reading {
        guard !lines.isEmpty else { return .empty }
        let (text, box) = lines.removeFirst()
        return Reading(lines: [TextLine(text, box: box)])
    }
}
private final class PartSender: SubtitleSending {
    func sendSubtitle(_ text: String, durationMs: Int, box: TextBox?, replaces: Bool) {}
    func clear() {}
}
private final class PartTranslator: TextTranslator {
    var requested: [String] = []
    func translate(_ text: String) async throws -> String {
        requested.append(text)
        return "TR: " + text
    }
}
#endif
