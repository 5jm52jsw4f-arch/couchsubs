// SPDX-License-Identifier: AGPL-3.0-only

import CCouchSubsTTS
import Foundation

/// Pocket TTS Turkish'i telefonda çalıştıran Rust motorunun Swift yüzü. Model bir kez yüklenir (birkaç saniye);
/// her çağrı kendi seri kuyruğunda çalışır, ana iş parçacığını tutmaz. `cancel()` süren cümleyi kısa sürede bitirir.
public final class NaturalVoiceEngine: @unchecked Sendable {
    public struct EngineError: LocalizedError, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// Okunan ses: tek kanal, −1…1.
    public struct Audio: Sendable {
        public let samples: [Float]
        public let sampleRate: Int
        public var duration: Double { sampleRate > 0 ? Double(samples.count) / Double(sampleRate) : 0 }
    }

    private let handle: OpaquePointer
    private let queue = DispatchQueue(label: "com.couchsubs.natural-voice", qos: .userInitiated)
    public let sampleRate: Int

    /// `config`: yerel yollara çevrilmiş ayar dosyası. `quantized`: 8 bit ağırlıklar (az bellekli telefonlar).
    public static func load(config: URL, quantized: Bool) async throws -> NaturalVoiceEngine {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var error: UnsafeMutablePointer<CChar>?
                guard let handle = cs_tts_new(config.path, quantized, &error) else {
                    continuation.resume(throwing: EngineError(message: Self.take(error) ?? "Ses modeli yüklenemedi."))
                    return
                }
                continuation.resume(returning: NaturalVoiceEngine(handle: handle))
            }
        }
    }

    private init(handle: OpaquePointer) {
        self.handle = handle
        sampleRate = Int(cs_tts_sample_rate(handle))
    }

    deinit { cs_tts_free(handle) }

    /// Sesi önceden hazırlar; ilk cümlesi beklemesin.
    public func prepare(voice: URL) async throws {
        try await run {
            var error: UnsafeMutablePointer<CChar>?
            guard cs_tts_prepare_voice(self.handle, voice.path, &error) else {
                throw EngineError(message: Self.take(error) ?? "Ses hazırlanamadı.")
            }
        }
    }

    /// `text`'i `voice` (WAV) sesiyle okur.
    public func synthesize(_ text: String, voice: URL) async throws -> Audio {
        try await withTaskCancellationHandler {
            try await run {
                var samples: UnsafeMutablePointer<Float>?
                var count = 0
                var error: UnsafeMutablePointer<CChar>?
                guard cs_tts_synthesize(self.handle, voice.path, text, &samples, &count, &error), let samples else {
                    throw EngineError(message: Self.take(error) ?? "Cümle seslendirilemedi.")
                }
                defer { cs_tts_free_samples(samples, count) }
                return Audio(samples: Array(UnsafeBufferPointer(start: samples, count: count)), sampleRate: self.sampleRate)
            }
        } onCancel: {
            self.cancel()
        }
    }

    /// Süren cümleyi durdurur (her iş parçacığından).
    public func cancel() { cs_tts_cancel(handle) }

    private func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try body() }) }
        }
    }

    private static func take(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        defer { cs_tts_free_string(pointer) }
        return String(cString: pointer)
    }
}
