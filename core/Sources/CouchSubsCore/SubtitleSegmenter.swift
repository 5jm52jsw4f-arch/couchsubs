// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Altyazıyı çevirmene cümle cümle verir (Windows'taki CouchSubs.Translation/SubtitleSegmenter.cs ile aynı kurallar).
/// Alt alta sarılmış satırlar tek cümle olarak birleştirilir. Konuşmacı etiketi ("ATREUS:", "Kratos:") ve diyalog
/// tireleri çevrilmez: çeviri motorları adı çevirmeye ya da silmeye çalışıyor.
public enum SubtitleSegmenter {
    /// Çevrilecek bir parça ya da olduğu gibi kalacak ayraç/etiket.
    public struct Piece: Equatable, Sendable {
        public var text: String
        public var translate: Bool
        public init(_ text: String, translate: Bool) {
            self.text = text
            self.translate = translate
        }
    }

    // Etiket: satır ya da cümle başında, en çok üç sözcüklü ad ve iki nokta.
    // Ya tümü büyük harf ("ATREUS:", "OLD MAN:") ya da her sözcüğü büyük harfle başlayan ("Kratos:", "Mimir Head:").
    private static let label = try! NSRegularExpression(pattern:
        #"^(\p{Lu}[\p{Lu}\d'’.\-]+(?: \p{Lu}[\p{Lu}\d'’.\-]*){0,2}|\p{Lu}\p{Ll}[\p{L}'’.\-]*(?: \p{Lu}[\p{L}'’.\-]*){0,2}):(?:\s+|$)"#)
    private static let dash = try! NSRegularExpression(pattern: #"^[-–—]+\s*"#)

    /// Büyük harfle başlayıp iki noktayla biten ama ad olmayan oyun başlıkları; bunlar çevrilir.
    static let notNames: Set<String> = [
        "note", "warning", "tip", "hint", "objective", "objectives", "quest", "goal", "new", "reward", "rewards",
        "location", "chapter", "mission", "task", "tutorial", "update", "info", "status", "level", "controls",
        "press", "hold", "tap", "remember", "example", "question", "answer", "result", "results", "time",
        "listen", "look", "wait", "okay", "ok", "well", "so", "yes", "no", "now", "then", "and", "but",
    ]

    /// Noktadan sonra cümle bitmeyen kısaltmalar ("Mr. Smith").
    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "jr", "sr", "prof", "mt", "vs", "etc", "e.g", "i.e", "lt", "sgt", "capt", "gen", "col",
    ]

    public static func split(_ text: String) -> [Piece] {
        var pieces: [Piece] = []
        var block = ""
        var separator = ""

        func flush() {
            guard !block.isEmpty else { return }
            if !separator.isEmpty { pieces.append(Piece(separator, translate: false)) }
            addBlock(block, to: &pieces)
            block = ""
            separator = "\n"
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // Etiketli ya da tireli satır yeni bir konuşmadır; diğer satırlar sarmadır, birleştirilir. Altyazı seçicinin
            // konuşan adı saydığı satır (`SpeakerPrefix`: "JASON : …", "Lucia：…", "DJ Pooh: …") da yeni konuşmadır; aynı
            // anda konuşan iki kişinin satırı tek satıra birleşiyordu (beta.103 bildirimi).
            let named = speakerLabel(in: line) != nil || SpeakerPrefix.split(line) != nil
            if named || match(dash, in: line) != nil || startsReply(line, after: block) { flush() }
            if !block.isEmpty { block += " " }
            block += line
        }
        flush()
        return pieces
    }

    /// Cümle sonuyla (. ! ? …) biten satırın altında büyük harfle başlayan satır, altındaki başka konuşanın cevabıdır
    /// ("Raul: Keep that in, okay?" / "Okay."): oyun aynı anda konuşan iki kişiyi alt alta gösterir, alttakinin renkli adı
    /// çoğu karede okunmaz. Sarma sayılıp birleşince iki kişinin sözü tek satırda görünüyordu (GitHub #1443, GTA 6). Üstteki
    /// satırın adı da ilk karede okunmayabilir: cümle adsız çevrilir, ad sonradan okununca ekrandaki çeviriye eklenir
    /// (SubtitlePipeline nameRead) ve iki kişinin sözü yine tek satırda kalıyordu ("Roxy: Hayatta olmaz. Jordan'ın kuzenini
    /// arayacağım. O kim?"; #1576 beta.121). Bu yüzden adsız blokta da satır kendi satırında kalır. Cümleler bu sınırda zaten
    /// ayrı çevrildiği için çeviri değişmez; yalnız aradaki ayraç boşluk yerine satır sonu olur (oyundaki gibi). Küçük harfle
    /// süren sarma ("…, / we gotta jet") ve kısaltma ("Mr.") eskisi gibi birleşir. Windows ve Android aynı.
    static func startsReply(_ line: String, after block: String) -> Bool {
        guard !block.isEmpty else { return false }
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]"]
        var end = block.trimmingCharacters(in: .whitespaces)
        while let last = end.last, closers.contains(last) { end.removeLast() }
        // Sözü kesilen konuşma ("Mia: Yeah, maybe we can-" / "Don't fucking move!", "…house?-" / "Because,"; #1576 beta.121):
        // tireyle biten satırın altında büyük harfle başlayan satır da cevaptır. Küçük harfle süren bölünmüş sözcük
        // ("rein-fucking-" / "carcerated.") birleşir.
        let interrupted = end.count >= 2 && ["-", "–", "—"].contains(end.last!) && end.dropLast().last?.isWhitespace == false
        guard let last = end.last, interrupted || [".", "!", "?", "…"].contains(last), !endsWithAbbreviation(end) else { return false }
        let openers: Set<Character> = ["\"", "'", "“", "‘", "¿", "¡"]
        guard let first = line.first(where: { !openers.contains($0) }) else { return false }
        if first.isUppercase { return true }
        // Tam cümleyle biten satırın altında küçük harfle başlayan satır, aynı anda konuşan öteki kişinin sözünün sürmesidir
        // ("Andy: Please tell me you have a Manifestick." / "power, to live their best lives."; #1576 beta.121 GTA 6): sarma
        // tam cümleden sonra küçük harfle başlamaz. Üç nokta ("Wait..." / "what?"), kısaltma ve noktalı kısaltma ("p.m.",
        // "U.S.") sarma sayılır. Windows ve Android aynı.
        return first.isLowercase && !interrupted && endsWithWord(end)
    }

    /// Satır tek bir ". ! ?" ile biten düz bir sözcükle bitiyor ("Manifestick.", "okay?"; "...", "p.m." değil).
    private static func endsWithWord(_ end: String) -> Bool {
        guard end.count >= 3, let last = end.last, ".!?".contains(last) else { return false }
        let word = end.dropLast().split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        return word.count >= 2 && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" } && !abbreviations.contains(word.lowercased())
    }

    /// Satır başındaki konuşmacı etiketi, boşluğuyla birlikte ("ATREUS: ").
    public static func speakerLabel(in line: String) -> String? {
        guard let found = match(label, in: line) else { return nil }
        let name = found.trimmingCharacters(in: .whitespaces).dropLast()
        // Tek sözcüklü başlıklar ("Note:", "Objective:") ve dil notu ("In Italian:"; #1735) ad değildir.
        if !name.contains(" "), notNames.contains(name.lowercased()) { return nil }
        if SpeakerNames.isLanguageNote(String(name)) { return nil }
        return found
    }

    /// Etiketteki ad ("ATREUS: " → "ATREUS").
    public static func name(fromLabel label: String) -> String {
        String(label.trimmingCharacters(in: .whitespaces).dropLast())
    }

    private static func addBlock(_ raw: String, to pieces: inout [Piece]) {
        var block = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let dashText = match(dash, in: block) {
            pieces.append(Piece(dashText.trimmingCharacters(in: .whitespaces) + " ", translate: false))
            block = String(block.dropFirst(dashText.count))
        }
        for (index, sentence) in sentences(of: block).enumerated() {
            if index > 0 { pieces.append(Piece(" ", translate: false)) }
            var body = sentence
            if let labelText = speakerLabel(in: body) {
                pieces.append(Piece(name(fromLabel: labelText) + ": ", translate: false))
                body = String(body.dropFirst(labelText.count))
            }
            if !body.isEmpty { pieces.append(Piece(body, translate: body.contains(where: \.isLetter))) }
        }
    }

    /// Cümle sonu: . ! ? … (yinelenebilir), ardından isteğe bağlı kapanış tırnağı/parantez ve boşluk.
    /// Küçük harfle süren yer ("wait... what") ve kısaltmalar cümle sonu değildir.
    static func sentences(of block: String) -> [String] {
        let characters = Array(block)
        let enders: Set<Character> = [".", "!", "?", "…"]
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]"]
        var result: [String] = []
        var start = 0
        var index = 0
        while index < characters.count {
            guard characters[index] == " " else { index += 1; continue }
            var back = index - 1
            while back >= start, closers.contains(characters[back]) { back -= 1 }
            let candidate = String(characters[start..<index])
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if back >= start, enders.contains(characters[back]), next?.isLowercase != true, !endsWithAbbreviation(candidate) {
                result.append(candidate)
                start = index + 1
            }
            index += 1
        }
        if start < characters.count { result.append(String(characters[start...])) }
        return result
    }

    private static func endsWithAbbreviation(_ sentence: String) -> Bool {
        guard sentence.hasSuffix(".") else { return false }
        let word = String(sentence.split(separator: " ").last ?? "").dropLast()
        // Tek harf ad baş harfidir ("J. R. R.").
        if word.count == 1, word.first!.isUppercase { return true }
        return abbreviations.contains(word.lowercased())
    }

    /// Tümü büyük harfli cümleyi ("THE GATE WILL NOT HOLD.") cümle düzenine çevirir; çeviri motorları büyük harfli
    /// sözcükleri ad sanıp çevirmeden bırakıyor. Bilinen adlar (konuşmacı etiketlerinden öğrenilen) büyük harfle kalır.
    /// Tek sözcüğe dokunulmaz.
    public static func normalizeCase(_ sentence: String, names: Set<String> = []) -> String {
        guard !sentence.contains(where: \.isLowercase),
              sentence.filter(\.isLetter).count >= 2,
              sentence.trimmingCharacters(in: .whitespaces).contains(" ") else { return sentence }

        let lowerNames = Set(names.map { $0.lowercased() })
        var output = ""
        var word = ""
        var startOfSentence = true

        func flushWord() {
            guard !word.isEmpty else { return }
            let lower = word.lowercased()
            if lower == "i" || startOfSentence || lowerNames.contains(lower) {
                output += lower.prefix(1).uppercased() + lower.dropFirst()
            } else {
                output += lower
            }
            startOfSentence = false
            word = ""
        }

        for character in sentence {
            if character.isLetter || character == "'" || character == "’" {
                word.append(character)
            } else {
                flushWord()
                if ".!?…".contains(character) { startOfSentence = true }
                output.append(character)
            }
        }
        flushWord()
        return output
    }

    private static func match(_ expression: NSRegularExpression, in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let found = expression.firstMatch(in: text, range: range), let swiftRange = Range(found.range, in: text) else { return nil }
        return String(text[swiftRange])
    }
}

/// Konuşmacı etiketlerinden öğrenilen karakter adları. Adlar cümle içinde de büyük harfle kalır ve çevrilmez.
/// Korunan adlar (`protected`) cümle içinde büyük harfle başlayıp tam sözcük olarak geçtiğinde çeviriden korunur
/// (#287: "Price, get down!" → "Fiyat, yere yat!" olmasın). Windows: CouchSubs.Core/SpeakerNameGuard.cs, Android:
/// translation/SpeakerNameGuard.kt; kurallar ve hariç tutulan sözcükler aynı.
public final class SpeakerNames: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String> = []
    private var kept: Set<String> = []

    public init() {}

    public var all: Set<String> { lock.withLock { names } }

    /// Çeviriden korunacak adlar, cümlede beklenen yazılışla ("PRICE" etiketi → "Price").
    public var protected: Set<String> { lock.withLock { kept } }

    /// Görev ve tür sözcükleri: etikette geçse de ad sayılmaz, cümle içinde korunmaz ("SOLDIER:", "OLD MAN:"). Zamir,
    /// ünlem ve sık sözcükler (`SpeakerLabels.plainWords`; "It: Oh, fuck." #1677) de ad değildir.
    public static let notNames: Set<String> = Set<String>([
        "soldier", "soldiers", "guard", "guards", "man", "men", "woman", "women", "boy", "girl", "kid", "child",
        "radio", "pilot", "copilot", "officer", "enemy", "enemies", "narrator", "voice", "announcer", "intercom",
        "speaker", "operator", "driver", "gunner", "sniper", "medic", "civilian", "hostage", "prisoner", "militia",
        "mercenary", "merc", "terrorist", "agent", "commander", "captain", "sergeant", "sgt", "lieutenant", "lt",
        "general", "colonel", "major", "corporal", "private", "admiral", "chief", "doctor", "dr", "mr", "mrs", "ms",
        "sir", "old", "young", "little", "big", "unknown", "stranger", "someone", "everyone", "all", "both", "team",
        "squad", "leader", "hq", "command", "control", "player", "you", "the", "a", "an", "of", "and", "friendly",
        "hostile", "female", "male", "tv", "news", "reporter", "crowd", "villager", "worker", "scientist", "nurse",
        "cop", "police",
    ]).union(SpeakerLabels.plainWords)

    /// Dil notu ("In Italian", "In Spanish"; GTA 6'da "Giorgio: In Italian: Wait."): konuşan adı değildir. Adı okunmayan
    /// satırda ("In Italian: Hey guys…") etiket sayılınca not İngilizce kalıyor, "Italian" ad sanılıp sonraki her
    /// "Giorgio: In Italian: …" satırında DeepL'e çevrilmeden gidiyordu (#1735). Windows (SpeakerNameGuard.IsLanguageNote)
    /// ve Android (SubtitleSegmenter.isLanguageNote) aynı; ortak deneme language-note.json.
    public static func isLanguageNote(_ name: String) -> Bool {
        let words = name.split(separator: " ")
        return words.count == 2 && words[0].lowercased() == "in" && words[1].count >= 3 && words[1].allSatisfy(\.isLetter)
    }

    /// Etiketteki addan korunacak sözcükler: en az iki harf, yalnız harf/kesme/tire, görev sözcüğü değil. Tümü büyük
    /// harfli sözcük cümle düzeninde beklenir ("PRICE" → "Price"); küçük harfle başlayan sözcük alınmaz.
    public static func protectable(fromLabel name: String) -> [String] {
        if isLanguageNote(name) { return [] }
        return name.split(separator: " ").compactMap { part -> String? in
            let word = String(part)
            guard word.filter(\.isLetter).count >= 2,
                  word.allSatisfy({ $0.isLetter || "'’-".contains($0) }),
                  let first = word.first, first.isUppercase,
                  !notNames.contains(word.lowercased()) else { return nil }
            return word.contains(where: \.isLowercase) ? word : String(first) + word.dropFirst().lowercased()
        }
    }

    /// `names` içinden metinde tam sözcük olarak geçenler, sıralı. `exact`: yalnız aynı büyük/küçük harfle.
    public static func occurring(_ names: Set<String>, in text: String, exact: Bool) -> [String] {
        let string = text as NSString
        func boundary(_ index: Int) -> Bool {
            guard index >= 0, index < string.length, let scalar = UnicodeScalar(string.character(at: index)) else { return true }
            return !CharacterSet.alphanumerics.contains(scalar)
        }
        return names.filter { name in
            var start = 0
            while start < string.length {
                let range = string.range(of: name, options: exact ? [.literal] : [.caseInsensitive],
                                         range: NSRange(location: start, length: string.length - start))
                guard range.location != NSNotFound else { return false }
                if boundary(range.location - 1), boundary(range.location + range.length) { return true }
                start = range.location + 1
            }
            return false
        }.sorted()
    }

    /// Parçalardaki etiketlerden adları öğrenir ("OLD MAN: " → "Old", "Man" değil, "Old Man").
    public func learn(from pieces: [SubtitleSegmenter.Piece]) {
        let found = pieces.compactMap { piece -> String? in
            guard !piece.translate, piece.text.hasSuffix(": ") else { return nil }
            let name = SubtitleSegmenter.name(fromLabel: piece.text)
            return name.isEmpty ? nil : name
        }
        guard !found.isEmpty else { return }
        for name in found { learn(name: name) }
    }

    /// Tek bir adı öğrenir ("OLD MAN" → "OLD", "MAN"; görev sözcükleri korunmaz).
    public func learn(name: String) {
        let protectable = Self.protectable(fromLabel: name)
        lock.withLock {
            // Çok sözcüklü adın her sözcüğü ayrıca tanınır: "ATREUS" etiketi cümledeki "ATREUS"u korur.
            for word in name.split(separator: " ") where word.count >= 2 { names.insert(String(word)) }
            kept.formUnion(protectable)
        }
    }

    /// beta.122'de bozuk okunan etiketten ("It:") öğrenilip çeviride korunan zamirler; önbellekte o çeviriler kaldı.
    /// "Her" yok: Türkçede "her" sözcüktür.
    private static let leakable = ["It", "Its", "He", "She", "We", "They", "Him", "His", "Us", "Them", "Me", "My", "Our",
                                   "Your", "This", "That", "What", "Who"]

    /// Önbellekteki çeviri, beta.122'nin ad sanıp çevirmeden bıraktığı zamiri taşıyor mu: kaynakta ve çeviride aynı
    /// yazılışla tam sözcük olarak geçiyor ("It's fine, flesh wound." → "It iyi, sıyrık."; #1677). Önbellek bu kaydı
    /// yok sayar, satır yeniden çevrilir. Satır başındaki konuşan etiketi ("It: …") sayılmaz; kaynağın öteki sözcüklerinin
    /// yarısı ya da fazlası da çeviride duruyorsa satır çevrilmemiştir (aslıyla kalan ya da yarım çeviri), zamir sızıntısı
    /// değildir. Önbellek anahtarı sözlük izini taşıyabilir; cümle son ayraçtan sonrasıdır. Windows
    /// (SpeakerNameGuard.LeaksKeptWord) ve Android (SpeakerNameGuard.leaksKeptWord) aynı kuralı uygular.
    public static func leaksKeptWord(key: String, translation: String) -> Bool {
        let source = key.split(separator: "\u{1F}", omittingEmptySubsequences: false).last.map(String.init) ?? key
        func unlabeled(_ text: String) -> String {
            guard let range = text.range(of: #"^\s*\p{L}+[:：]"#, options: .regularExpression) else { return text }
            return text.replacingCharacters(in: range, with: "")
        }
        let body = unlabeled(source)
        let output = unlabeled(translation)
        let leaks = leakable.contains { word in
            !occurring([word], in: body, exact: true).isEmpty && !occurring([word], in: output, exact: true).isEmpty
        }
        guard leaks else { return false }
        let lowerLeakable = Set(leakable.map { $0.lowercased() })
        var seen = Set<String>()
        let others = body.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { word in
            word.count >= 3 && !lowerLeakable.contains(word.lowercased()) && seen.insert(word.lowercased()).inserted
        }
        let kept = others.filter { !occurring([$0], in: output, exact: false).isEmpty }.count
        let same = body.trimmingCharacters(in: .whitespacesAndNewlines) == output.trimmingCharacters(in: .whitespacesAndNewlines)
        return kept * 2 < others.count || (others.isEmpty && !same)
    }
}
