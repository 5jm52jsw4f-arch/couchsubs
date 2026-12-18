// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Yazı tanımanın harf düzeyindeki okuma hataları; çevirmen bunları olduğu gibi taşıyor, çeviride anlamsız karakter
/// olarak görünüyordu (#1576, beta.121 Windows günlükleri: GTA 6 ve Mortal Shell II):
/// - Cümle sonundaki ünlem kesme okunur ("Fuck you'", "Watch your hands'", "Stop honking' You giving me…"): sözcüğe
///   yapışık son kesme, satır sonunda ya da ardından büyük harfle yeni cümle gelirken "!" olur; "!'", "?'", ".'" kesmesi
///   atılır. Söyleyiş kesmesi ("somethin'", "gon'", "ol'") ve satırda açılmış alıntı tırnağı varsa dokunulmaz; satırın
///   ilk sözcüğüne yapışıp ardından cümle süren kesme konuşan adının iki noktasıdır ("Jason' We're…" → "Jason: We're…").
/// - Büyük harfli yazıda sözcük başındaki "W" "VV" okunur ("OVA VVERE GONE"): "W" olur (İngilizcede "vv" ile başlayan
///   sözcük yok).
/// - Büyük harfli yazıda "T" "-r " okunur ("UNTIL -r HE UNDERMETHER ARRIVED", "YET -r HAT WAS"): ardındaki büyük harfli
///   sözcüğe "T" olarak yapışır.
/// - Renkli konuşan adının yanındaki "Yo", "Yup", "Y'know" bölünür ("Y o! Put that…", "Y up, he says…", "Y 'know"): satır
///   başında birleşir.
/// - Büyük harfli yazıda "IT'S" "I-r's" okunur ("I-r's TIME CHILD."), "NEW" "NFW" okunur ("NFW WEAPON ACQUIRED"; çeviri
///   "Silah elde edilmedi" çıkıyordu) ve kısaltmanın kesmesi boşluk okunur ("YOU RE NOT.", "DON T", "LET S", "I M"):
///   büyük harfli bilinen kısaltma kalıpları birleşir. Bu kurallar (repairCaps) ekran yazısında da uygulanır.
/// Windows (OcrLetters.cs) ve Android (OcrLetters.kt) aynı kuralları uygular; ortak deneme ocr-misreads.json "letters".
public enum OcrLetters {
    private static let doubleV = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])([Vv])[Vv](?=\p{L})"#)
    private static let dashedT = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])[-–]r (?=\p{Lu}{2,}(?![\p{Ll}]))"#)
    private static let dashedIt = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])I-r(?=['’][sS](?![\p{L}]))"#)
    private static let nfwNew = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])NFW(?= \p{Lu}{2,})"#)
    /// Küçük harfli iki sözcük arasında "of" "ot" okunur ("Rest at site ot grace", #1677; İngilizcede "ot" sözcüğü yok).
    private static let otOf = try! NSRegularExpression(pattern: #"(?<=\p{Ll} )ot(?= \p{Ll})"#)
    /// Kesmesi boşluk okunmuş büyük harfli kısaltma ("YOU RE", "DON T", "LET S", "I M").
    private static let spacedContraction = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])(?:(YOU|WE|THEY|WHO) (RE|VE|LL)|(DON|CAN|WON|ISN|AREN|DIDN|DOESN|WASN|WEREN|HAVEN|HASN|HADN|SHOULDN|WOULDN|COULDN|AIN) (T)|(IT|THAT|THERE|WHAT|LET|HE|SHE|WHO) (S)|(I) (M|LL|VE))(?![\p{L}'’])"#)
    /// "Y o", "Y up": satır başında ya da konuşan adının hemen ardında ("Freddie: Y o... listen up.", #1735).
    private static let splitYo = try! NSRegularExpression(pattern: #"^((?:\p{Lu}\p{Ll}+: )?)Y (?=(?:o|up|ep|eah|['’]know|['’]all)(?![\p{L}]))"#)
    /// "I'm" satır başında, konuşan adının ardında ya da cümle başında "Pm" okunur ("Pm going home.", "César: Pm here.";
    /// #1735 g1033; İngilizcede "Pm" diye başlayan cümle yok, "PM" saat dokunulmaz).
    private static let pmIm = try! NSRegularExpression(pattern: #"(^(?:\p{Lu}\p{Ll}+: )?|[.!?] )Pm (?=\p{L})"#)
    /// "Hey" "I-ley" okunur (H'nin iki dikmesi "I-l"; #1735 g1033).
    private static let dashedHey = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])I-ley(?!\p{L})"#)
    /// İspanyolca "señor" (#1782, Indiana Jones): yazı tanıma "ñ"yi "ö", "h", "fi", "fl", "ri" ya da "n" okuyor ("seöor",
    /// "Sehor", "sefior"); çeviri motoru bozuk sözcüğü olduğu gibi taşıyordu ("seör"). İngilizcede bu biçimlerde sözcük yok;
    /// "señora", "señorita", "señores" de. Ardından "Adi, señor" ("Adiós" sonundaki "ós" okunmamış; motor "Adi efendi"
    /// çeviriyordu) "Adiós" olur. Windows ve Android aynı.
    private static let senor = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])([Ss])e(?:ö|ő|ô|õ|ó|ò|h|fi|fl|ri|rl|ii|n)(?=or(?:a|ita|es|as)?(?![\p{L}]))"#)
    private static let adios = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])Adi(?:o|ö|ó)?s?(?=[,.!]? [Ss]eñor)"#)
    /// Cümle sonundaki "?" tek "0"/"O" okunur ("These guys didn't think of that 0"; #1735 g1212, Windows beta.126 GTA 6): aynı
    /// replik "?"li ve "0"lı iki satır sayılıp ikinci kez çevriliyor, TV'de çevirinin sonunda "0" görünüyordu. İlk kural yalnız
    /// kapalı bir sözcük listesinden ("that", "it", "you"…) sonra uyguluyordu; "Rocco, the celebrity drug dog 0", "…, Jay 0",
    /// "Yo, whaddup 0" (#1735 g1219, beta.127) kaçıyordu. Artık satırın sonundaki tek "0" ardından sayı gelebilecek bir
    /// sözcükten (`numberWords`: "level", "is", "at", "room"…) sonra gelmiyorsa ve satırda başka rakam yoksa "?" olur; "O"
    /// yalnız küçük harfli sözcükten sonra ("Big O" kalır). "level 0", "is 10", "2 or 0" dokunulmaz. Windows ve Android aynı
    /// (ortak deneme ocr-misreads.json "letters").
    static func withStrayQuestion(_ text: String) -> String {
        guard text.hasSuffix(" 0") || text.hasSuffix(" O"), text.filter(\.isNumber).count <= 1 else { return text }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else { return text }
        let word = tokens[tokens.count - 2]
        guard word.filter(\.isLetter).count >= 2, word.allSatisfy({ $0.isLetter || "'’".contains($0) }),
              let first = word.first, first.isLetter,
              !numberWords.contains(word.lowercased()) else { return text }
        if tokens[tokens.count - 1] == "O" && !first.isLowercase { return text }
        var kept = text
        kept.removeLast()
        while kept.last?.isWhitespace == true { kept.removeLast() }
        return kept + "?"
    }

    /// Ardından sayı gelebilen sözcükler: bunlardan sonraki sondaki "0" gerçek sayıdır ("level 0", "Room 0", "is 0").
    static let numberWords: Set<String> = [
        "level", "lvl", "chapter", "round", "wave", "floor", "page", "number", "no", "num", "score", "rank", "tier", "stage",
        "act", "part", "episode", "ep", "mission", "room", "gate", "platform", "track", "code", "channel", "zone", "sector",
        "area", "lap", "day", "days", "week", "year", "version", "phase", "step", "count", "counter", "countdown", "total",
        "ammo", "health", "is", "was", "are", "were", "be", "been", "at", "to", "of", "from", "by", "plus", "minus", "times",
        "equals", "and", "or", "than", "about", "under", "over", "below", "above", "with", "x", "agent", "player", "team",
        "squad", "unit", "group", "box", "slot", "item", "line", "row", "column", "grade", "class", "type", "model", "mark",
        "degree", "degrees", "percent", "point", "points", "kills", "deaths", "hits", "heat", "wanted", "star", "stars",
        "speed", "gear", "vs", "versus", "only", "just", "exactly", "nearly", "almost", "around", "zero", "into", "down",
        "up", "out", "back", "the", "a", "an", "dial", "press", "hit", "set", "reset", "rated", "seconds", "minutes", "hours",
        "sec", "min", "am", "pm", "ch", "pin", "tag", "noon",
    ]
    /// Kesmeli sözcük sonu ve ardından satır sonu ya da büyük harfle başlayan sözcük ("hands'", "honking' You").
    private static let closingMark = try! NSRegularExpression(pattern: #"(?<=[\p{L}.!?])['’](?=$|\s+["“]?\p{Lu})"#)
    /// Kesmeyle açılan alıntı ("'Real good.", "'my truck is big"); söyleyiş kesmeleri ("'em", "'cause") sayılmaz.
    private static let openingQuote = try! NSRegularExpression(pattern: #"(?:^|\s)['‘’](\p{L}+)"#)
    /// Söyleyişte sözcüğün sonundaki harfin yerine konan kesme ("gon'", "ol'", "wit'", "an'").
    private static let droppedEndings: Set<String> = ["gon", "ol", "wit", "an", "o", "n", "fo", "lil", "tha", "th", "ya", "y", "mo"]
    private static let elisions: Set<String> = [
        "em", "cause", "cuz", "bout", "til", "till", "sup", "round", "kay", "n", "nother", "tis", "twas", "fore", "ere", "ey", "ay",
    ]

    /// Satırın harf hataları düzeltilmiş hali.
    public static func repair(_ line: String) -> String {
        var text = repairWords(repairCaps(repairItalic(line)))
        if text.hasPrefix("Y ") || text.contains(": Y ") { text = replace(splitYo, in: text) { name in name + "Y" } }
        if text.contains("Pm ") { text = replace(pmIm, in: text) { head in head + "I'm " } }
        if text.contains("I-ley") { text = replace(dashedHey, in: text) { _ in "Hey" } }
        if text.range(of: "se", options: .caseInsensitive) != nil {
            text = replace(senor, in: text) { head in head + "eñ" }
            if text.contains("Adi") { text = replace(adios, in: text) { _ in "Adiós" } }
        }
        text = withStrayQuestion(text)
        if text.contains("'") || text.contains("’") { text = exclamations(text) }
        if text.contains(";") {
            text = replace(semicolonName, in: text) { name in notSpeakers.contains(name.lowercased()) ? name + "; " : name + ": " }
        }
        if text.contains(",..") || text.contains(".-.") { text = replace(mixedDots, in: text) { _ in "..." } }
        if text.contains("..") { text = replace(twoDots, in: text) { _ in "..." } }
        return text
    }

    /// İtalik yazı tipi (GitHub #1882, Windows beta.130, Stranger Than Heaven demosu; günlüklerde motora giden ~400 satırın
    /// ~110'unda): yazı tanıma eğik "l"yi ve "I"yı "/" okuyor, kesmenin önüne boşluk koyuyor, "t"yi "f" okuyor ("Where the
    /// he// did he go!?", "See this fe//a here?", "/ gotta eat something...", "/t's not even a coincidence!", "You're a
    /// slippery rat, /'// give you that.", "Why don 'f you fry looking for the ac/ua/ ki//er?", "You're not gettin ' away",
    /// "We had fo remind him."). Bozuk satır çeviri motoruna olduğu gibi gidiyordu. Onarım:
    /// - Tek başına "/" (satır başında ya da boşluktan sonra), ardından başka "/" ya da "to" dışında en az iki küçük harfli
    ///   sözcük geliyorsa "I" olur ("/ saw him", "/ / was"); "press / to" (tuş simgesi) dokunulmaz.
    /// - Harfe değen "//" "ll" olur ("he//", "ki//", "A//", "rea//y", "/'//" → "I'll").
    /// - Sözcükteki tek "/" "l", "t" (sözcük başında "I") okunuşlarından bilinen sözcük listesinde (ocr-words.txt) tek bir
    ///   sözcük çıkıyorsa o olur ("Fee/" → "Feel", "Be/" → "Bet", "o/d" → "old", "/t's" → "It's", "JUS/" → "JUST"); aynı
    ///   sözcükteki "f" de "t" sayılabilir ("/itf/e" → "little"). Çıkmazsa sözcük başındaki "/" küçük harften önce "l" olur
    ///   ("/ived" → "lived"); bilinen sözcüğün sonundaki "/" satır sonunda ya da büyük harften önce "!" olur ("Dammit/").
    ///   "and/or", "he/she" (iki yanı da bilinen sözcük), rakama değen "/" ("1/2", "24/7") ve "km/h" dokunulmaz.
    /// - Kesmenin önündeki boşluk atılır: "don 't", "YOU 're", "I 've" (yalnız olumsuzluk kökleri ve zamirler), "gettin '"
    ///   → "gettin'"; olumsuzluk kökünden sonraki "'f" "'t" olur ("don 'f", "don'f").
    /// - Tek başına "fo" sözcükten önce "to" olur (İngilizcede "fo" diye sözcük yok).
    /// Diğer oyunların ~28 bin günlük satırında yalnız birkaç bozuk okuma değişiyor. Windows (OcrLetters.cs) ve Android
    /// (OcrLetters.kt) aynı; ortak deneme ocr-misreads.json "letters" (#1882 örnekleri).
    public static func repairItalic(_ line: String) -> String {
        var text = line
        if text.contains("/") {
            text = replace(loneSlash, in: text) { _ in "I" }
            text = repairSlashWords(text)
        }
        if text.contains("'") || text.contains("’") {
            text = replaceMatches(spacedMark, in: text) { groups in
                let base = groups[1], mark = groups[2], tail = groups[3]
                let lower = base.lowercased()
                if (tail == "t" || tail == "f") && negations.contains(lower) { return base + mark + "t" }
                if tail != "t" && tail != "f" && pronouns.contains(lower) { return base + mark + tail }
                return nil
            }
            text = replaceMatches(stuckNegation, in: text) { groups in
                negations.contains(groups[1].lowercased()) ? groups[1] + groups[2] + "t" : nil
            }
            text = replace(droppedG, in: text) { mark in mark }
        }
        if text.contains("fo ") { text = replace(foTo, in: text) { _ in "to" } }
        return text
    }

    private static let loneSlash = try! NSRegularExpression(pattern: #"(?<![^\s])/(?=\s+(?:/|(?!to(?!\p{L}))\p{Ll}{2}))"#)
    private static let spacedMark = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])(\p{L}+) (['’])(t|f|re|ll|ve|m|d|s)(?![\p{L}'’])"#)
    private static let stuckNegation = try! NSRegularExpression(pattern: #"(?<![\p{L}'’])(\p{L}+)(['’])f(?![\p{L}'’])"#)
    private static let droppedG = try! NSRegularExpression(pattern: #"(?<=\p{Ll}in) (['’])(?=$|[\s.,!?])"#)
    private static let foTo = try! NSRegularExpression(pattern: #"(?<![\p{L}'’/])fo(?= \p{L})"#)
    /// Olumsuzluk kısaltmalarının kökleri ("don't", "wasn't") ve kesmeyle kısalan zamirler ("you're", "I've").
    static let negations: Set<String> = [
        "don", "can", "won", "didn", "doesn", "isn", "aren", "wasn", "weren", "haven", "hasn", "hadn", "shouldn", "wouldn",
        "couldn", "ain", "mustn", "needn",
    ]
    static let pronouns: Set<String> = ["i", "you", "we", "they", "he", "she", "it", "that", "there", "what", "who", "let"]
    private static let contractionTails: Set<String> = ["t", "re", "ll", "ve", "m", "d", "s"]

    /// Harf, "/" ve kesmeden oluşan, "/" içeren sözcükleri onarır.
    private static func repairSlashWords(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        var index = 0
        func isRunChar(_ c: Character) -> Bool { (c.isASCII && c.isLetter) || c == "/" || c == "'" || c == "’" }
        while index < chars.count {
            guard isRunChar(chars[index]) else { result.append(chars[index]); index += 1; continue }
            var end = index
            while end < chars.count, isRunChar(chars[end]) { end += 1 }
            let run = String(chars[index..<end])
            let before = index > 0 ? chars[index - 1] : nil
            let after = end < chars.count ? chars[end] : nil
            let rest = String(chars[end...])
            // "/'//" ("I'll") harfsiz olsa da kesmeli kısaltmadır.
            if run.contains("/"), run.contains(where: { ($0.isASCII && $0.isLetter) || $0 == "'" || $0 == "’" }),
               before?.isNumber != true, after?.isNumber != true,
               let fixed = repairedSlashRun(run, rest: rest) {
                result += fixed
            } else {
                result += run
            }
            index = end
        }
        return result
    }

    private static func repairedSlashRun(_ run: String, rest: String) -> String? {
        // Baştaki ve sondaki kesme ("'em", alıntı) dokunulmadan kalır.
        var body = Substring(run)
        var lead = "", trail = ""
        while let first = body.first, first == "'" || first == "’" { lead.append(first); body.removeFirst() }
        while let last = body.last, last == "'" || last == "’" { trail = String(last) + trail; body.removeLast() }
        let marks = body.filter { $0 == "'" || $0 == "’" }
        guard marks.count <= 1 else { return nil }
        if let markIndex = body.firstIndex(where: { $0 == "'" || $0 == "’" }) {
            let head = String(body[..<markIndex]), tail = String(body[body.index(after: markIndex)...])
            let realTail = tail.replacingOccurrences(of: "/", with: "l")
            guard contractionTails.contains(realTail.lowercased()) else { return nil }
            let fixedTail = realTail.count > 1 && realTail.allSatisfy(\.isUppercase) ? realTail.uppercased() : realTail.lowercased()
            let fixedHead: String
            if head == "/" { fixedHead = "I" } else if head.contains("/") {
                guard let word = repairedSlashWord(head, lineEnd: false) else { return nil }
                fixedHead = word
            } else { fixedHead = head }
            guard !fixedHead.isEmpty else { return nil }
            return lead + fixedHead + String(body[markIndex]) + fixedTail + trail
        }
        let lineEnd = trail.isEmpty && rest.range(of: #"^(?:\s*$|\s+["“\p{Lu}])"#, options: .regularExpression) != nil
        guard let word = repairedSlashWord(String(body), lineEnd: lineEnd) else { return nil }
        return lead + word + trail
    }

    /// "/" içeren tek sözcük (kesmesiz).
    static func repairedSlashWord(_ word: String, lineEnd: Bool) -> String? {
        let letters = word.filter { $0.isASCII && $0.isLetter }
        guard !letters.isEmpty, word.allSatisfy({ ($0.isASCII && $0.isLetter) || $0 == "/" }) else { return nil }
        let parts = word.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 2, parts.allSatisfy({ $0.count >= 2 && knownWords.contains($0.lowercased()) }) { return nil }
        let upper = letters.count >= 2 && letters.allSatisfy(\.isUppercase)
        var lower = Array(word.lowercased())
        // Harfe değen "//" "ll".
        var i = 0
        while i + 1 < lower.count {
            if lower[i] == "/", lower[i + 1] == "/", (i > 0 && lower[i - 1].isLetter) || (i + 2 < lower.count && lower[i + 2].isLetter) {
                lower[i] = "l"; lower[i + 1] = "l"; i += 2
            } else { i += 1 }
        }
        let slashes = lower.indices.filter { lower[$0] == "/" }
        var fixed: String?
        if slashes.isEmpty {
            fixed = String(lower)
        } else {
            // Tek harfin ardındaki "/" ("I/ uh," virgül okunuşu) sözcük sayılmaz.
            guard slashes.count <= 3, slashes[0] == 0 || letters.count >= 2 else { return nil }
            let fs = lower.indices.filter { lower[$0] == "f" }.prefix(2)
            var hits: [String: Int] = [:]
            func visit(_ chars: [Character], _ k: Int, _ ls: Int) {
                if k == slashes.count {
                    let candidate = String(chars)
                    if knownWords.contains(candidate) { hits[candidate] = max(hits[candidate] ?? -1, ls) }
                    return
                }
                let at = slashes[k]
                for letter: Character in at == 0 ? ["l", "t", "i"] : ["l", "t"] {
                    var next = chars
                    next[at] = letter
                    visit(next, k + 1, ls + (letter == "l" ? 1 : 0))
                }
            }
            for mask in 0..<(1 << fs.count) {
                var chars = lower
                for (bit, at) in fs.enumerated() where mask & (1 << bit) != 0 { chars[at] = "t" }
                visit(chars, 0, 0)
            }
            let ranked = hits.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            if let best = ranked.first, ranked.count == 1 || ranked[1].value < best.value {
                fixed = best.key
            } else if ranked.isEmpty {
                let stem = String(lower.dropLast())
                if slashes == [lower.count - 1], lineEnd, knownWords.contains(stem) {
                    return (word.first!.isUppercase ? stem.prefix(1).uppercased() + stem.dropFirst() : stem) + "!"
                }
                if slashes == [0], lower.count >= 3, lower[1...].allSatisfy(\.isLetter), word.dropFirst().allSatisfy(\.isLowercase) {
                    fixed = "l" + String(lower.dropFirst())
                }
            }
        }
        guard let result = fixed else { return nil }
        if upper { return result.uppercased() }
        if word.first!.isUppercase || (word.first == "/" && result.first == "i") {
            return result.prefix(1).uppercased() + result.dropFirst()
        }
        return result
    }

    /// Bütün eşleşmeyi gruplarla değiştirir; nil dönerse eşleşme olduğu gibi kalır.
    private static func replaceMatches(_ regex: NSRegularExpression, in text: String, with make: ([String]) -> String?) -> String {
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let groups = (0..<match.numberOfRanges).map { i in Range(match.range(at: i), in: text).map { String(text[$0]) } ?? "" }
            if let replacement = make(groups) { result.replaceSubrange(range, with: replacement) }
        }
        return result
    }

    /// Konuşan adının iki noktası noktalı virgül okunur ("Jason; Here go.", "Tyrone; Y'all…", GitHub #1735 GTA 6): satırın başındaki tek büyük harfli sözcükten sonraki "; " iki nokta olur (sık sözcükler "Okay;", "Well;" dokunulmaz). Üç noktanın arasına virgül ya da tire karışır ("Hey,.. you", "Shit.-. who"): üç nokta olur. Windows ve Android aynı.
    private static let semicolonName = try! NSRegularExpression(pattern: #"^(\p{Lu}\p{Ll}+); (?=\p{L})"#)
    private static let mixedDots = try! NSRegularExpression(pattern: #"(?<=\p{L}),\.\.(?!\.)|(?<=\p{L})\.-\.(?!\.)"#)
    /// Noktalı virgülle biten ama konuşan adı olmayan sık sözcükler.
    private static let notSpeakers: Set<String> = ["okay", "ok", "well", "yes", "no", "now", "then", "and", "but", "so", "fine", "sure", "right", "look", "listen", "wait", "oh", "hey", "yeah", "however", "anyway", "first", "also", "note"]

    /// İki nokta: yazı tanıma üç noktanın birini kaçırıyor ("..Now I must bid farewell..", "So, go now.."). Aynı replik bir
    /// okunuşta "..." bir okunuşta ".." olunca çeviri belleği tutmuyor, tekrar eden replik yeniden ve başka türlü
    /// çevriliyordu (GitHub #1713, Dark Souls Remastered). Üç nokta olur; dört ve daha çok nokta dokunulmaz.
    private static let twoDots = try! NSRegularExpression(pattern: #"(?<!\.)\.\.(?!\.)"#)

    /// Yalnız harf karışmaları ("VV", "-r HE", "I-r's", "NFW", "YOU RE", "site ot grace"): ekran yazısında da güvenli (ünlem ve "Y o"
    /// kuralları altyazıya özgü). Windows ve Android aynı.
    public static func repairCaps(_ line: String) -> String {
        var text = line
        if text.contains("V") || text.contains("v") { text = replace(doubleV, in: text) { $0 == "V" ? "W" : "w" } }
        if text.contains("-r ") || text.contains("–r ") { text = replace(dashedT, in: text) { _ in "T" } }
        if text.contains("I-r") { text = replace(dashedIt, in: text) { _ in "IT" } }
        if text.contains("NFW") { text = replace(nfwNew, in: text) { _ in "NEW" } }
        if text.contains(" ot ") { text = replace(otOf, in: text) { _ in "of" } }
        if text.contains(" ") {
            var result = text
            for match in spacedContraction.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                for group in stride(from: 1, to: match.numberOfRanges, by: 2) {
                    guard let head = Range(match.range(at: group), in: text), let tail = Range(match.range(at: group + 1), in: text) else { continue }
                    result.replaceSubrange(range, with: "\(text[head])'\(text[tail])")
                    break
                }
            }
            text = result
        }
        return text
    }

    /// İnce kenarlıklı yazı tipinde (GTA 5, Android ML Kit, CS-5EVH2Y) harfler bölünüp birleşir: "m" "rn"/"ri"/"rri"/"rm",
    /// "n" "rn"/"ri", "d" "cl", "h" "li" okunur ("He's dead to rie", "waste of tirne", "Corme on", "This is rriy rissiori,
    /// clog. We're goirng.", "deacl"). Aynı replik her karede başka bozuk okunup ayrı satır olarak çevriliyordu. Bilinen
    /// sözcük listesinde (Resources/ocr/ocr-words.txt) olmayan küçük harfli sözcük, bu değişimlerle (en çok üç yerde) listeden
    /// tek bir sözcüğe dönüşüyorsa onarılır; listedeki sözcüklere ("corn", "burn", "clear", "lie", "clay") ve büyük harfli
    /// sözcüklere dokunulmaz, birden çok sözcüğe dönüşebilen okuma olduğu gibi kalır. Windows ve Android aynı.
    public static func repairWords(_ line: String) -> String {
        guard !knownWords.isEmpty, line.contains(where: { "rcl".contains($0) }) else { return line }
        var result = ""
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            result += repairedWord(word) ?? word
            word = ""
        }
        for character in line {
            if character.isASCII, character.isLetter { word.append(character) } else { flush(); result.append(character) }
        }
        flush()
        return result
    }

    /// Harf karışması değişimleri (okunan → asıl).
    private static let letterSwaps: [(read: [Character], real: [Character])] = [
        ("rri", "m"), ("rn", "m"), ("rn", "n"), ("rm", "m"), ("ri", "m"), ("ri", "n"), ("cl", "d"), ("li", "h"),
    ].map { (Array($0.0), Array($0.1)) }

    static let knownWords: Set<String> = {
        guard let url = Bundle.module.url(forResource: "ocr-words", withExtension: "txt", subdirectory: "ocr"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Set(text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }()

    private static func repairedWord(_ word: String) -> String? {
        guard word.count >= 2 else { return nil }
        let rest = word.dropFirst()
        if rest.contains(where: { $0.isUppercase }) { return nil }
        let lower = word.lowercased()
        if knownWords.contains(lower) { return nil }
        guard lower.contains("rn") || lower.contains("ri") || lower.contains("rm") || lower.contains("cl") || lower.contains("li") else { return nil }
        var hits = Set<String>()
        swapVariants(Array(lower), from: 0, depth: 0) { candidate in
            if knownWords.contains(candidate) { hits.insert(candidate) }
        }
        guard hits.count == 1, let fixed = hits.first else { return nil }
        return word.first!.isUppercase ? fixed.prefix(1).uppercased() + fixed.dropFirst() : fixed
    }

    private static func swapVariants(_ word: [Character], from start: Int, depth: Int, _ visit: (String) -> Void) {
        guard depth < 3, start < word.count else { return }
        for index in start..<word.count {
            // Sözcük başında "m" yalnız "r" okunup ardındaki "i" kalır ("rissiori" → "mission").
            let swaps = index == 0 ? letterSwaps + [(Array("ri"), Array("mi"))] : letterSwaps
            for swap in swaps where index + swap.read.count <= word.count && Array(word[index..<index + swap.read.count]) == swap.read {
                let changed = Array(word[..<index]) + swap.real + Array(word[(index + swap.read.count)...])
                visit(String(changed))
                swapVariants(changed, from: index + swap.real.count, depth: depth + 1, visit)
            }
        }
    }

    private static func exclamations(_ line: String) -> String {
        let all = NSRange(line.startIndex..., in: line)
        // Satırda alıntı tırnağı açılmışsa sondaki kesme onu kapatıyor olabilir.
        for match in openingQuote.matches(in: line, range: all) {
            guard let range = Range(match.range(at: 1), in: line) else { continue }
            if !elisions.contains(line[range].lowercased()) { return line }
        }
        var result = line
        for match in closingMark.matches(in: line, range: all).reversed() {
            guard let range = Range(match.range, in: line) else { continue }
            let before = line[..<range.lowerBound]
            guard let last = before.last else { continue }
            if ".!?".contains(last) {
                result.replaceSubrange(range, with: "")
                continue
            }
            let letters = before.reversed().prefix(while: { $0.isLetter })
            let word = String(letters.reversed()).lowercased()
            let wordStart = before.index(before.endIndex, offsetBy: -letters.count)
            // Kısaltmadan sonra yapışan kesme ("can't'") atılır; satırın ilk sözcüğünden sonraki kesme konuşan adının iki
            // noktasıdır ("Jason' We're selling…" → "Jason: We're…").
            if wordStart > line.startIndex, "'’".contains(line[line.index(before: wordStart)]) {
                result.replaceSubrange(range, with: "")
                continue
            }
            if word.hasSuffix("in") || droppedEndings.contains(word) { continue }
            let speaker = wordStart == line.startIndex && letters.last?.isUppercase == true && range.upperBound < line.endIndex
            result.replaceSubrange(range, with: speaker ? ":" : "!")
        }
        return result
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with make: (String) -> String) -> String {
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let group = match.numberOfRanges > 1 ? Range(match.range(at: 1), in: text).map { String(text[$0]) } ?? "" : ""
            result.replaceSubrange(range, with: make(group))
        }
        return result
    }
}
