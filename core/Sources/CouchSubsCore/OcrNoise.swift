// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Süslü yazı tiplerinde, solan ya da titreyen altyazıda yazı tanıma bazı sözcükleri harf, rakam ve simge
/// karışımı çöpe çevirir ("ou$3e", "waters2aljd"). Bunlar hiçbir dilde sözcük değildir; çevirmen onları
/// olduğu gibi taşır. Sözcük ortasında simge ya da harflerle rakamların iç içe geçtiği parçalar atılır;
/// gerçek bir sözcüğe yapışmış çöp ("waters2aljd") sözcükten ayrılır. "PS5", "R2", "2nd", "100m", "$500"
/// gibi olağan biçimler korunur.
public enum OcrNoise {
    private static let symbols = CharacterSet(charactersIn: "$@#%^*_=|\\~<>{}¢£¥§©®°±µ¶¤")
    private static let edgePunctuation = CharacterSet.punctuationCharacters.union(.symbols).subtracting(symbols)
        .union(CharacterSet(charactersIn: "\"'“”‘’«»()[]"))

    public static func clean(_ line: String, keepIdentifiers: Bool = false) -> String {
        // Eşya alma bildirimi (`withoutPickupNotice`) baştaki sayı aşağıda atılmadan ayrılır; sayısız ad ("Estus Flask")
        // cümleye yapışık kalıyordu (#1713).
        if !keepIdentifiers, let spoken = withoutPickupNotice(line) { return clean(spoken) }
        var kept: [String] = []
        let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
        for (index, token) in tokens.enumerated() {
            // Kumanda simgesinin yeri (`ButtonIcons.marker`) çöp değildir.
            // Telefonda (`keepIdentifiers`) tek başına para simgesi mesajın parçasıdır ("$ in your mailbox"; beta.100'de
            // listede "$" düşüyordu).
            if token.unicodeScalars.first == ButtonIcons.markerScalar || (keepIdentifiers &&
                (GamePhoneText.containsIdentifier(token) || GamePhoneText.isWrittenChatWord(token)
                 || (token.unicodeScalars.count == 1 && token.unicodeScalars.first?.properties.generalCategory == .currencySymbol))) {
                kept.append(token)
                continue
            }
            let (lead, core, trail) = split(token)
            // Konuşmanın başında kesmeyle okunan "'II" "I'll"dır (`isMisreadIll`).
            if trail.isEmpty, isMisreadIll(lead: lead, core: core),
               index + 1 < tokens.count, tokens[index + 1].first(where: \.isLetter)?.isLowercase == true,
               kept.last.map({ $0.last.map { ":.?!…".contains($0) } ?? false }) ?? true {
                kept.append(String(lead.dropLast()) + "I'll")
                continue
            }
            // Tek başına "l" ya da "|" çoğu zaman yanlış okunmuş "I"dır ("l don't know", "|'ll go"); ardından küçük
            // harfle başlayan sözcük yoksa ve token ?/! ile bitmiyorsa altyazı kutusunun kenarı olabilir.
            if let pronoun = misreadI(core) {
                let next = index + 1 < tokens.count ? tokens[index + 1].first(where: \.isLetter) : nil
                let endsQuestionOrExclamation = trail.contains(where: { "?!".contains($0) })
                if pronoun != "I" || next?.isLowercase == true || endsQuestionOrExclamation {
                    kept.append(lead + pronoun + trail)
                }
                continue
            }
            // Yalnız "?!", ".", "," gibi işaretlerden oluşan parça: satır başında ya da cümle bittikten sonra yazı
            // tanımanın uydurmasıdır ("?! Where", "car. ?!"); sözcükten ayrı düşmüşse sözcüğe yapışır ("going ?!").
            if core.isEmpty, isStrayPunctuation(token) {
                if let last = kept.last, let end = last.last, !".?!…,;:".contains(end) {
                    kept[kept.count - 1] = last + token
                }
                continue
            }
            // Harfsiz, rakamsız ve yalnız simgeden oluşan parça ("_", "~", "=") yazı tanımanın uydurmasıdır: renkli
            // sözcüğün açık zeminde kaybolan harfleri "_" okunuyordu ("Get in the _ eedboat", GitHub #854, GTA 6).
            if isSymbolOnly(core) {
                if !trail.isEmpty, let last = kept.popLast() { kept.append(last + trail) }
                continue
            }
            if let fixed = cleanCore(core) {
                kept.append(lead + fixed + trail)
            } else if !trail.isEmpty, let last = kept.popLast() {
                // Atılan çöpün ardındaki noktalama cümleye aittir ("ou$3e," → virgül kalır).
                kept.append(last + trail)
            }
        }
        // Altyazının yanındaki göstergenin sayısı satırın başına yapışıyor ("9? We'll lose", "100. Mac and John").
        // Mesafe işareti de öyle ("23m CESARE: Here!"). Tek başına sayı ve ardından büyük harfle başlayan cümle: sayı atılır.
        if kept.count >= 3, kept[0].range(of: "^\\d+(?:m|km|ft|yd)?[.?!:;]?$", options: .regularExpression) != nil,
           kept[1].first?.isUppercase == true {
            kept.removeFirst()
        }
        let cleaned = kept.joined(separator: " ")
        return keepIdentifiers ? cleaned : withoutLeadingMark(cleaned)
    }

    /// Satır sonunda yazı tanımanın uydurduğu kapanış imleri (altyazı kutusunun ya da ekran öğesinin kenarı).
    private static let trailClosers: Set<Character> = [")", "]", "}", "|", "¦"]

    /// Satır sonundaki eşsiz kapanış imi atılır: yazı tanıma altyazının bittiği yerdeki kenarı ")", "]", "|" okuyor
    /// ("You in?)", "Yen!)", "lid?)", "fixes m)", "Sure, if you … it, ]"; #1735 beta.124: TV'de ve geçmişte "Sen de var
    /// mısın?)"). Çevirmen imi olduğu gibi taşıyordu. Yalnız satırda açılışı olmayan kapanış atılır ("(laughs)", "CAPACITY
    /// (FULL)", "[DAVY!]" kalır); cümle bittikten sonra tek başına kalan "1", "l" de ("Mamma. 1") kenarın okunuşudur.
    /// Gülen yüz (":)") ve harfsiz kalan satır dokunulmaz. Açılış okumanın başka satırındaysa ("(Laughs and" / "coughs)")
    /// `others` onu sayar. Altyazı hattı okumanın satırlarına uygular (`Reading.withoutOcrNoise`, `Reading.withoutLeadingMarks`);
    /// telefon yazısı (keepIdentifiers) bu kuraldan geçmez. Windows (OcrNoise.WithoutTrailingMark) ve Android
    /// (OcrNoise.withoutTrailingMark) aynı kuralı uygular.
    public static func withoutTrailingMark(_ line: String, others: String = "") -> String {
        var tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else { return line }
        var changed = false
        if tokens[tokens.count - 1].allSatisfy({ trailClosers.contains($0) }) {
            // Tek başına kapanış imleri (" )", " ]", " |").
            tokens.removeLast()
            changed = true
        } else if let end = tokens[tokens.count - 2].last, ".?!…".contains(end), isTrailingCrumb(tokens[tokens.count - 1]) {
            // Cümle bittikten sonra tek başına "1", "l", konuşma işaretinin okunuşu ("'Ill", "II") ya da simge harfi ("t").
            tokens.removeLast()
            changed = true
        }
        var last = tokens[tokens.count - 1]
        while last.count > 1, let closer = last.last, trailClosers.contains(closer),
              !":;=".contains(last[last.index(last.endIndex, offsetBy: -2)]),
              unmatched(others + " " + tokens.joined(separator: " "), closer) {
            last.removeLast()
            tokens[tokens.count - 1] = last
            changed = true
        }
        // Satır ortasında sözcüğe yapışık, kapanışı olmayan açılış ("so you can be (together."; #1735 g1219, Windows beta.127
        // GTA 6): yazı tanımanın uydurmasıdır, çeviride Türkçenin ortasında "(" kalıyordu. Yalnız küçük harfle süren sözcüğe
        // yapışık ve satırda (ya da okumanın öbür satırlarında) kapanışı yoksa atılır; "(I mean)", "(laughs)" kalır.
        for index in 1..<tokens.count {
            let token = tokens[index]
            guard token.count >= 3, let open = token.first, open == "(" || open == "[" else { continue }
            let next = token[token.index(after: token.startIndex)]
            guard next.isLetter, next.isLowercase else { continue }
            let close: Character = open == "(" ? ")" : "]"
            let text = others + " " + tokens.joined(separator: " ")
            guard text.filter({ $0 == open }).count > text.filter({ $0 == close }).count else { continue }
            tokens[index].removeFirst()
            changed = true
        }
        guard changed, tokens.joined().contains(where: \.isLetter) else { return line }
        return tokens.joined(separator: " ")
    }

    /// Cümle bittikten sonra satırın sonunda tek başına kalan kırıntı: "1", "l", kenarın okunuşu; dik çizgilerden oluşan
    /// konuşma işareti okunuşu ("'Ill", "II", "lll"); simgenin okunuşu olan tek küçük harf ("t"). GitHub #1735 g0049 (Windows
    /// beta.131, GTA 6): "Stranger: Fucking pussy! 'Ill" ve "Caden O: Come on, man! Yeah, whoa... t" aynı replik yeniden
    /// çevrilip TV'de kırıntıyla tekrar gösteriliyordu. "I'll" gibi sözcükler dokunulmaz. Windows (IsTrailingCrumb) ve Android
    /// (isTrailingCrumb) aynı.
    static func isTrailingCrumb(_ token: String) -> Bool {
        if token == "1" || token == "l" { return true }
        if token.count == 1, let c = token.first, glyphLetters.contains(c) { return true }
        let core = token.drop(while: { "'’`".contains($0) })
        return (2...3).contains(core.count) && core.allSatisfy({ "Il|1i".contains($0) }) && core.contains(where: { $0 != "i" })
    }

    /// Satırdaki kapanış imi açılışından çok mu ("|" ve "¦" hep eşsizdir).
    private static func unmatched(_ text: String, _ closer: Character) -> Bool {
        let opener: Character? = closer == ")" ? "(" : closer == "]" ? "[" : closer == "}" ? "{" : nil
        guard let opener else { return true }
        return text.filter { $0 == closer }.count > text.filter { $0 == opener }.count
    }

    /// Konuşma işaretinin okunuşunda geçen dik çizgi benzeri imler ("II", "ll", "|", "1", "!").
    private static let strokes: Set<Character> = ["I", "l", "|", "1", "i", "!", "¦"]
    /// Konuşma işaretinin okunuşuna yapışan noktalama (";I..", ".1", "I'll").
    private static let markPunctuation: Set<Character> = [".", ",", ";", ":", "'", "’", "`"]
    /// Madde ve daire imleri.
    private static let bullets: Set<Character> = ["•", "·", "●", "○", "◦", "▪", "■", "□", "►", "▶", "◆", "◇"]
    /// İşaretin okunuşuna yapışan tire, alt çizgi ve çift tırnak (".1-", "1_•", "lil.--", "Ill..\""; #1443 beta.113).
    private static let markJunk: Set<Character> = ["-", "_", "\"", "“", "”", "–", "—"]
    /// Simgenin okunuşu olan tek küçük harf ("e Please text me...", "j Your c", "b Bucke"; #1443 beta.116). Tek başına
    /// sözcük olan harfler ("a", "o", "y", "u") ve "I"nın okunuşları ("i", "l") yok.
    private static let glyphLetters: Set<Character> = Set("bcdefghjkmnpqrstvwxz")

    /// Satır başındaki konuşma işaretinin yazıya dönmüş hali atılır: GTA 6 konuşan kişinin altyazısının soluna çubuk ya da
    /// daire simgesi koyuyor, yazı tanıma onu "II", "ill .1", ";I..", "I'll", "0", "•" okuyordu ("II Let's go."). Bu hali
    /// ayrı çevriliyor, TV'de cümlenin başında "II" görünüyor, aynı replik iki kez çevrilip işaretli ve işaretsiz okunuşu
    /// birbirinin yerine geçiyordu (GitHub #1443). Yalnız satırın başındaki en çok üç parça ve ardından büyük harfle başlayan
    /// cümle (en az bir küçük harfli sözcüğüyle; "II Fast Furious" gibi başlık kalır) varsa atılır. Satır ortasındaki "II"
    /// ("Mafia II") dokunulmaz; tek başına "I" ancak renkli adın okunuşuysa atılır (`nameMark`, #1576); "0"/"O"/"1" ancak cümle noktalamayla bitiyorsa işarettir. Ayrı okunan
    /// işaret parçası cümleye satır birleşince yapışır; altyazı hattı birleşmiş satırda da uygular (`Reading.withoutLeadingMarks`).
    /// Windows (OcrNoise.WithoutLeadingMark) ve Android (OcrNoise.withoutLeadingMark) aynı kuralı uygular.
    public static func withoutLeadingMark(_ line: String) -> String {
        if let spoken = withoutPickupNotice(line) { return spoken }
        let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
        // Konuşan adına yapışık açılan parantez ("[Billy: Holy shit."; #1576 beta.121): işaret adın önüne yapışmış.
        if tokens.count > 1, isBracketedLabel(tokens[0]) { return ([String(tokens[0].dropFirst())] + tokens.dropFirst()).joined(separator: " ") }
        let label = garbledLabel(tokens)
        if label > 0 { return tokens[label...].joined(separator: " ") }
        // Renkli adın yalnız imden ("[:") ya da bir iki harf ve iki imden ("Fl.-") oluşan okunuşu ("[: Fuck everyone else,
        // Lu.", "Fl.- Don't stop 'til Cuba."; #1735 g1747, Windows beta.127 GTA 6): ardından büyük harfle cümle başlıyorsa atılır.
        if tokens.count > 1, isPunctuatedCrumb(tokens[0]), startsCapital(tokens[1]),
           tokens[1...].contains(where: { $0.contains(where: \.isLowercase) }) {
            return tokens[1...].joined(separator: " ")
        }
        let crumbs = lowercaseCrumbs(tokens)
        if crumbs > 0 { return tokens[crumbs...].joined(separator: " ") }
        // Konuşan adından sonra iki noktanın kapanan parantezli okunuşu ("Villi: I)' Copy that, L."; #1735 g1219): işaret atılır,
        // ad kalır.
        if tokens.count >= 3, isBareLabel(tokens[0]), isParenMark(tokens[1]),
           tokens[2].drop(while: { "\"'“‘".contains($0) }).first?.isUppercase == true {
            return ([tokens[0]] + tokens[2...]).joined(separator: " ")
        }
        // Konuşan adından sonraki işaret ("Lucia: i; So what's up…", "Cop: ( Keep an eye…", "Jason: I. I'm not…"; #1735
        // g1214-1220): ad kalır, cümleye aynı kural uygulanır. Windows ve Android aynı.
        if tokens.count >= 3, isBareLabel(tokens[0]) {
            let body = tokens[1...].joined(separator: " ")
            let cleaned = withoutLeadingMark(body)
            if cleaned != body, cleaned.contains(where: \.isLetter) { return tokens[0] + " " + cleaned }
        }
        var marks = tokens.count >= 3 && tokens[0] == "I" && tokens[1] == "I" ? 2 : 0
        var digit = false
        while marks < 4, marks < tokens.count - 1, let kind = leadingMark(tokens[marks]) ?? nameMark(tokens, at: marks) {
            digit = digit || kind
            marks += 1
        }
        guard marks > 0 else { return line }
        // "Yr. Y o, what's up": adın kırıntısından sonraki "Y" küçük harfle süren sözcüğün ("Yo") baş harfidir (#1576).
        if marks > 1, tokens[marks - 1] == "Y", tokens[marks].first(where: \.isLetter)?.isLowercase == true { marks -= 1 }
        let rest = Array(tokens[marks...])
        let first = rest[0]
        // Önceki altyazının süren cümlesinin önündeki ad kırıntısı ("I. it's probably the last one…", "i; has been for
        // nothing.", "L] it's not even…"; #1735 g1029): cümle küçük harfle sürer, yalnız kırıntı atılır.
        // Birden çok işaret parçasından sonra küçük harfle süren cümle ("II ill', • so we'll cross that one first."; #1735 g1245):
        // önceki altyazının süreni, aynı cümle işaretle yeniden çevrilip TV'de tekrar ediyordu. Parçalardan biri madde imi ya da
        // noktalama taşımalı ("Ill be there" gibi tek sözcük kalır); rakam işaretinde uygulanmaz.
        if marks >= 2, !digit, rest.count >= 2, first.first?.isLetter == true, first.first?.isLowercase == true,
           tokens[..<marks].contains(where: { $0.contains(where: { bullets.contains($0) || markPunctuation.contains($0) || markJunk.contains($0) }) }) {
            return rest.joined(separator: " ")
        }
        if marks == 1, rest.count >= 2, isContinuationMark(tokens[0]),
           first.first(where: \.isLetter)?.isLowercase == true, first.first?.isLetter == true {
            return rest.joined(separator: " ")
        }
        guard let letter = first.first(where: \.isLetter), letter.isUppercase,
              first.drop(while: { "\"'“‘([¿¡".contains($0) }).first == letter else { return line }
        let speaker = first.hasSuffix(":")
        if !speaker && !first.contains(where: \.isLowercase) && first.filter(\.isLetter).count > 1 { return line }
        if rest.count > 1 && !speaker && !rest.dropFirst().contains(where: { $0.first(where: \.isLetter)?.isLowercase == true })
            && (digit || !hasSentenceBreak(rest)) {
            return line
        }
        if digit && !SubtitleStabilizer.endsSentence(line) { return line }
        return rest.joined(separator: " ")
    }

    /// Büyük harfle başlayan cümlenin önündeki küçük harfli kırıntı ("10 i Oh shit…", "g icy You'll see…", "o As soon we sign…",
    /// "lar Nah, I don't wanna…", "is And if anything…"; GitHub #1735 g1446, Windows beta.127 GTA 6): renkli konuşan adı ya da
    /// konuşma işareti küçük harf ve rakam parçaları olarak okunuyor, cümleyle birlikte çeviriye gidiyordu. Bir iki parça, her biri
    /// en çok dört küçük harf ya da rakam, noktalamasız, en az biri harf taşır; ardından gelen sözcük cümle başı sözcüğüdür
    /// (`sentenceOpeners`; "Oh", "Yeah", "As", "And", "You'll") ve cümle en az iki sözcük. Ad ve özel ad ("and Mia, your
    /// mamma.", "or Dardan and…", "my God.") ve "I" ("and I said") cümle başı sayılmaz; kırıntıyı yineleyen sözcük ("no No")
    /// dokunulmaz. Atılacak parça sayısı, yoksa 0. Windows (LowercaseCrumbs) ve Android (lowercaseCrumbs) aynı.
    static func lowercaseCrumbs(_ tokens: [String]) -> Int {
        for count in 1...2 where tokens.count >= count + 2 {
            let crumbs = tokens[..<count]
            guard crumbs.allSatisfy({ (1...4).contains($0.count) && $0.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) } })
            else { return 0 }
            let next = tokens[count]
            guard crumbs.contains(where: { $0.contains(where: \.isLetter) }), next.first?.isUppercase == true else { continue }
            var word = next.lowercased().replacingOccurrences(of: "’", with: "'")
            while let end = word.last, ",.!?…".contains(end) { word.removeLast() }
            guard sentenceOpeners.contains(word), !crumbs.contains(where: { $0 == word }) else { return 0 }
            return count
        }
        return 0
    }

    /// Cümle başında büyük harfle gelen sık sözcükler (`lowercaseCrumbs`). "I", ad, "it", "the", "this", "that" yok (satır ortasında da
    /// büyük harfle yazılabilir). Windows ve Android aynı liste.
    static let sentenceOpeners: Set<String> = [
        "oh", "ah", "uh", "um", "hm", "hmm", "mm", "hey", "yeah", "yes", "yep", "no", "nah", "nope", "well", "okay", "ok",
        "alright", "so", "and", "but", "see", "look", "listen", "maybe", "as", "you", "you're", "you'll", "you've", "we",
        "we're", "we'll", "they", "they're", "what", "why", "how", "where", "who", "when", "come", "c'mon",
        "let's", "please", "wait", "now", "just", "shit", "fuck", "damn", "there", "here", "don't", "can't",
    ]

    /// Parçalar arasında cümle sonu var mı ("There. That's Mile Zero."; #1735 g1110): başlık ("II Fast Furious") değil,
    /// küçük harfle başlayan sözcüğü olmayan cümlelerdir. Kısaltma ("Mr.", "Dr.") cümle sonu sayılmaz. Windows
    /// (HasSentenceBreak) ve Android (hasSentenceBreak) aynı.
    static func hasSentenceBreak(_ tokens: [String]) -> Bool {
        guard tokens.count > 1 else { return false }
        for index in 0..<(tokens.count - 1) {
            let word = String(tokens[index].reversed().drop(while: { "\"'”’)".contains($0) }).reversed())
            guard let end = word.last, ".!?".contains(end) else { continue }
            let stem = word.filter(\.isLetter)
            guard stem.count >= 2, !sentenceAbbreviations.contains(stem.lowercased()) else { continue }
            if tokens[index + 1].drop(while: { "\"'“‘".contains($0) }).first?.isUppercase == true { return true }
        }
        return false
    }

    private static let sentenceAbbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs"]

    /// Bozuk okunmuş konuşan adı: satırın başında en çok üç parça, `garbledLabelChars` karakter, iki noktayla (ya da harfe
    /// yapışık madde imiyle) biten ama geçerli ad olmayan etiket. GTA 6'da aksanlı renkli ad ("Andrés", "Lucia", "Elonzo")
    /// her karede başka okunuyordu: "I .utia: Thank you.", "Aru t-es: He's fun.", "I -Ion zo: Y o, I don't know, man.",
    /// "And' ds: And you guys…", "res: Holy shit.", "At Adréq• I don't know, man!", "( -Irirniinal: 'Ey, yo!" (GitHub
    /// #1735, Windows beta.124). Etiket ad sayılmadığı için cümleyle birlikte motora gidiyor, TV'de çevirinin başında
    /// "I .utia:" gibi harfler görünüyor, aynı replik adlı ve adsız iki kez çevriliyordu. Bozukluk belirtisi: bir parçanın
    /// harf dışı imle başlaması ("-Ion", ".utia:", "("), son parçanın küçük harfle başlayan en çok üç harfli ya da tireli
    /// kırıntı olması ("t-es:", "ds:", "res:"; `commonWords` değil) ya da harfe yapışık madde imi. Ardından büyük harfle
    /// başlayan, küçük harf taşıyan cümle gelmeli. Etiketin sonundan geçerli bir ad okunuyorsa ("• Jason:", "J Lucia:") ve
    /// parantezli açıklama ("(Sighs):") dokunulmaz; uzun küçük harfli parça ("Kat fill:") ve "Y ago:" da. Dönen değer
    /// atılacak parça sayısı (yoksa 0). Windows (OcrNoise.GarbledLabel) ve Android (OcrNoise.garbledLabel) aynı kuralı uygular.
    static func garbledLabel(_ tokens: [String]) -> Int {
        // Renkli adın harfleri dik çizgi okunmuşsa ("I III I I a: It's now or never, Jay!"; #1735 g1709, Windows beta.127
        // GTA 6) etiketin önünde çizgi parçaları dizilir; TV'de çevirinin başında "| | |" gibi görünüyordu. Bu dizi etikete
        // sayılır ve etiket bozuktur.
        let strokeCount = strokeRun(tokens)
        let limit = max(3, strokeCount + 1)
        var count = 1
        while count <= limit && count < tokens.count {
            defer { count += 1 }
            let last = tokens[count - 1]
            let chars = Array(last)
            let bullet = chars.count > 1 && bullets.contains(chars[chars.count - 1]) && chars[chars.count - 2].isLetter
            let paren = isParenColon(last)
            if !bullet && !paren && last.last != ":" && last.last != "：" { continue }
            let label = tokens[..<count].joined(separator: " ")
            guard label.count <= garbledLabelChars, label.contains(where: \.isLetter) else { return 0 }
            // İki noktası kapanan parantez ve kesme okunan ad ("Vimta)' Southwest. Go.", "Villi-I)' Target is below.", "Wii
            // MI-I)' Dinghy... set... go!"; #1735 g1219, Windows beta.127 GTA 6, renkli "Vinny:"): etikette açılış yoksa
            // bozuk addır, atılır. Ardından büyük harfle başlayan, küçük harf taşıyan cümle gelmeli.
            if paren {
                guard !label.contains("("), !label.contains("[") else { return 0 }
                let first = tokens[count].drop(while: { "\"'“‘¿¡".contains($0) })
                guard first.first?.isUppercase == true,
                      tokens[count...].contains(where: { $0.contains(where: \.isLowercase) }) else { return 0 }
                return count
            }
            let questioned = tokens[..<count].contains(where: questionedLabel)
            // Soru imli kırıntıdan sonra iki harfli "ad" ("R? II:") adın okunuşu değil, işaret kırıntısıdır.
            if !bullet && (0..<count).contains(where: { start in
                guard let name = SpeakerPrefix.nameOnly(tokens[start..<count].joined(separator: " ")) else { return false }
                return !(questioned && name.filter(\.isLetter).count <= 2)
            }) {
                return 0
            }
            if label.first == "(" && label.trimmingCharacters(in: CharacterSet(charactersIn: ":：")).hasSuffix(")") { return 0 }
            let core = String(last.dropLast())
            let garbled = bullet || questioned || (count >= 3 && strokeCount >= count - 1)
                || tokens[..<count].contains(where: { $0.first?.isLetter != true })
                || (core.first?.isLowercase == true && (core.filter(\.isLetter).count <= 3 || core.contains("-"))
                    && !commonWords.contains(core.lowercased()))
            guard garbled else { return 0 }
            let first = tokens[count].drop(while: { "\"'“‘¿¡".contains($0) })
            // Soru imli etiketten sonra cümle küçük harfle de sürebilir ("R? II: there is literally…"; #1735 g1212).
            let opensSentence = first.first?.isUppercase == true
                || (questioned && first.first?.isLowercase == true && count + 1 < tokens.count)
            guard opensSentence, tokens[count...].contains(where: { $0.contains(where: \.isLowercase) }) else { return 0 }
            return count
        }
        return 0
    }

    /// İmli ad kırıntısı: bir iki harf ve ardından en az iki farklı im ("Fl.-", "I:-"; "Oh...", "Uh--" değil) ya da harfsiz, iki nokta taşıyan im dizisi
    /// ("[:", "(:"). Windows (IsPunctuatedCrumb) ve Android (isPunctuatedCrumb) aynı.
    private static func isPunctuatedCrumb(_ token: String) -> Bool {
        let marks: Set<Character> = [".", "-", ":", ";", "_", "–", "—"]
        guard (2...5).contains(token.count) else { return false }
        if !token.contains(where: { $0.isLetter || $0.isNumber }) {
            return token.contains(":") && token.allSatisfy { marks.contains($0) || "[]()".contains($0) }
        }
        let letters = token.prefix(while: \.isLetter).count
        let tail = token.dropFirst(letters)
        return (1...2).contains(letters) && tail.count >= 2 && tail.allSatisfy { marks.contains($0) } && Set(tail).count >= 2
    }

    private static func startsCapital(_ token: String) -> Bool {
        guard let first = token.drop(while: { "\"'“‘¿¡".contains($0) }).first else { return false }
        return first.isLetter && first.isUppercase
    }

    /// Satır başındaki yalnız dik çizgiden ("I", "III", "l", "|", "1") oluşan parçaların sayısı; en çok beş. Windows
    /// (StrokeRun) ve Android (strokeRun) aynı.
    private static func strokeRun(_ tokens: [String]) -> Int {
        var run = 0
        while run < 5 && run < tokens.count && (1...3).contains(tokens[run].count) && tokens[run].allSatisfy({ strokes.contains($0) }) {
            run += 1
        }
        return run
    }

    /// Etiket parçasında soru imi: sözcüğün içinde ("Ra?ul:") ya da en çok iki harfli kırıntının sonunda ("R?"). Adın renkli
    /// harfleri "?" okunuyor ("R? II: there is literally something wrong with you."; GitHub #1735 g1212, Windows beta.126 GTA 6).
    /// Gerçek soru sözcüğü ("What?", "Why?") etiket kırıntısı sayılmaz. Windows (QuestionedLabel) ve Android aynı.
    private static func questionedLabel(_ token: String) -> Bool {
        var core = token
        while core.last == ":" || core.last == "：" { core.removeLast() }
        guard let mark = core.firstIndex(of: "?") else { return false }
        return core.index(after: mark) != core.endIndex || core.filter(\.isLetter).count <= 2
    }

    /// Konuşan adının iki noktası kapanan parantez ve kesme okunmuş sonu ("Vimta)'", "MI-I)'", "I)’"; #1735 g1219).
    /// Windows (IsParenColon) ve Android (isParenColon) aynı.
    private static func isParenColon(_ token: String) -> Bool {
        let chars = Array(token)
        return chars.count >= 3 && "'’".contains(chars[chars.count - 1]) && ")]".contains(chars[chars.count - 2])
    }

    /// Addan sonra kalan, iki noktanın kapanan parantezli okunuşu: en çok üç dik çizgi ya da tire ve ")'" ("I)'", "I-I)'").
    /// Windows (IsParenMark) ve Android (isParenMark) aynı.
    private static func isParenMark(_ token: String) -> Bool {
        guard isParenColon(token) else { return false }
        let core = token.dropLast(2)
        return (1...3).contains(core.count) && core.allSatisfy { strokes.contains($0) || markJunk.contains($0) }
            && core.contains(where: { strokes.contains($0) })
    }

    /// Bozuk ad etiketinin en çok uzunluğu (`garbledLabel`).
    static let garbledLabelChars = 16

    /// Ad kırıntısı sayılmayan sık sözcükler: küçük harfli kısa etiket ("how: …", "Y ago: …"; `garbledLabel`) ve iki noktası
    /// okunmamış ad (SubtitlePipeline.isPrefixedReread) için. Windows ve Android aynı liste.
    static let commonWords: Set<String> = [
        "ago", "how", "why", "who", "now", "too", "yes", "no", "so", "me", "you", "him", "her", "it", "us", "end", "one",
        "two", "all", "out", "up", "on", "off", "is", "was", "are", "do", "did", "go", "see", "say", "be", "for", "and",
        "but", "or", "the", "a", "an", "to", "of", "in", "at", "by", "as", "if", "its", "not", "yet", "ok", "oh", "hey",
        "man", "day", "way", "yo", "bro", "guy", "boy", "sir", "god", "okay", "yeah", "well", "look", "wait", "come",
        "please", "sorry", "thanks", "hello", "alright", "right", "listen", "just", "also", "still", "maybe", "really",
        "stop", "run", "dude", "buddy", "guys", "damn", "shit", "fuck", "jesus", "christ", "then", "there", "here", "what",
        "this", "that",
    ]

    /// Eşya alma bildirimi ("5 Estus Flask", "2 Undead Asylum F2 East Key"): sayı ve büyük harfle başlayan en çok altı
    /// sözcüklük ad, hemen ardından üç noktayla başlayan konuşma cümlesi. Bildirim altyazıyla aynı satırda okununca cümlenin
    /// başına yapışıyordu. Kullanıcı bildirimi (GitHub #1713, Dark Souls Remastered, mobil): "5 Estus Flask..I would hate to
    /// harm you af ter death...So, go now.." diye çevrilip TV'de "5 Estus Şişesi... Ölümden sonra…" görünüyordu. Yalnız
    /// ardından üç nokta ve büyük harfle süren, küçük harf taşıyan en az üç sözcüklük cümle varsa bildirim atılır; cümle
    /// olduğu gibi kalır. Tek başına okunan bildirim ("5 Estus Flask") dokunulmaz.
    private static let pickupNotice = try! NSRegularExpression(pattern:
        #"^\d{1,3}\s+\p{Lu}[\p{L}\p{N}'’\-]*(?:\s+(?:of|the|\p{Lu}[\p{L}\p{N}'’\-]*)){0,5}\s*(?=(?:\.{2,}|…)\s*["'“]?\p{Lu})"#)

    /// Satır başındaki eşya alma bildirimi atılmış konuşma (`pickupNotice`); bildirim yoksa nil. Windows
    /// (OcrNoise.WithoutPickupNotice) ve Android (OcrNoise.withoutPickupNotice) aynı.
    static func withoutPickupNotice(_ line: String) -> String? {
        guard let first = line.first, first.isASCII, first.isNumber,
              let match = pickupNotice.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range, in: line) else { return nil }
        let rest = String(line[range.upperBound...])
        guard rest.split(whereSeparator: \.isWhitespace).count >= 3, rest.contains(where: \.isLowercase) else { return nil }
        return rest
    }

    /// Parça konuşma işaretinin okunuşu mu: nil değil; true ise rakam ya da daire ("0", "O", "1").
    private static func leadingMark(_ token: String) -> Bool? {
        if token.allSatisfy({ bullets.contains($0) }) { return false }
        if token == "0" || token == "O" { return true }
        if token.count == 1, glyphLetters.contains(token.first!) { return false }
        let marks = token.filter { !markPunctuation.contains($0) && !bullets.contains($0) && !markJunk.contains($0) }
        guard !marks.isEmpty, marks.count <= 3, marks.allSatisfy({ strokes.contains($0) }) else { return nil }
        // Tek başına "I" zamirdir; önünde noktalama varsa (";I..") işarettir. Tırnakla başlayan "I" (alıntı) ve tireyle
        // kekeleyen "I-I" zamirdir.
        if marks == "I" && (token.first == "I" || token.first == "\"" || token.first == "“") { return nil }
        if isStutter(token) { return nil }
        // Tire, alt çizgi, tırnak ya da madde imi yapışmış "1" sayı değil işarettir (".1-", "1_•"): cümle sonu aranmaz.
        let junk = token.contains { bullets.contains($0) || markJunk.contains($0) }
        return !junk && marks.allSatisfy { $0 == "1" }
    }

    /// Tireyle kekeleyen zamir ("I-I", "I-I-I,"); "II-I" kekeleme değil işarettir (#1576).
    private static func isStutter(_ token: String) -> Bool {
        let core = Array(token.reversed().drop(while: { ".,;:!?".contains($0) }).reversed())
        guard core.count >= 3, core.count % 2 == 1 else { return false }
        return core.enumerated().allSatisfy { $0.offset % 2 == 0 ? $0.element == "I" : "-–—".contains($0.element) }
    }

    /// Satır başında kendi başına işaret olan kırıntı: tek açılan parantez ("( Niggas..."), noktalamalı simge harfi ("h:",
    /// "f.", "h'", "N'"), tek kapanan parantez ya da kesme (") What the hell", "' Eat my…"), açılan parantezli çizgi
    /// ("(III"), renkli adın "Y" okunuşu ("Y", "(Y.", "yr", `isNameRemnant`) ya da başka bir işaretten sonra gelen tire
    /// ("I - We can..."). En çok dört parça atılır ("k' ) N' v You a bitch…", #1576 beta.121).
    private static func isLooseMark(_ token: String, afterMark: Bool) -> Bool {
        if ["(", "[", ")", "]", "'", "’"].contains(token) { return true }
        if afterMark && !token.isEmpty && token.allSatisfy({ "-–—".contains($0) }) { return true }
        if isNameRemnant(token, afterMark: afterMark) { return true }
        // Açılan parantezli çizgi ("(III There's…", "[i Little digging…"; #1735 beta.124; tek çizgide zamir "(I" değil) ve kesmeli büyük simge harfi ("N'"; #1576 beta.121).
        if (2...4).contains(token.count), token.first == "(" || token.first == "[",
           token.dropFirst().allSatisfy({ strokes.contains($0) }), token != "(I", token != "[I" { return true }
        if token.count == 2, let first = token.first, let lower = first.lowercased().first, glyphLetters.contains(lower),
           token.last == "'" || token.last == "’" { return true }
        guard token.count >= 2, let first = token.first, glyphLetters.contains(first) else { return false }
        return token.dropFirst().allSatisfy { ".,;:'’".contains($0) }
    }

    /// Büyük harfle başlayıp iki noktayla biten tek sözcüklü ad ("Lucia:", "Bae-Luxe:").
    private static func isBareLabel(_ token: String) -> Bool {
        guard token.count >= 3, token.last == ":", let first = token.first, first.isUppercase else { return false }
        let body = token.dropFirst().dropLast()
        return body.allSatisfy({ $0.isLetter || "'’.-".contains($0) }) && body.contains(where: \.isLowercase)
    }

    /// Açılan parantez yapışmış konuşan adı ("[Billy:", "(Lucia:"); kapanan parantez yok.
    private static func isBracketedLabel(_ token: String) -> Bool {
        guard token.count >= 4, let first = token.first, first == "[" || first == "(" else { return false }
        return isBareLabel(String(token.dropFirst()))
    }

    /// Renkli konuşan adının (Roxy, Bae-Luxe…) "Y", "Y.", "(Y.", "yr", "Yr." okunuşu (#1576 beta.121, GTA 6: "Y Stupid-ass
    /// nigga.", "yr Stupid-ass nigga.", "(Y. He gonna have to…", "h' y Ay, real-ass…"). Küçük "y" yalnız başka bir işaretten
    /// sonra kırıntıdır ("y" İspanyolcada sözcüktür). Ardından küçük harfle süren okuma ("Y o, I got…", "Y up.", "Y ago:")
    /// adın ya da sözcüğün bölünmüş halidir; withoutLeadingMark onu büyük harf koşuluyla korur. Windows
    /// (OcrNoise.IsNameRemnant) ve Android (OcrNoise.isNameRemnant) aynı kuralı uygular.
    private static func isNameRemnant(_ token: String, afterMark: Bool) -> Bool {
        let opened = token.drop(while: { $0 == "(" })
        let core = String(opened.reversed().drop(while: { ".,;:'’".contains($0) }).reversed())
        return core == "Y" || core == "Yr" || core == "yr" || (afterMark && token == "y")
    }

    /// Renkli konuşan adının "I", "I.", "I:", "I.-", "I," okunuşu (#1576 beta.120, GTA 6: "I. How you know...", "I: Yeah,
    /// all the way...", "I - They gotta be tracking it!", "I Them sneakers sold out..."). Ardından (başka işaretler atlanarak)
    /// büyük harfle başlayan ve zamir "I" olmayan sözcük gelirse işarettir; "I," ancak hemen ardından işaret gelirse ("I,
    /// Ili. You see..."; "I, for one" ve "I, Jason" kalır). Kekeleyen "I-I" ve "I - I don't know." dokunulmaz.
    /// Windows (OcrNoise.NameMark) ve Android (OcrNoise.nameMark) aynı kuralı uygular.
    private static func nameMark(_ tokens: [String], at index: Int) -> Bool? {
        var token = tokens[index]
        if isLooseMark(token, afterMark: index > 0) { return false }
        // Noktalamalı tek harf ("I.", "I:", "L]") ardından küçük harfle süren sözcük: adın okunuşu, cümle öncekinden sürüyor.
        if index == 0, isContinuationMark(token), index + 1 < tokens.count,
           tokens[index + 1].first?.isLowercase == true { return false }
        // Küçük "i" kırıntısından sonraki en çok iki harfli küçük parça ("i if Maybe... I kill you!"; #1735 g1029, renkli
        // "Mattia:" adının okunuşu): ardından büyük harfle cümle başlatan sık sözcük gelirse o da kırıntıdır.
        if index == 1, tokens[0] == "i", (1...2).contains(token.count), token.allSatisfy({ $0.isLetter && $0.isLowercase }),
           index + 1 < tokens.count, startsSentence(tokens[index + 1]), !isPronounI(tokens[index + 1]) { return false }
        // Konuşan adının önündeki tek büyük simge harfi ("J Lucia: All that,"; #1576 beta.121).
        if token.count == 1, let c = token.first, c.isUppercase, let lower = c.lowercased().first, glyphLetters.contains(lower),
           index + 1 < tokens.count, isBareLabel(tokens[index + 1]) { return false }
        // Renkli adın "It:" okunuşu ("It: Oh, fuck."; #1677 beta.122, GTA 6): ardından büyük harfle başlayan sözcük
        // gelirse işarettir. Ad sanılınca TV'de cümlenin başında "It:" görünüyordu.
        if token == "It:" || token == "lt:" {
            guard index + 1 < tokens.count,
                  let first = tokens[index + 1].drop(while: { "\"'“‘".contains($0) }).first,
                  first.isLetter, first.isUppercase else { return nil }
            return false
        }
        // Renkli adın tek büyük harf okunuşu ("G Yeah, good idea.", "L. I mean, we've been…", "F - Yeah, I know.",
        // "D, I got Maleek settled."; #1735 beta.127, GTA 6): ardından (tire atlanarak) büyük harfle başlayan sık sözcük ya da
        // zamir gelirse işarettir. Ad ("J Lucia was here.", "J. Edgar") ve başlık kalır (Windows: OcrNoise.NameMark).
        if isLetterMark(token) {
            var after = index + 1
            while after < tokens.count, isLooseMark(tokens[after], afterMark: true) { after += 1 }
            return after < tokens.count && startsSentence(tokens[after]) ? false : nil
        }
        // Açılan parantezli "I" ("[I Whole world is just full…"; #1735 beta.125, GTA 6): satırda kapanışı yoksa renkli adın
        // okunuşudur, ardından gelen sözcük aynı koşulla (büyük harf, zamir değil) bakılır. "(I mean)", "(I Want You) is…"
        // gibi kapanan parantez korunur.
        if let open = token.first, open == "[" || open == "(", token.count >= 2 {
            let close: Character = open == "[" ? "]" : ")"
            if tokens.contains(where: { $0.contains(close) }) { return nil }
            token.removeFirst()
        }
        guard token.first == "I", token.dropFirst().allSatisfy({ ".,;:-–—".contains($0) }) else { return nil }
        var next = index + 1
        while next < tokens.count, leadingMark(tokens[next]) != nil || isLooseMark(tokens[next], afterMark: true) { next += 1 }
        guard next < tokens.count else { return nil }
        if token == "I," && next == index + 1 { return nil }
        let word = tokens[next]
        // "I: I'm just doing me", "I. I'm gonna try Abe" (#1735 beta.127): tek iki nokta ya da tek noktadan sonra gelen zamir
        // kekeleme değil, adın okunuşunun ardından başlayan cümledir. "I... I'm", "I - I don't know" kalır.
        let named = (token == "I:" || token == "I.") && next == index + 1
            && (word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’"))
        if !named && (word == "I" || ["I'", "I’", "I-", "I–", "I—"].contains(where: { word.hasPrefix($0) })) { return nil }
        guard let letter = word.drop(while: { "\"'“‘".contains($0) }).first, letter.isLetter, letter.isUppercase else { return nil }
        return false
    }

    /// Renkli adın noktalamalı tek harf okunuşu ("I.", "I:", "i;", "L]"): İngilizcede ardından küçük harfle süren sözcük
    /// gelemez. Virgül yok ("I, for one"). Windows (IsContinuationMark) ve Android (isContinuationMark) aynı.
    static func isContinuationMark(_ token: String) -> Bool {
        let chars = Array(token)
        return chars.count == 2 && "IilL".contains(chars[0]) && ".:;]".contains(chars[1])
    }

    /// Zamir "I" ve kısaltmaları ("I", "I'm", "I'll").
    private static func isPronounI(_ word: String) -> Bool {
        word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’")
    }

    /// Renkli adın tek büyük harf okunuşu: "G", "L.", "D,", "W:" (A, I, O, U, Y sözcük ya da başka kuralla ayrı).
    private static func isLetterMark(_ token: String) -> Bool {
        let chars = Array(token)
        guard chars.count == 1 || chars.count == 2, "BCDEFGHJKLMNPQRSTVWXZ".contains(chars[0]) else { return false }
        return chars.count == 1 || ".,:;".contains(chars[1])
    }

    /// Tek harf işaretinden sonra cümle başlatan sözcük: büyük harfli sık sözcük ya da zamir ("Yeah", "I", "He's", "In").
    private static func startsSentence(_ word: String) -> Bool {
        let core = word.drop(while: { "\"'“‘".contains($0) })
        guard let first = core.first, first.isUppercase else { return false }
        let stem = String(core.prefix(while: { $0.isLetter })).lowercased()
        return commonWords.contains(stem) || sentencePronouns.contains(stem)
    }

    private static let sentencePronouns: Set<String> = ["i", "he", "she", "we", "they", "let", "nah", "uh"]

    /// Bir okumanın ne kadar sözcük gibi göründüğü: düzgün sözcüklerin harfleri artı, çöp ve karışık büyük-küçük
    /// harfli parçalar ("CESAREiVJütt'h") eksi sayılır (Windows: OcrNoise.Score).
    public static func score(_ text: String) -> Int {
        var score = 0
        for token in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let core = split(token).1
            let letters = String(core.filter(\.isLetter))
            guard !letters.isEmpty else { continue }
            // Sözcük ortasındaki parantez ("the[lil") de okuma karışıklığıdır.
            let clean = cleanCore(core) == core && normalCase(core) && !core.contains(where: { "[]()".contains($0) })
                && !vowelless(letters)
            score += clean ? letters.count : -2 * letters.count
        }
        return score
    }

    /// Okuma çöp gibi mi: harflerinin altıda birinden çoğu bozuk sözcüklerde (karışık büyük-küçük harf, simge, ünlüsüz
    /// "Gtt"). Altyazılar geçişte birbirinin üstüne solarken yazı tanıma iki satırı karıştırıp ("Gtt solkolfege.")
    /// noktayla biten bir çöp okuyordu; nokta yüzünden ilk karede çevriliyor, TV'de anlamsız bir cümle beliriyordu.
    public static func looksGarbled(_ text: String) -> Bool {
        var good = 0, bad = 0
        for token in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let core = split(token).1
            let letters = core.filter(\.isLetter)
            guard !letters.isEmpty else { continue }
            let clean = cleanCore(core) == core && normalCase(core) && !core.contains(where: { "[]()".contains($0) })
                && !vowelless(letters)
            if clean { good += letters.count } else { bad += letters.count }
        }
        return bad * 6 > good + bad
    }

    /// Kapanmayan köşeli ya da normal parantezle bölünmüş okuma ("One [Ikan Ipufl", "ne [Ikan Ipufla"): yazı tanıma
    /// Türkçe "Ç"yi "[" ya da "(" okuyor (PS5'in Türkçe menüsü "Öne Çıkan İpuçları"). Satırda karşılığı olmayan, büyük
    /// harfle başlayan sözcüğe yapışık açılış parantezi taşıyan sözcük bozuk sayılır; eşik `looksGarbled` ile aynıdır
    /// (harflerin altıda birinden çoğu bozuk sözcüklerde). Kapanan parantez ("[Laughs] Come here.") etkilenmez. Yalnız
    /// çevirmene gidecek kararlı satırda kullanılır (Windows: OcrNoise.LooksBracketGarbled, Android: looksBracketGarbled).
    public static func looksBracketGarbled(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var good = 0, bad = 0, bracketed = false
        for token in trimmed.split(whereSeparator: \.isWhitespace).map(String.init) {
            let core = split(token).1
            let letters = core.filter(\.isLetter)
            guard !letters.isEmpty else { continue }
            let chars = Array(token)
            let open = chars.count > 1 && (chars[0] == "[" || chars[0] == "(") && chars[1].isLetter && chars[1].isUppercase
                && !trimmed.contains(chars[0] == "[" ? "]" : ")")
            if open { bracketed = true }
            let clean = !open && cleanCore(core) == core && normalCase(core) && !core.contains(where: { "[]()".contains($0) })
                && !vowelless(letters)
            if clean { good += letters.count } else { bad += letters.count }
        }
        return bracketed && bad * 6 > good + bad
    }

    /// Parça yalnız simgelerden mi oluşuyor (harf ve rakam yok, en az bir `symbols` imi).
    private static func isSymbolOnly(_ core: String) -> Bool {
        !core.isEmpty && !core.contains(where: { $0.isLetter || $0.isNumber })
            && core.unicodeScalars.contains { symbols.contains($0) }
    }

    /// Satır bir okuma kırıntısı mı: altyazı ya da görev değil, ekrandaki küçük bir göstergenin ya da solan satırın yazı
    /// tanımadan kalan parçası ("one ready.", "ar.", "kulak"). En çok üç sözcüklü ve küçük harfle (ya da harf dışı bir
    /// imle) başlayan, ya da hiç gerçek sözcük (en az iki harfli, ünlü taşıyan) taşımayan, ya da çöp gibi okunan satır.
    /// Büyük harfle başlayan kısa konuşma ("Go!", "Okay.") kırıntı değildir. Kırıntı yanındaki uzun konuşmayı "eski"
    /// gösterip altyazıdan attırmaz, görev satırı da sayılmaz (`StickyRows`, `MissionLine`; GitHub #854, #882).
    /// Windows (OcrNoise.IsCrumb) ve Android (OcrNoise.isCrumb) aynı kuralı uygular.
    public static func isCrumb(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if looksGarbled(trimmed) { return true }
        let words = trimmed.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }
        guard words.count <= 3 else { return false }
        if let first = trimmed.first(where: { $0.isLetter || $0.isNumber }), !(first.isLetter && first.isUppercase) { return true }
        return !words.contains { word in
            let letters = word.filter(\.isLetter).lowercased()
            return letters.count >= 2 && letters.contains(where: { "aeiouyäöüıàáâèéêìíîòóôùúû".contains($0) })
        }
    }

    /// Sözcük (harfleri) İngilizcede bir sözcük olamaz: ünlüsüz (`vowelless`), İngilizcede hiç yan yana gelmeyen iki harf
    /// taşıyor ("ijz": "jz") ya da harf-rakam/simge karışık. Yalnız aynı satırın iki okumasından hangisinin bozuk olduğuna
    /// karar verirken kullanılır (`SubtitleStabilizer`); tek başına satır atmaz.
    public static func isNonWord(_ word: String) -> Bool {
        let core = split(word).1
        let letters = String(core.filter(\.isLetter))
        guard letters.count >= 2 else { return false }
        if cleanCore(core) != core || vowelless(letters) { return true }
        let characters = Array(letters.lowercased())
        return zip(characters, characters.dropFirst()).contains { impossiblePairs.contains(String([$0, $1])) }
    }

    /// İngilizce sözcüklerde yan yana gelmeyen harf çiftleri (yazı tanımanın "lives" → "Ijz" gibi uydurmalarında çıkar).
    private static let impossiblePairs: Set<String> = [
        "bx", "cj", "cv", "cx", "dx", "fq", "fx", "gq", "gx", "hx", "jc", "jf", "jg", "jq", "js", "jv", "jw", "jx", "jz",
        "kq", "kx", "mx", "px", "pz", "qb", "qc", "qd", "qf", "qg", "qh", "qj", "qk", "ql", "qm", "qn", "qp", "qr", "qs",
        "qt", "qv", "qw", "qx", "qy", "qz", "sx", "vb", "vf", "vh", "vj", "vm", "vp", "vq", "vw", "vx", "wx", "xj", "xx",
        "zj", "zq", "zx",
    ]

    /// Üç ve daha çok harfli, ünlüsüz ve kısaltma olmayan (tümü büyük harf değil) sözcük: İngilizcede olmaz ("Gtt", "rnnk").
    private static func vowelless(_ letters: String) -> Bool {
        letters.count >= 3 && !letters.allSatisfy(\.isUppercase)
            && !letters.lowercased().contains(where: { "aeiouyäöüıàáâèéêìíîòóôùúû".contains($0) })
            && !interjections.contains(collapsed(letters.lowercased()))
    }

    /// Ünlüsüz ama gerçek ünlemler ("Hmm", "Shh", "Brr", "Grr", "Psst", "Pfft", "Mmm", "Zzz", "Tsk"); art arda tekrarlar tek harf sayılır.
    private static let interjections: Set<String> = ["hm", "m", "sh", "br", "gr", "pst", "pft", "tsk", "hrm", "z", "pht"]

    private static func collapsed(_ text: String) -> String {
        var result = ""
        for character in text where character != result.last { result.append(character) }
        return result
    }

    /// "word", "WORD", "Word", "McDonald", "don't": büyük harf yalnız başta ya da baştan bir dizi.
    private static func normalCase(_ core: String) -> Bool {
        let letters = core.filter(\.isLetter)
        if letters.allSatisfy(\.isUppercase) || letters.dropFirst().allSatisfy(\.isLowercase) { return true }
        // Tek iç büyük harf ("McDonald", "iPhone") olağan; daha fazlası OCR karışıklığıdır.
        return letters.dropFirst().filter(\.isUppercase).count == 1 && letters.filter(\.isLowercase).count >= 2
    }

    /// Kesmeyle başlayan iki ya da üç dik çizgi ("'II", "'ll", "'Il", "’lI", "'III"; #1576 beta.121:
    /// "'III get you some money"): yazı tanıma "I'll"ın baştaki "I"sını kaçırıp kesmeden
    /// sonraki "ll"yi "II" okuyor ("Stranger: 'II bet you did.", GitHub #1443, beta.113 Windows günlüğü). Yalnız konuşmanın
    /// başında (satır başı, konuşan adından ya da cümle sonundan sonra), ardında küçük harfle başlayan sözcük varsa "I'll"
    /// yazılır; kesmesiz "II"/"Il" ("Il est", "Mafia II") ve büyük harfle süren satır (konuşma işareti,
    /// `withoutLeadingMark`) dokunulmaz. Windows (OcrNoise.IsMisreadIll) ve Android (OcrNoise.isMisreadIll) aynı.
    private static func isMisreadIll(lead: String, core: String) -> Bool {
        guard let apostrophe = lead.last, apostrophe == "'" || apostrophe == "’" else { return false }
        return (2...3).contains(core.count) && core.allSatisfy { $0 == "I" || $0 == "l" || $0 == "|" }
    }

    /// "l", "|", "l'm", "|'ll" → "I", "I'm", "I'll" (nil: böyle bir okuma değil).
    private static func misreadI(_ core: String) -> String? {
        guard let first = core.first, first == "l" || first == "|" else { return nil }
        let rest = core.dropFirst()
        if rest.isEmpty { return "I" }
        guard let apostrophe = rest.first, apostrophe == "'" || apostrophe == "’",
              ["m", "ll", "ve", "d"].contains(rest.dropFirst()) else { return nil }
        return "I" + rest
    }

    /// Yalnız ? ! . , ; : işaretlerinden oluşan parça; üç nokta ("...") gerçek noktalamadır.
    private static func isStrayPunctuation(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { "?!.,;:".contains($0) } && !(token.count >= 2 && token.allSatisfy { $0 == "." })
    }

    /// Sözcüğün kendisi; nil ise tamamen çöptür.
    private static func cleanCore(_ core: String) -> String? {
        let letters = core.filter(\.isLetter).count
        let digits = core.filter(\.isNumber).count
        let hasSymbol = core.unicodeScalars.contains { symbols.contains($0) }
        guard letters > 0 else { return core }  // "24", "$500", "…"
        if !hasSymbol && digits == 0 { return core }
        if !hasSymbol && isUsualMix(core) { return core }
        // Gerçek sözcüğe yapışmış çöp: baştaki en az 3 harf korunur ("waters2aljd" → "waters").
        let prefix = core.prefix { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
        if prefix.filter(\.isLetter).count >= 3 { return String(prefix) }
        return nil
    }

    /// "PS5", "R2", "MK2", "2nd", "100m", "4K", "60fps", "x2", "1980s": olağan harf-rakam karışımları.
    private static func isUsualMix(_ core: String) -> Bool {
        // "R2-D2" gibi tireli adlarda her parça ayrı denetlenir.
        core.split(separator: "-").allSatisfy { part in
            let part = String(part)
            guard part.contains(where: \.isNumber) else { return true }
            return usual.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)) != nil
        }
    }

    private static let usual = try! NSRegularExpression(
        pattern: "^(?:[A-Za-z]{1,4}\\d{1,4}|\\d+(?:st|nd|rd|th|s|k|K|m|km|kg|cm|mm|p|x|fps|hp|HP|XP|xp|v|V|D|d)|[xX]\\d{1,3}|\\d+[.,]\\d+[A-Za-z]{0,3}|\\d{1,2}[:.]\\d{2}(?:am|pm|AM|PM)?)$")

    private static func split(_ token: String) -> (String, String, String) {
        let scalars = Array(token.unicodeScalars)
        var start = 0, end = scalars.count
        while start < end, edgePunctuation.contains(scalars[start]) { start += 1 }
        while end > start, edgePunctuation.contains(scalars[end - 1]) { end -= 1 }
        func text(_ range: Range<Int>) -> String {
            var s = String.UnicodeScalarView()
            s.append(contentsOf: scalars[range])
            return String(s)
        }
        return (text(0..<start), text(start..<end), text(end..<scalars.count))
    }
}
