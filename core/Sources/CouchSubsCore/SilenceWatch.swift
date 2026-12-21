// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Sessizlik bekçisi: altyazı alanında konuşmaya benzeyen satır (`isSpeech`) `silenceMs` boyunca okunup hiçbir çeviri
/// gönderilmediyse o satır süzgeçler atlanarak doğrudan çevrilir. En çok `silenceMs`'de bir satır gönderir; aynı satırı
/// bir kez. Kullanıcı bildirimleri (iPhone 1.0.6, Mac beta.80, 2026-11-22): bir süzgeç altyazıyı sessizce tutunca bütün
/// oturum hiçbir satır çevrilmiyordu. İlke: fazladan bir HUD çevirisi kabul, diyaloğun kaybolması kabul değil. Windows
/// (SilenceWatch.cs) ve Android (SilenceWatch.kt) aynı kuralları uygular.
public struct SilenceWatch: Equatable {
    public static let silenceMs = 10_000
    /// Konuşma sayılmak için en az bu kadar sözcük.
    static let minWords = 3
    /// Rakam taşıyan satır ancak bu kadar sözcükle konuşma sayılır (sayaç, para, saat gibi HUD yazıları geçmesin).
    static let digitWords = 5
    /// Açık zeminde koyu yazı sayılıp atılan satır son atılışından bu kadar süre bekçiye aday olmaz (`paper`).
    public static let paperHoldMs = 30_000
    /// Okunuşu bu oranda benzeyen satır aynı kâğıt yazısı sayılır (`SceneTextMemory.similarity` ile aynı).
    static let paperSimilarity = 0.75

    private var since: Int?
    private var lastFired: Int?
    private var done: Set<String> = []
    private var paperLines: [String: Int] = [:]

    public init() {}

    /// Hat bir çeviri gönderdi: sessizlik bitti.
    mutating func sent() { since = nil }

    /// Okunan satırlardan çevrilmesi gereken (süre dolduysa); yoksa nil.
    mutating func due(_ lines: [String], at time: Int) -> String? {
        paperLines = paperLines.filter { time - $0.value <= Self.paperHoldMs && time >= $0.value }
        let speech = lines.filter { Self.isSpeech($0) && !done.contains(TextMatch.normalize($0)) && !onPaper($0) }
        guard let candidate = speech.max(by: { $0.count < $1.count }) else {
            since = nil
            return nil
        }
        guard let start = since else {
            since = time
            return nil
        }
        guard time - start >= Self.silenceMs, lastFired.map({ time - $0 >= Self.silenceMs }) ?? true else { return nil }
        return candidate
    }

    /// Satır gönderildi; aynı satır yeniden gönderilmez, bekçi yeniden `silenceMs` bekler.
    mutating func fired(_ text: String, at time: Int) {
        done.insert(TextMatch.normalize(text))
        lastFired = time
        since = time
    }

    /// Açık zeminde koyu yazı (`InkTone`: yükleme ekranının kâğıdı, duvardaki ilan) sayılıp atılan satırlar (#1913, Metro
    /// 2033 Redux): yükleme ekranındaki ipucu paragrafı her karede kâğıt yazısı sayılıp atılıyordu; 10 sn sonra satırlar
    /// sabit satır (HUD) süzgecine geçince bekçi tutanı "sabit satır" sanıp paragrafın tek satırını ("ideal criteria are
    /// disposed of.") altyazı diye çevirtiyordu. Bu satırlar `paperHoldMs` boyunca aday olmaz. Oyunun altyazısı koyu yazıysa
    /// `DarkInkStyle` InkTone'u kapatır ve `forgetPaper` çağrılır. Windows (Paper) ve Android (paper) aynı.
    mutating func paper(_ lines: [String], at time: Int) {
        for line in lines {
            let key = TextMatch.normalize(line)
            if !key.isEmpty { paperLines[key] = time }
        }
    }

    /// Oyunun altyazısı koyu yazı sayıldı: kâğıt yazısı diye tutulan satırlar unutulur.
    mutating func forgetPaper() { paperLines.removeAll() }

    private func onPaper(_ line: String) -> Bool {
        guard !paperLines.isEmpty else { return false }
        let key = TextMatch.normalize(line)
        return paperLines.keys.contains { $0 == key || TextMatch.isSimilar(key, $0, threshold: Self.paperSimilarity) }
    }

    /// Konuşmaya benzeyen satır: en az üç sözcük, küçük harf içerir ve cümle sonu noktalamasıyla biter ya da konuşan
    /// adıyla başlar. Tek sözcük, BÜYÜK HARF etiket ve rakamlı kısa HUD yazısı geçmez.
    public static func isSpeech(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(whereSeparator: \.isWhitespace).count
        guard words >= minWords, text.contains(where: \.isLowercase) else { return false }
        if text.contains(where: \.isNumber), words < digitWords { return false }
        return SubtitleStabilizer.endsSentence(text) || SpeakerPrefix.split(text) != nil
    }

    /// Konuşma satırı (sözcük sınırı yok): küçük harf içerir ve cümle sonu ya da yarım cümle noktalamasıyla (, - — : ;)
    /// biter ya da konuşan adıyla başlar. "Tabii.", "N'aber, Jay?", "Of, siktir-" geçer; BÜYÜK HARF menü etiketi
    /// ("RESTORE DEFAULT"), noktalamasız menü/HUD yazısı ("Resume Game", "1.00km") geçmez. Menü sırasında bekletilen
    /// satırların menü kapanınca gönderilmesi ve okunan altyazının menü algısını bitirmesi bunu kullanır (#1240; Windows
    /// ve Android aynı).
    public static func isSpokenLine(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: \.isLowercase) else { return false }
        if SpeakerPrefix.split(text) != nil { return true }
        let words = text.split(whereSeparator: \.isWhitespace).count
        if text.contains(where: \.isNumber), words < minWords { return false }
        var end = Substring(text)
        while let last = end.last, "\"'”’»)]".contains(last) { end = end.dropLast() }
        return SubtitleStabilizer.endsSentence(text) || (end.last.map { ",-–—:;".contains($0) } ?? false)
    }
}
