// SPDX-License-Identifier: AGPL-3.0-only

@testable import CouchSubsCore
import Foundation
import XCTest

/// Bağlamla giden kısa satıra bağlamın çevirisini döndüren sahte DeepL: bağlam varken "Giorgio!" için uzun bir
/// cümle döner (#1735 g1605), bağlamsız istekte "[tr] cümle".
private final class EchoingDeepL: URLProtocol {
    nonisolated(unsafe) static var bodies: [[String: Any]] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        Self.bodies.append(body)
        let texts = body["text"] as? [String] ?? []
        let context = body["context"] as? String
        let replies = texts.map { text in
            context != nil && text == "Giorgio!" ? "Binanın diğer tarafında olduğunu söyledi." : "[tr] " + text
        }
        let reply = try! JSONSerialization.data(withJSONObject: ["translations": replies.map { ["text": $0] }])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EchoingDeepL.self]
        return URLSession(configuration: configuration)
    }
}

private final class Local: TextTranslator {
    func translate(_ text: String) async throws -> String { "yerel: " + text }
}

/// GitHub #1735 g1605: DeepL çok kısa satırda ("Giorgio!") bağlamdaki öteki konuşmayı çevirip döndürüyordu; yanıt
/// önbellekte kalıp "Lucia: Giorgio!" ekranda başka bir konuşma olarak görünüyordu. Kurallar ortak deneme dosyasından
/// (Fixtures/context-echo.json; Windows ContextEchoTests.cs ve Android ContextEchoTest.kt aynı).
final class ContextEchoTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Case: Decodable { let source: String; let translation: String; let suspect: Bool }
        let cases: [Case]
    }

    override func setUp() {
        EchoingDeepL.bodies = []
    }

    func testFixture() throws {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("context-echo.json")
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        for vector in vectors.cases {
            XCTAssertEqual(ContextEcho.isSuspect(source: vector.source, translation: vector.translation), vector.suspect,
                           "\(vector.source) → \(vector.translation)")
        }
    }

    func testShortLineIsAskedAgainWithoutContext() async throws {
        let cache = TranslationCache()
        let translator = DeepLTranslator(key: "abc:fx", fallback: Local(), session: EchoingDeepL.session(), cache: cache,
                                         glossary: .builtInOnly())
        _ = try await translator.translate("He said it was on the other side of the building.")
        let result = try await translator.translate("Giorgio!")
        XCTAssertEqual(result, "[tr] Giorgio!")
        XCTAssertEqual(EchoingDeepL.bodies.count, 3)
        XCTAssertNotNil(EchoingDeepL.bodies[1]["context"])
        XCTAssertNil(EchoingDeepL.bodies[2]["context"])
        XCTAssertEqual(EchoingDeepL.bodies[2]["text"] as? [String], ["Giorgio!"])
        XCTAssertEqual(cache.value(for: "Giorgio!"), "[tr] Giorgio!")
    }

    func testStaleEchoInTheCacheIsTranslatedAgain() async throws {
        let cache = TranslationCache()
        // beta.127'nin önbelleğe yazdığı bozuk kayıt (#1735 g1605).
        cache.store("Binanın diğer tarafında olduğunu söyledi.", for: "Giorgio!")
        let translator = DeepLTranslator(key: "abc:fx", fallback: Local(), session: EchoingDeepL.session(), cache: cache,
                                         glossary: .builtInOnly())
        let result = try await translator.translate("Lucia: Giorgio!")
        XCTAssertEqual(result, "Lucia: [tr] Giorgio!")
        XCTAssertEqual(EchoingDeepL.bodies.count, 1)
        // Doğru çeviri önbellekte de duruyor.
        let again = try await translator.translate("Lucia: Giorgio!")
        XCTAssertEqual(again, "Lucia: [tr] Giorgio!")
        XCTAssertEqual(EchoingDeepL.bodies.count, 1)
    }
}
