// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Az önce gösterilen satırın cümle sınırından kesilmiş önü ya da sonu. GTA 6 çatışmalarında altyazı kalabalık ve hareketli
/// sahnenin üstünde durur; yazı tanıma bir iki karede satırın yalnız bir cümlesini okur. Kullanıcı bildirimi (GitHub #1735
/// g1406-1217, Windows beta.129): "Really? We gotta go!" ardından "We gotta go!" ve "Really?", "Don't! Just don't! Why would
/// you kill me! I'm nice!" ardından (araya "They went in there!" girmişken) aynısı ve "Don't!" yeni satır sayılıp TV'de ayrı
/// ayrı yeniden gösteriliyordu; tam satır hemen geri geliyordu. Okuma tek satırdır, konuşan adı taşımaz ve önceki satırın
/// (adı atılmış) cümlelerinin baştan ya da sondan bir kısmıdır ya da cümlelerin aynısıdır; tam satırdaki yerinde durur: önü
/// tam satırın sol kenarında, sonu sağ kenarında (ekranın ortasına göre simetrik kutuda tam satırı kaplar; oyunun ayrı
/// söylediği kısa replik ortalanır, dar kalır). Cümle
/// ortasından kesilen parça ("I swear to God, you kill me!" / "You kill me!"), başa sözcük eklenmiş okuma ve yeri bilinmeyen
/// okuma yenidir. Süre, yer ve bölgenin temizlenmediği şartını hat koyar. Windows (SentencePart.IsPartReread) ve Android
/// (SentencePart.isPartReread) aynı; örnekler Fixtures/sentence-part.json.
public enum SentencePart {
    /// Önü ya da sonu, ortalanmış kutuda tam satırın kenarından en çok bu kadar (önceki satırın genişliğine oranla) uzakta
    /// olabilir.
    static let edgeShare = 0.1

    public static func isPartReread(_ source: String, box: TextBox?, of previous: String, previousBox: TextBox?) -> Bool {
        guard let box, let previousBox, !source.contains("\n"), !previous.contains("\n"),
              SpeakerPrefix.split(source) == nil,
              box.top < previousBox.bottom, previousBox.top < box.bottom else { return false }
        let part = TextMatch.normalize(source)
        guard part.contains(where: \.isLetter) else { return false }
        let named = SpeakerPrefix.split(previous)
        let sentences = Self.sentences(named?.body ?? previous)
        guard !sentences.isEmpty else { return false }
        let whole = TextMatch.normalize(sentences.joined(separator: " "))
        // Hat kutuyu ekranın ortasına göre simetrik yapar (`centeredOnScreen`): ortalanmış satırın yarım okunuşu da tam
        // satırın kutusuna döner, oyunun ayrı söylediği kısa replik dar kalır.
        let own = box.centeredOnScreen()
        let full = previousBox.centeredOnScreen()
        let tol = max(0.005, (full.right - full.left) * edgeShare)
        let atLeft = abs(own.left - full.left) <= tol && own.right <= full.right + tol
        let atRight = abs(own.right - full.right) <= tol && own.left >= full.left - tol
        if part == whole { return named == nil || atRight }
        for count in 1..<sentences.count {
            if named == nil, atLeft, part == TextMatch.normalize(sentences[..<count].joined(separator: " ")) { return true }
            if atRight, part == TextMatch.normalize(sentences[(sentences.count - count)...].joined(separator: " ")) { return true }
        }
        return false
    }

    /// Cümle sonu imiyle (. ! ? …) biten ve ardından boşluk gelen yerlerden bölünmüş cümleler.
    static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            if ".!?…".contains(character), next.isWhitespace {
                let piece = current.trimmingCharacters(in: .whitespaces)
                if !piece.isEmpty { result.append(piece) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { result.append(rest) }
        return result
    }
}
