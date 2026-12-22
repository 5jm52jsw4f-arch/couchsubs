// SPDX-License-Identifier: AGPL-3.0-only

import CouchSubsCore
import CryptoKit
import Foundation
import NaturalVoice

/// Telefonda "Doğal" dublaj: masaüstündeki Pocket TTS Turkish (wite-tech, CC BY 4.0) sesleri cihaz üzerinde, Kyutai'nin
/// pocket-tts çalışma ortamıyla (mobile/tts) okunur. Model ilk kullanımda indirilir (~440 MB, özetler doğrulanır;
/// Mac DubbingModelStore ile aynı dosyalar ve kurallar). Model yüklenemez ya da cümle okunamazsa PhoneDubber o cümleyi
/// telefonun kendi sesiyle ("Hızlı") okur.
@MainActor
final class NaturalDubbing: ObservableObject {
    @Published private(set) var isReady = NaturalDubbingStore.isReady
    /// İndirme sürerken 0…1.
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?

    private var engine: NaturalVoiceEngine?
    private var loading: Task<NaturalVoiceEngine, Error>?
    private var download: Task<Void, Never>?

    /// 6 GB'tan az belleği olan telefonlarda 8 bit ağırlıklar (denemede ~870 MB yerine ~650 MB bellek, daha yavaş).
    static var useQuantized: Bool { ProcessInfo.processInfo.physicalMemory < 6 * 1024 * 1024 * 1024 }

    func startDownload() {
        guard download == nil, !isReady else { return }
        error = nil
        progress = 0
        download = Task {
            do {
                try await NaturalDubbingStore.download { [weak self] value in self?.progress = value }
                isReady = true
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            progress = nil
            download = nil
        }
    }

    func remove() {
        download?.cancel()
        download = nil
        loading?.cancel()
        loading = nil
        engine = nil
        NaturalDubbingStore.remove()
        isReady = false
        progress = nil
    }

    /// Modeli (ilk çağrıda) yükler ve cümleyi okur.
    func synthesize(_ line: SpokenLine, voice: DubbingVoice) async throws -> SpeechAudio {
        let engine = try await ready()
        let text = SpeechText.prepare(line.turkish, emotion: SpeechEmotion.guess(english: line.english))
        let audio = try await engine.synthesize(text, voice: NaturalDubbingStore.voiceFile(voice))
        return SpeechAudio(samples: audio.samples, sampleRate: audio.sampleRate).tightened()
    }

    /// Ayarlardaki "Dinle" için deneme cümlesi.
    func preview(_ voice: DubbingVoice) async throws -> SpeechAudio {
        let engine = try await ready()
        let audio = try await engine.synthesize("Merhaba, oyundaki karakterleri Türkçe seslendireceğim.",
                                                voice: NaturalDubbingStore.voiceFile(voice))
        return SpeechAudio(samples: audio.samples, sampleRate: audio.sampleRate).tightened()
    }

    /// Süren cümleyi keser (yeni altyazı geldi).
    func cancel() { engine?.cancel() }

    /// Bellek uyarısından sonra bir süre doğal ses kullanılmaz (model hemen yeniden yüklenip belleği yine doldurmasın).
    private var pausedUntil = Date.distantPast
    static let memoryPause: TimeInterval = 120

    /// Doğal ses şu an kullanılabilir mi (indirilmiş, bellek uyarısı beklemesinde değil).
    var isUsable: Bool { isReady && Date() >= pausedUntil }

    func memoryWarning() {
        guard engine != nil || loading != nil else { return }
        unload()
        pausedUntil = Date().addingTimeInterval(Self.memoryPause)
    }

    /// Dublaj kapanınca ya da "Hızlı" seçilince model bırakılır; gerektiğinde yeniden yüklenir.
    func unload() {
        loading?.cancel()
        loading = nil
        engine = nil
    }

    private func ready() async throws -> NaturalVoiceEngine {
        if let engine { return engine }
        guard isReady else { throw NaturalVoiceEngine.EngineError(message: String(localized: "The voices are downloaded once (440 MB).")) }
        if let loading { return try await loading.value }
        let task = Task { try await NaturalVoiceEngine.load(config: NaturalDubbingStore.config, quantized: Self.useQuantized) }
        loading = task
        defer { loading = nil }
        let loaded = try await task.value
        engine = loaded
        return loaded
    }
}

/// Model dosyaları: Application Support/dubbing/<sürüm>/ (Mac DubbingModelStore ile aynı düzen). Sürüm değişince eski
/// klasör silinir. iCloud yedeğine alınmaz (yeniden indirilebilir, 440 MB).
enum NaturalDubbingStore {
    enum StoreError: LocalizedError {
        case download(String), corrupt(String)

        var errorDescription: String? {
            switch self {
            case .download(let name): String(localized: "Could not download \(name). Check the internet connection and try again.")
            case .corrupt(let name): String(localized: "\(name) was damaged while downloading. Try again.")
            }
        }
    }

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dubbing", isDirectory: true)
    }
    static var directory: URL { root.appendingPathComponent(DubbingModel.revision, isDirectory: true) }
    static var config: URL { directory.appendingPathComponent("couchsubs.yaml") }
    private static var marker: URL { directory.appendingPathComponent(".ready") }

    static func voiceFile(_ voice: DubbingVoice) -> URL {
        directory.appendingPathComponent("voices/\(voice.rawValue).wav")
    }

    static var isReady: Bool { FileManager.default.fileExists(atPath: marker.path) }

    static func download(progress: @escaping @MainActor (Double) -> Void) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory.appendingPathComponent("voices"), withIntermediateDirectories: true)
        var root = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        for old in (try? manager.contentsOfDirectory(at: self.root, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != DubbingModel.revision {
            try? manager.removeItem(at: old)
        }

        let total = Double(DubbingModel.totalBytes)
        var done: Int64 = 0
        for file in DubbingModel.files {
            try Task.checkCancellation()
            let target = directory.appendingPathComponent(file.name)
            if let size = try? manager.attributesOfItem(atPath: target.path)[.size] as? Int64, size == file.bytes,
               try sha256(of: target) == file.sha256 {
                done += file.bytes
                await progress(Double(done) / total)
                continue
            }
            let base = done
            let temporary: URL
            do {
                temporary = try await FileDownload.run(file.url) { written in
                    Task { @MainActor in progress(Double(base + written) / total) }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw StoreError.download(file.name)
            }
            guard try sha256(of: temporary) == file.sha256 else {
                try? manager.removeItem(at: temporary)
                throw StoreError.corrupt(file.name)
            }
            try? manager.removeItem(at: target)
            try manager.moveItem(at: temporary, to: target)
            done += file.bytes
        }

        let original = try String(contentsOf: directory.appendingPathComponent("config.yaml"), encoding: .utf8)
        try DubbingModel.localConfig(from: original, directory: directory).write(to: config, atomically: true, encoding: .utf8)
        try Data().write(to: marker)
        await progress(1)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// İlerlemesi izlenebilen tek dosya indirmesi (Mac DubbingModelStore'daki Downloader ile aynı).
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var reported: Int64 = 0

    private init(onProgress: @escaping @Sendable (Int64) -> Void) {
        self.onProgress = onProgress
    }

    static func run(_ url: URL, onProgress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let download = FileDownload(onProgress: onProgress)
        let session = URLSession(configuration: .default, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.continuation = continuation
                session.downloadTask(with: url).resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten - reported >= 2 << 20 || totalBytesWritten == totalBytesExpectedToWrite else { return }
        reported = totalBytesWritten
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
            try FileManager.default.moveItem(at: location, to: kept)
            continuation?.resume(returning: kept)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        continuation?.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : error)
        continuation = nil
    }
}
