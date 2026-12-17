// SPDX-License-Identifier: AGPL-3.0-only

@testable import CouchSubsCore
import Foundation
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// İki altyazı kartına bölünen cümle birlikte çevrilir (GitHub #1735 g1126). Kurallar ortak deneme dosyasından
/// (Fixtures/card-continuation.json; Windows CardContinuationTests.cs ve Android CardContinuationTest.kt aynı).
final class CardContinuationTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Case: Decodable { let shown: String; let source: String; let leadIn: String?; let shownLead: String? }
        let cases: [Case]
    }

    func testLeadIn() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("card-continuation.json")
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        for vector in vectors.cases {
            XCTAssertEqual(CardContinuation.leadIn(source: vector.source, shown: vector.shown, shownLead: vector.shownLead), vector.leadIn, vector.source)
        }
    }

    #if canImport(CoreGraphics)
    private final class Reader: TextReader, @unchecked Sendable {
        var texts: [String]
        init(_ texts: [String]) { self.texts = texts }
        func read(_ image: CGImage) throws -> String { texts.isEmpty ? "" : texts.removeFirst() }
    }
    private final class Sender: SubtitleSending {
        var sent: [String] = []
        func sendSubtitle(_ text: String, durationMs: Int, box: TextBox?, replaces: Bool) { sent.append(text) }
        func clear() {}
    }
    private final class Translator: TextTranslator {
        var requested: [String] = []
        func translate(_ text: String) async throws -> String {
            requested.append(text)
            return "Çeviri \(requested.count)."
        }
    }

    @MainActor
    private func replay(_ cards: [String], gap: Int = 150) async -> (Translator, Sender) {
        let frames = cards.flatMap { [$0, $0, $0, ""] }
        var time = 0
        let translator = Translator()
        let sender = Sender()
        let image = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let pipeline = SubtitlePipeline(reader: Reader(frames), translator: translator, server: sender, clock: { time })
        pipeline.holdReadings = false
        for index in frames.indices {
            await pipeline.process(image, region: CropRegion())
            await pipeline.waitForTranslations()
            time += frames[index].isEmpty ? gap : 150
        }
        return (translator, sender)
    }

    /// Niko sahnesi (g1126): ikinci kart cümlenin tamamıyla çevrilir; başka konuşanın kartı ve geç gelen kart birleşmez.
    @MainActor
    func testSecondCardIsTranslatedWithTheFirst() async {
        let (translator, sender) = await replay(["Niko: I haven't killed anybody", "Niko: since 2012."])
        XCTAssertEqual(translator.requested, ["I haven't killed anybody", "I haven't killed anybody since 2012."])
        XCTAssertEqual(sender.sent, ["Niko: Çeviri 1.", "Niko: Çeviri 2."])

        let (other, _) = await replay(["Niko: I haven't killed anybody", "Giorgio: since 2012."])
        XCTAssertEqual(other.requested, ["I haven't killed anybody", "since 2012."])

        let (late, _) = await replay(["I haven't killed anybody", "since 2012."], gap: 5000)
        XCTAssertEqual(late.requested, ["I haven't killed anybody", "since 2012."])
    }

    /// Telefon görüşmesi (g1035-1217): tam cümle olan kartlar ayrı çevrilir, önceki kart yeniden gösterilmez; zincir büyümez.
    @MainActor
    func testPhoneCallCardsAreNotRepeated() async {
        let cards = ["Hey, buddy, I was just thinking.", "You remember that time we went out to the Rusty", "and I met that bachelorette party", "and I got all kinds of fucked up and got a tattoo."]
        let (call, _) = await replay(cards)
        XCTAssertEqual(call.requested, cards)

        let (chain, _) = await replay(["He was a pathetic pussy", "without shitting his pants", "since 2012."])
        XCTAssertEqual(chain.requested, ["He was a pathetic pussy", "He was a pathetic pussy without shitting his pants", "without shitting his pants since 2012."])
    }
    #endif
}
