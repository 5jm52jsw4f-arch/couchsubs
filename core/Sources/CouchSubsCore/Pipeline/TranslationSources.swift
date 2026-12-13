// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Altyazı satırlarının nereden geldiğinin `windowMs`'lik özeti (CS-UPX35S: "hazır paket varken çeviri bozuk" bildirimi
/// günlükte tek bakışta görülsün). Pencere dolunca tek satır yazılır:
/// `çeviri kaynakları (30 sn): 12 satır; paket 8, önbellek 1, sözlük 0, aslı 1, motor 2 (apple 2); motora giden: "…", "…"`.
/// Motora giden ilk `samples` satırın ilk `excerptLength` karakteri yazılır (oyunun metni; kişisel veri yok). İş parçacığı
/// güvenli. Windows (TranslationSources.cs) ve Android (TranslationSources.kt) aynı biçim.
public final class TranslationSources: @unchecked Sendable {
    public static let windowMs = 30_000
    public static let samples = 3
    public static let excerptLength = 40
    public static let pack = "paket"
    public static let cache = "önbellek"
    public static let glossary = "sözlük"
    public static let original = "aslı"
    public static let engine = "motor"
    /// Özetteki sıra; motor en sonda, adları ardından ayraç içinde.
    private static let origins = [pack, cache, glossary, original, engine]

    private let window: Int
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private var engines: [(name: String, count: Int)] = []
    private var sent: [String] = []
    private var start: Int?
    private var unused: String?
    private var unusedNoted = false

    /// Paketlerin neden kullanılmadığı (`PackLogSummary.unusedReason`); verilirse paket 0 olan ilk özetin sonuna bir kez
    /// eklenir: `…; paketler kullanılmıyor: oyun dili Japonca (paketler yalnız İngilizce oyunda)` (CS-23K2TN).
    public var packsUnused: String? {
        get { lock.withLock { unused } }
        set { lock.withLock { if newValue != unused { unused = newValue; unusedNoted = false } } }
    }

    public init(windowMs: Int = TranslationSources.windowMs) {
        window = windowMs
    }

    /// Gösterilen bir satır; pencere dolduysa yazılacak özet satırı döner (içinde bu satır da vardır).
    public func record(origin: String, engine: String?, source: String, at now: Int) -> String? {
        lock.withLock {
            let begun = start ?? now
            start = begun
            counts[origin, default: 0] += 1
            if origin == Self.engine {
                if let engine {
                    if let index = engines.firstIndex(where: { $0.name == engine }) { engines[index].count += 1 }
                    else { engines.append((engine, 1)) }
                }
                if sent.count < Self.samples { sent.append(Self.excerpt(source)) }
            }
            guard now - begun >= window else { return nil }
            var line = summary(seconds: (now - begun) / 1000)
            if (counts[Self.pack] ?? 0) == 0, let unused, !unusedNoted {
                unusedNoted = true
                line += "; " + unused
            }
            counts.removeAll()
            engines.removeAll()
            sent.removeAll()
            start = nil
            return line
        }
    }

    private func summary(seconds: Int) -> String {
        let total = counts.values.reduce(0, +)
        let parts = Self.origins.map { "\($0) \(counts[$0] ?? 0)" }.joined(separator: ", ")
        let named = engines.isEmpty ? "" : " (" + engines.map { "\($0.name) \($0.count)" }.joined(separator: ", ") + ")"
        let samples = sent.isEmpty ? "" : "; motora giden: " + sent.map { "\"\($0)\"" }.joined(separator: ", ")
        return "çeviri kaynakları (\(seconds) sn): \(total) satır; \(parts)\(named)\(samples)"
    }

    /// Satırın ilk `excerptLength` karakteri (satır sonları boşluk, tırnak kesmeye döner).
    public static func excerpt(_ source: String) -> String {
        let flat = source.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
            .trimmingCharacters(in: .whitespaces)
        return flat.count > excerptLength ? String(flat.prefix(excerptLength)) + "…" : flat
    }
}
