// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// İki altyazı kartına bölünen cümle. GTA 6 uzun cümleyi art arda iki karta bölüyor: "He was a pathetic pussy that
/// couldn't take a bump" / "without shitting his pants.", "Niko: I haven't killed anybody" / "Niko: since 2012." Her kart
/// ayrı çevriliyor, TV'de cümle yarım ("Kimseyi öldürmedim" / "2012'den beri.") görünüyordu (GitHub #1735 g1126, Windows
/// beta.127). Önceki kart cümleyi bitirmeden (nokta, ünlem, soru, üç nokta, tire olmadan) kalktıysa ve hemen ardından gelen
/// kart küçük harfle, bilinen bir İngilizce sözcükle başlıyorsa ikincisi öncekinin devamıdır: iki kart birlikte çevrilir,
/// ikinci kartta cümlenin tamamının Türkçesi görünür. Başka konuşanın kartı (farklı ad) birleşmez. Windows
/// (CardContinuation.cs) ve Android (CardContinuation.kt) aynı kuralı uygular; ortak deneme dosyası card-continuation.json.
public enum CardContinuation {
    /// Önceki kartın ilk gönderilmesinden sonra en çok bu kadar süre içinde gelen kart devam sayılır.
    public static let withinMs = 4000
    /// Birleşen cümlenin en çok uzunluğu.
    static let maxChars = 300

    /// `source` kartı `shown` kartının süren cümlesiyse önüne eklenecek metin (öncekinin adsız, tek satır cümlesi); değilse nil.
    public static func leadIn(source: String, shown: String) -> String? {
        let before = SpeakerPrefix.split(shown)
        let after = SpeakerPrefix.split(source)
        if let before, let after, before.name.lowercased() != after.name.lowercased() { return nil }
        let head = flat(before?.body ?? shown)
        let tail = flat(after?.body ?? source)
        guard !head.isEmpty, !tail.isEmpty, head.count + tail.count + 1 <= maxChars else { return nil }
        let end = head.reversed().drop(while: { "\"'”’".contains($0) })
        guard let last = end.first, last.isLetter || last.isNumber || last == "," else { return nil }
        if head.hasSuffix(",,") { return nil }
        guard let first = tail.first, first.isLetter, first.isLowercase else { return nil }
        let word = String(tail.prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" })).lowercased()
        guard word.count >= 2, OcrLetters.knownWords.contains(word) || OcrLetters.knownWords.contains(word.filter(\.isLetter))
        else { return nil }
        // Önceki kartın sonunun yeniden okunuşu devam değildir.
        let a = TextMatch.normalize(head)
        let b = TextMatch.normalize(tail)
        if b.isEmpty || a.contains(b) { return nil }
        return head
    }

    /// Kartın birleşmiş cümlesi: önceki kartla birleştiyse adı (varsa) ve iki kartın tek satır cümlesi.
    public static func cardText(_ source: String, leadIn: String?) -> String {
        guard let leadIn else { return source }
        let split = SpeakerPrefix.split(source)
        let sentence = "\(leadIn) \(flat(split?.body ?? source))"
        return split.map { "\($0.name): \(sentence)" } ?? sentence
    }

    /// Satırları tek satıra indirilmiş metin.
    static func flat(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}
