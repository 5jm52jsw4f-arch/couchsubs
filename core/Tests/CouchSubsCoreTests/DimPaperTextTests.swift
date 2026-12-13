// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import CouchSubsCore

/// #1774 (Lies of P, Windows beta.126): siyah düz panelde soluk gri ince serif yazı (silah özellikleri, eşya açıklaması,
/// tuş çubuğu) ve kâğıt zeminli eğitim kartı otomatik ekran yazısında hiç alan olmuyordu. Gerçek kareler ve beklenenler
/// testdata/frames/ocr/dim-paper-text.json; Windows (DimPaperTextTests.cs) ve Android (DimPaperTextTest.kt) aynı dosyayı okur.
final class DimPaperTextTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Covered: Decodable { let file: String; let menu: Bool?; let card: Bool?; let boxes: [String: [Double]] }
        let subtitle: [Double]
        let covered: [Covered]
        let heldMs: Int
        let held: [String]
        let noCard: [String]
    }

    private func fixture() throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: FrameReplayTests.directory.appendingPathComponent("ocr/dim-paper-text.json")))
    }

    private func detect(_ file: String, subtitle: [Double], samples: Int = 12) throws -> ScreenTextDetector {
        let url = FrameReplayTests.directory.appendingPathComponent(file)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let detector = ScreenTextDetector()
        let region = CropRegion(top: subtitle[1], bottom: subtitle[3], left: subtitle[0], right: subtitle[2])
        for step in 0..<samples { detector.sample(image, now: 1_000 + step * ScreenTextDetector.sampleIntervalMs, excluded: [region]) }
        return detector
    }

    func testDimAndPaperTextGetAreas() throws {
        let fixture = try fixture()
        for frame in fixture.covered {
            let detector = try detect(frame.file, subtitle: fixture.subtitle)
            let areas = detector.areas
            if let menu = frame.menu { XCTAssertEqual(detector.inMenu, menu, "\(frame.file): menü") }
            if frame.card == true { XCTAssertTrue(detector.paperCardSeen, "\(frame.file): kâğıt kartı") }
            for (text, b) in frame.boxes {
                let inside = areas.contains { a in
                    a.region.left <= b[0] + 0.005 && a.region.top <= b[1] + 0.005
                        && a.region.right >= b[2] - 0.005 && a.region.bottom >= b[3] - 0.005
                }
                XCTAssertTrue(inside, "\(frame.file): \"\(text)\" hiçbir alanda değil: "
                    + areas.map { String(format: "[%.3f %.3f %.3f %.3f]", $0.region.left, $0.region.top, $0.region.right, $0.region.bottom) }
                        .joined(separator: " "))
            }
        }
    }

    /// #1774 g1035 (beta.127): kart okunurken hiçbir şey değişmiyor; menü `menuLifeMs` sonunda bitip kartın yazısı
    /// alandan çıkıyordu. Kart göründükçe menü ve kartın alanları sürer.
    func testPaperCardKeepsMenuWhileShown() throws {
        let fixture = try fixture()
        XCTAssertGreaterThan(fixture.heldMs, ScreenTextDetector.menuLifeMs)
        for file in fixture.held {
            let frame = try XCTUnwrap(fixture.covered.first { $0.file == file })
            let detector = try detect(file, subtitle: fixture.subtitle, samples: fixture.heldMs / ScreenTextDetector.sampleIntervalMs)
            XCTAssertTrue(detector.inMenu, "\(file): menü sürmeli")
            let areas = detector.areas
            for (text, b) in frame.boxes {
                let inside = areas.contains { a in
                    a.region.left <= b[0] + 0.005 && a.region.top <= b[1] + 0.005
                        && a.region.right >= b[2] - 0.005 && a.region.bottom >= b[3] - 0.005
                }
                XCTAssertTrue(inside, "\(file): \"\(text)\" \(fixture.heldMs) ms sonra hiçbir alanda değil")
            }
        }
    }

    func testWorldPaperAndDarkScenesAreNoPaperCard() throws {
        let fixture = try fixture()
        for file in fixture.noCard {
            XCTAssertFalse(try detect(file, subtitle: fixture.subtitle).paperCardSeen, file)
        }
    }

    /// Kurallar: siyah panelde soluk yazı karosu; kâğıt zeminde koyu yazı karosu; düz kâğıt olmayan (dokulu) karo değil.
    func testTileRules() {
        var dim = ScreenTextDetector.Measure()
        dim.lit = 12
        dim.dark = 560
        dim.darkSum = 560 * 22
        XCTAssertTrue(ScreenTextDetector.dimText(dim))
        dim.darkSum = 560 * 60
        XCTAssertFalse(ScreenTextDetector.dimText(dim), "koyu zemin siyah değil (sahne)")
        dim.darkSum = 560 * 22
        dim.lit = 5
        XCTAssertFalse(ScreenTextDetector.dimText(dim), "yazı noktası az")
        var paper = ScreenTextDetector.Measure()
        paper.paper = 520
        paper.paperDeviation = 5
        paper.ink = 40
        XCTAssertTrue(ScreenTextDetector.paperText(paper))
        paper.paperDeviation = 20
        XCTAssertFalse(ScreenTextDetector.paperText(paper), "dokulu zemin")
    }
}
