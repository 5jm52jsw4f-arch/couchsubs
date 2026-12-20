// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// İki altyazı kartına bölünen cümle. GTA 6 uzun cümleyi art arda iki karta bölüyor: "He was a pathetic pussy that
/// couldn't take a bump" / "without shitting his pants.", "Niko: I haven't killed anybody" / "Niko: since 2012." Her kart
/// ayrı çevriliyor, TV'de cümle yarım ("Kimseyi öldürmedim" / "2012'den beri.") görünüyordu (GitHub #1735 g1126, Windows
/// beta.127). Önceki kart cümleyi bitirmeden (nokta, ünlem, soru, üç nokta, tire olmadan) kalktıysa ve hemen ardından gelen
/// kart küçük harfle, bilinen bir İngilizce sözcükle başlıyorsa ikincisi öncekinin devamıdır: iki kart birlikte çevrilir,
/// ikinci kartta cümlenin tamamının Türkçesi görünür. Başka konuşanın kartı (farklı ad) birleşmez. Windows
/// (CardContinuation.cs) ve Android (CardContinuation.kt) aynı kuralı uygular; ortak deneme dosyası card-continuation.json.
/// Tek başına anlamlı cümle ("and I met that bachelorette party", "but I know you didn't plan on seeing me.") birleşmez ve
/// zincir büyümez (yalnız hemen önceki kart eklenir): telefon görüşmesinde üç kartın her birinde önceki kartların Türkçesi
/// yeniden gösteriliyordu (GitHub #1735 g1035-1217, Windows beta.129).
public enum CardContinuation {
    /// Önceki kartın ilk gönderilmesinden sonra en çok bu kadar süre içinde gelen kart devam sayılır.
    public static let withinMs = 4000
    /// Birleşen cümlenin en çok uzunluğu.
    static let maxChars = 300

    private static let connectives: Set<String> = ["and", "but", "so", "or", "then", "because", "cause", "plus", "yet"]
    private static let openers: Set<String> = ["now", "then", "maybe", "really", "if", "when", "yeah"]
    private static let subjects: Set<String> = ["i", "you", "he", "she", "it", "we", "they", "there"]
    /// Yalnız kısaltmayla ("that's", "what's") özne sayılanlar; "that you..." yan cümledir.
    private static let contractedSubjects: Set<String> = ["that", "this", "what", "who", "everybody", "everyone", "nobody", "somebody", "someone"]
    private static let contractions: Set<String> = ["m", "re", "s", "ve", "ll", "d"]

    /// `source` kartı `shown` kartının süren cümlesiyse önüne eklenecek metin (öncekinin adsız, tek satır cümlesi); değilse nil.
    /// `shownLead`: önceki kartın kendi önüne eklenmiş metin; `source` aynı kartın uzamış ya da yeniden okunuşuysa o kullanılır.
    public static func leadIn(source: String, shown: String, shownLead: String? = nil) -> String? {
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
        if b.isEmpty { return nil }
        // Aynı kart uzadı ya da harf farkıyla yeniden okundu: kendi önüne eklenmez.
        if b.contains(a) || TextMatch.isSimilar(a, b) { return shownLead }
        if a.contains(b) || standsAlone(tail, after: head) || looksGarbled(tail) { return nil }
        return head
    }

    /// Kart bozuk okunmuş mu: ilk üç parçasından biri tek küçük harf kırıntısı ("a", "i" değil) ya da en az iki tümü büyük
    /// harfli sözcük taşıyor ("Go to the" / "in r HOO, WOW"; #1735 g1211-1220). Windows ve Android aynı.
    static func looksGarbled(_ tail: String) -> Bool {
        let parts = tail.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:…\"'")) }
        if parts.prefix(3).contains(where: { $0.count == 1 && $0.first!.isLowercase && $0 != "a" && $0 != "i" }) { return true }
        return parts.filter { $0.count >= 2 && $0.allSatisfy { $0.isLetter && $0.isUppercase } && $0 != "OK" }.count >= 2
    }

    /// Kart kendi öznesiyle başlayan tam cümle mi: bağlaç + özne ("and I met", "but now you've gotta") ya da virgülle biten
    /// karttan sonra özne ("we're gonna have to").
    static func standsAlone(_ tail: String, after head: String) -> Bool {
        let words = tail.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ").map(String.init)
        var index = 0
        if connectives.contains(words[0]) {
            index = 1
            if words.count > 1, openers.contains(words[1].hasSuffix(",") ? String(words[1].dropLast()) : words[1]) { index = 2 }
        } else if !head.hasSuffix(",") {
            return false
        }
        guard words.count > index + 1, words[index + 1].contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        if words[index] == "y'all" { return true }
        let parts = words[index].split(separator: "'", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 { return subjects.contains(parts[0]) }
        return contractions.contains(parts[1]) && subjects.contains(parts[0])
            || parts[1] == "s" && contractedSubjects.contains(parts[0])
    }

    /// Satırları tek satıra indirilmiş metin.
    static func flat(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}
