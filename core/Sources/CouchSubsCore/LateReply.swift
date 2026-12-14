// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Ekrandaki altyazının altına sonradan gelen başka konuşanın satırı. GTA 6 aynı anda konuşan iki kişiyi (ya da konuşma ile
/// polis telsizini) alt alta gösterir; üstteki satır virgülle bitince ("Possible suspects spotted leaving Peacock Bay," /
/// "No. But it's not like she has a lot of options."; "Her and Abe were supposed to keep it all anonymous," / "I want every
/// road flooded…") alttaki satır sarma sayılıp üstteki cümleye ekleniyor, TV'de iki kişinin sözü tek cümle olarak
/// görünüyordu (GitHub #1735 g1250/g1317, Windows beta.127). Sarılan satırlar ekrana birlikte gelir; üstteki satır tek başına
/// okunup çevrildikten sonra altına büyük harfle başlayan satır geldiyse bu sarma değil yeni sözdür. Yalnız virgülle biten
/// üst satırda (cümle sonundan sonra `SubtitleSegmenter.startsReply` zaten ayırıyor). İki parça ayrı çevrilir, arada satır
/// sonu kalır. Windows (LateReply.cs) ve Android (LateReply.kt) aynı kuralı uygular; ortak deneme dosyası late-reply.json.
public enum LateReply {
    /// Üst satırın tek başına gösterilmesinden sonra en çok bu kadar süre içinde gelen satır yeni söz sayılır.
    public static let withinMs = 3000

    /// `source` ekrandaki `shown` satırlarıyla başlayıp altına büyük harfle başlayan yeni satır ekliyorsa üstteki satır
    /// sayısı; değilse nil.
    public static func headLines(source: String, shown: String) -> Int? {
        let upper = lines(shown)
        let all = lines(source)
        guard !upper.isEmpty, all.count > upper.count, Array(all.prefix(upper.count)) == upper else { return nil }
        var end = upper[upper.count - 1]
        while let last = end.last, "\"'”’)]".contains(last) { end.removeLast() }
        guard end.hasSuffix(","), !end.hasSuffix(",,") else { return nil }
        let next = all[upper.count].drop(while: { "\"'“‘¿¡".contains($0) })
        guard let first = next.first, first.isLetter, first.isUppercase else { return nil }
        return upper.count
    }

    /// Çevrilecek metnin üstteki `head` satırı ve alttaki yeni söz; satır sayısı yetmiyorsa nil.
    public static func parts(_ input: String, head: Int) -> (head: String, tail: String)? {
        let all = lines(input)
        guard head > 0, all.count > head else { return nil }
        return (all.prefix(head).joined(separator: "\n"), all.dropFirst(head).joined(separator: "\n"))
    }

    /// `head` verilmişse iki parça ayrı çevrilip satır sonuyla birleşir; değilse metin olduğu gibi çevrilir.
    public static func translate(_ input: String, head: Int?, with translate: (String) async throws -> String) async throws -> String {
        guard let head, let (upper, lower) = parts(input, head: head) else { return try await translate(input) }
        let first = try await translate(upper)
        let second = try await translate(lower)
        return first + "\n" + second
    }

    private static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
