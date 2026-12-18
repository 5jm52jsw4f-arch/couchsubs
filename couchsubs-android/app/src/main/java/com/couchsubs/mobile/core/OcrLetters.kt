// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * Yazı tanımanın harf düzeyindeki okuma hataları; çevirmen bunları olduğu gibi taşıyor, çeviride anlamsız karakter
 * olarak görünüyordu (#1576, beta.121 Windows günlükleri: GTA 6 ve Mortal Shell II):
 * - Cümle sonundaki ünlem kesme okunur ("Fuck you'", "Watch your hands'", "Stop honking' You giving me…"): sözcüğe
 *   yapışık son kesme, satır sonunda ya da ardından büyük harfle yeni cümle gelirken "!" olur; "!'", "?'", ".'" kesmesi
 *   atılır. Söyleyiş kesmesi ("somethin'", "gon'", "ol'") ve satırda açılmış alıntı tırnağı varsa dokunulmaz; satırın
 *   ilk sözcüğüne yapışıp ardından cümle süren kesme konuşan adının iki noktasıdır ("Jason' We're…" → "Jason: We're…").
 * - Büyük harfli yazıda sözcük başındaki "W" "VV" okunur ("OVA VVERE GONE"): "W" olur (İngilizcede "vv" ile başlayan
 *   sözcük yok).
 * - Büyük harfli yazıda "T" "-r " okunur ("UNTIL -r HE UNDERMETHER ARRIVED", "YET -r HAT WAS"): ardındaki büyük harfli
 *   sözcüğe "T" olarak yapışır.
 * - Renkli konuşan adının yanındaki "Yo", "Yup", "Y'know" bölünür ("Y o! Put that…", "Y up, he says…", "Y 'know"): satır
 *   başında birleşir.
 * - Büyük harfli yazıda "IT'S" "I-r's" okunur ("I-r's TIME CHILD."), "NEW" "NFW" okunur ("NFW WEAPON ACQUIRED"; çeviri
 *   "Silah elde edilmedi" çıkıyordu) ve kısaltmanın kesmesi boşluk okunur ("YOU RE NOT.", "DON T", "LET S", "I M"):
 *   büyük harfli bilinen kısaltma kalıpları birleşir. Bu kurallar (repairCaps) ekran yazısında da uygulanır.
 * Mac/iPhone (OcrLetters.swift) ve Windows (OcrLetters.cs) aynı kuralları uygular; ortak deneme ocr-misreads.json "letters".
 */
object OcrLetters {
    private val doubleV = Regex("""(?<![\p{L}'’])([Vv])[Vv](?=\p{L})""")
    private val dashedT = Regex("""(?<![\p{L}\p{N}])[-–]r (?=\p{Lu}{2,}(?!\p{Ll}))""")
    private val dashedIt = Regex("""(?<![\p{L}'’])I-r(?=['’][sS](?!\p{L}))""")
    private val nfwNew = Regex("""(?<![\p{L}'’])NFW(?= \p{Lu}{2,})""")

    /** Küçük harfli iki sözcük arasında "of" "ot" okunur ("Rest at site ot grace", #1677; İngilizcede "ot" yok). */
    private val otOf = Regex("""(?<=\p{Ll} )ot(?= \p{Ll})""")

    /** Kesmesi boşluk okunmuş büyük harfli kısaltma ("YOU RE", "DON T", "LET S", "I M"). */
    private val spacedContraction = Regex("""(?<![\p{L}'’])(?:(YOU|WE|THEY|WHO) (RE|VE|LL)|(DON|CAN|WON|ISN|AREN|DIDN|DOESN|WASN|WEREN|HAVEN|HASN|HADN|SHOULDN|WOULDN|COULDN|AIN) (T)|(IT|THAT|THERE|WHAT|LET|HE|SHE|WHO) (S)|(I) (M|LL|VE))(?![\p{L}'’])""")
    /** "Y o", "Y up": satır başında ya da konuşan adının hemen ardında ("Freddie: Y o... listen up.", #1735). */
    private val splitYo = Regex("""^((?:\p{Lu}\p{Ll}+: )?)Y (?=(?:o|up|ep|eah|['’]know|['’]all)(?!\p{L}))""")

    /**
     * "I'm" satır başında, konuşan adının ardında ya da cümle başında "Pm" okunur ("Pm going home.", "César: Pm here.";
     * #1735 g1033; İngilizcede "Pm" diye başlayan cümle yok, "PM" saat dokunulmaz).
     */
    private val pmIm = Regex("""(^(?:\p{Lu}\p{Ll}+: )?|[.!?] )Pm (?=\p{L})""")
    /** "Hey" "I-ley" okunur (H'nin iki dikmesi "I-l"; #1735 g1033). */
    private val dashedHey = Regex("""(?<![\p{L}'’])I-ley(?!\p{L})""")
    /**
     * İspanyolca "señor" (#1782, Indiana Jones): yazı tanıma "ñ"yi "ö", "h", "fi", "fl", "ri" ya da "n" okuyor ("seöor",
     * "Sehor", "sefior"); çeviri motoru bozuk sözcüğü olduğu gibi taşıyordu ("seör"). İngilizcede bu biçimlerde sözcük yok;
     * "señora", "señorita", "señores" de. Ardından "Adi, señor" ("Adiós" sonundaki "ós" okunmamış; motor "Adi efendi"
     * çeviriyordu) "Adiós" olur. Windows ve Mac aynı.
     */
    private val senor = Regex("""(?<![\p{L}'’])([Ss])e(?:ö|ő|ô|õ|ó|ò|h|fi|fl|ri|rl|ii|n)(?=or(?:a|ita|es|as)?(?![\p{L}]))""")
    private val adios = Regex("""(?<![\p{L}'’])Adi(?:o|ö|ó)?s?(?=[,.!]? [Ss]eñor)""")

    /**
     * Cümle sonundaki "?" tek "0"/"O" okunur ("These guys didn't think of that 0"; #1735 g1212, Windows beta.126 GTA 6): aynı
     * replik "?"li ve "0"lı iki satır sayılıp ikinci kez çevriliyor, TV'de çevirinin sonunda "0" görünüyordu. İlk kural yalnız
     * kapalı bir sözcük listesinden ("that", "it", "you"…) sonra uyguluyordu; "Rocco, the celebrity drug dog 0", "…, Jay 0",
     * "Yo, whaddup 0" (#1735 g1219, beta.127) kaçıyordu. Artık satırın sonundaki tek "0" ardından sayı gelebilecek bir
     * sözcükten ([numberWords]: "level", "is", "at", "room"…) sonra gelmiyorsa ve satırda başka rakam yoksa "?" olur; "O"
     * yalnız küçük harfli sözcükten sonra ("Big O" kalır). "level 0", "is 10", "2 or 0" dokunulmaz. Windows ve Mac/iPhone aynı
     * (ortak deneme ocr-misreads.json "letters").
     */
    internal fun withStrayQuestion(text: String): String {
        if (!(text.endsWith(" 0") || text.endsWith(" O")) || text.count { it.isDigit() } > 1) return text
        val tokens = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (tokens.size < 2) return text
        val word = tokens[tokens.size - 2]
        if (word.count { it.isLetter() } < 2 || !word.all { it.isLetter() || it == '\'' || it == '’' } || !word[0].isLetter() ||
            word.lowercase(java.util.Locale.ROOT) in numberWords
        ) return text
        if (tokens.last() == "O" && !word[0].isLowerCase()) return text
        return text.dropLast(1).trimEnd() + "?"
    }

    /** Ardından sayı gelebilen sözcükler: bunlardan sonraki sondaki "0" gerçek sayıdır ("level 0", "Room 0", "is 0"). */
    internal val numberWords = setOf(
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
    )

    /** Kesmeli sözcük sonu ve ardından satır sonu ya da büyük harfle başlayan sözcük ("hands'", "honking' You"). */
    private val closingMark = Regex("""(?<=[\p{L}.!?])['’](?=$|\s+["“]?\p{Lu})""")

    /** Kesmeyle açılan alıntı ("'Real good.", "'my truck is big"); söyleyiş kesmeleri ("'em", "'cause") sayılmaz. */
    private val openingQuote = Regex("""(?:^|\s)['‘’](\p{L}+)""")

    /** Söyleyişte sözcüğün sonundaki harfin yerine konan kesme ("gon'", "ol'", "wit'", "an'"). */
    private val droppedEndings = setOf("gon", "ol", "wit", "an", "o", "n", "fo", "lil", "tha", "th", "ya", "y", "mo")
    private val elisions = setOf(
        "em", "cause", "cuz", "bout", "til", "till", "sup", "round", "kay", "n", "nother", "tis", "twas", "fore", "ere", "ey", "ay",
    )

    /** Satırın harf hataları düzeltilmiş hali. */
    fun repair(line: String): String {
        var text = repairWords(repairCaps(repairItalic(line)))
        if (text.startsWith("Y ") || text.contains(": Y ")) text = splitYo.replace(text, "\$1Y")
        if ("Pm " in text) text = pmIm.replace(text) { m -> m.groupValues[1] + "I'm " }
        if ("I-ley" in text) text = dashedHey.replace(text, "Hey")
        if (text.contains("se", ignoreCase = true)) {
            text = senor.replace(text, "\$1eñ")
            if ("Adi" in text) text = adios.replace(text, "Adiós")
        }
        text = withStrayQuestion(text)
        if ('\'' in text || '’' in text) text = exclamations(text)
        if (';' in text) text = semicolonName.replace(text) { m ->
            if (m.groupValues[1].lowercase() in notSpeakers) m.value else m.groupValues[1] + ": "
        }
        if (",.." in text || ".-." in text) text = mixedDots.replace(text, "...")
        if (".." in text) text = twoDots.replace(text, "...")
        return text
    }

    /**
     * İtalik yazı tipi (GitHub #1882, Windows beta.130, Stranger Than Heaven demosu): yazı tanıma eğik "l"yi ve "I"yı "/"
     * okuyor, kesmenin önüne boşluk koyuyor, "t"yi "f" okuyor ("Where the he// did he go!?", "/ gotta eat something...",
     * "/t's not even…", "/'// give you that.", "Why don 'f you fry looking for the ac/ua/ ki//er?", "gettin '", "fo remind").
     * Tek başına "/" ardından küçük harfli sözcük (ya da "/") gelince "I" ("press / to" dokunulmaz); harfe değen "//" "ll";
     * sözcükteki tek "/" "l"/"t" (başta "I") okunuşlarından bilinen sözcük listesinde tek sözcük çıkıyorsa o (aynı sözcükte
     * "f" "t" sayılabilir); çıkmazsa sözcük başındaki "/" küçük harften önce "l", bilinen sözcüğün sonundaki "/" satır sonunda
     * "!"; "and/or", "1/2", "km/h" dokunulmaz. Kesmenin önündeki boşluk atılır ("don 't", "YOU 're", "gettin '"); "don'f"
     * "don't"; tek başına "fo" "to" olur. Mac (OcrLetters.swift) ve Windows (OcrLetters.cs) aynı; ocr-misreads.json "letters".
     */
    fun repairItalic(line: String): String {
        var text = line
        if ('/' in text) {
            text = loneSlash.replace(text, "I")
            text = repairSlashWords(text)
        }
        if ('\'' in text || '’' in text) {
            text = spacedMark.replace(text) { m ->
                val head = m.groupValues[1]
                val mark = m.groupValues[2]
                val tail = m.groupValues[3]
                val lower = head.lowercase()
                when {
                    (tail == "t" || tail == "f") && lower in negations -> head + mark + "t"
                    tail != "t" && tail != "f" && lower in pronouns -> head + mark + tail
                    else -> m.value
                }
            }
            text = stuckNegation.replace(text) { m ->
                if (m.groupValues[1].lowercase() in negations) m.groupValues[1] + m.groupValues[2] + "t" else m.value
            }
            text = droppedG.replace(text, "\$1")
        }
        if ("fo " in text) text = foTo.replace(text, "to")
        return text
    }

    private val loneSlash = Regex("""(?<![^\s])/(?=\s+(?:/|(?!to(?!\p{L}))\p{Ll}{2}))""")
    private val spacedMark = Regex("""(?<![\p{L}'’])(\p{L}+) (['’])(t|f|re|ll|ve|m|d|s)(?![\p{L}'’])""")
    private val stuckNegation = Regex("""(?<![\p{L}'’])(\p{L}+)(['’])f(?![\p{L}'’])""")
    private val droppedG = Regex("""(?<=\p{Ll}in) (['’])(?=$|[\s.,!?])""")
    private val foTo = Regex("""(?<![\p{L}'’/])fo(?= \p{L})""")
    private val lineEndAfter = Regex("""^(?:\s*$|\s+["“\p{Lu}])""")

    /** Olumsuzluk kısaltmalarının kökleri ("don't", "wasn't") ve kesmeyle kısalan zamirler ("you're", "I've"). */
    internal val negations = setOf(
        "don", "can", "won", "didn", "doesn", "isn", "aren", "wasn", "weren", "haven", "hasn", "hadn", "shouldn", "wouldn",
        "couldn", "ain", "mustn", "needn",
    )
    internal val pronouns = setOf("i", "you", "we", "they", "he", "she", "it", "that", "there", "what", "who", "let")
    private val contractionTails = setOf("t", "re", "ll", "ve", "m", "d", "s")

    private fun isAsciiLetter(c: Char) = c in 'a'..'z' || c in 'A'..'Z'
    private fun isRunChar(c: Char) = isAsciiLetter(c) || c == '/' || c == '\'' || c == '’'
    private fun isMark(c: Char) = c == '\'' || c == '’'

    private fun repairSlashWords(text: String): String {
        val result = StringBuilder(text.length)
        var index = 0
        while (index < text.length) {
            if (!isRunChar(text[index])) { result.append(text[index]); index++; continue }
            var end = index
            while (end < text.length && isRunChar(text[end])) end++
            val run = text.substring(index, end)
            val beforeDigit = index > 0 && text[index - 1].isDigit()
            val afterDigit = end < text.length && text[end].isDigit()
            // "/'//" ("I'll") harfsiz olsa da kesmeli kısaltmadır.
            val fixed = if ('/' in run && run.any { isAsciiLetter(it) || isMark(it) } && !beforeDigit && !afterDigit) {
                repairedSlashRun(run, text.substring(end))
            } else null
            result.append(fixed ?: run)
            index = end
        }
        return result.toString()
    }

    private fun repairedSlashRun(run: String, rest: String): String? {
        // Baştaki ve sondaki kesme ("'em", alıntı) dokunulmadan kalır.
        var start = 0
        var stop = run.length
        while (start < stop && isMark(run[start])) start++
        while (stop > start && isMark(run[stop - 1])) stop--
        val lead = run.substring(0, start)
        val trail = run.substring(stop)
        val body = run.substring(start, stop)
        val marks = body.count { isMark(it) }
        if (marks > 1) return null
        if (marks == 1) {
            val at = body.indexOfFirst { isMark(it) }
            val head = body.substring(0, at)
            val realTail = body.substring(at + 1).replace('/', 'l')
            if (realTail.lowercase() !in contractionTails) return null
            val fixedTail = if (realTail.length > 1 && realTail.all { it.isUpperCase() }) realTail.uppercase() else realTail.lowercase()
            val fixedHead = when {
                head == "/" -> "I"
                '/' in head -> repairedSlashWord(head, lineEnd = false) ?: return null
                else -> head
            }
            if (fixedHead.isEmpty()) return null
            return lead + fixedHead + body[at] + fixedTail + trail
        }
        val lineEnd = trail.isEmpty() && lineEndAfter.containsMatchIn(rest)
        val repaired = repairedSlashWord(body, lineEnd) ?: return null
        return lead + repaired + trail
    }

    /** "/" içeren tek sözcük (kesmesiz). */
    internal fun repairedSlashWord(word: String, lineEnd: Boolean): String? {
        val letters = word.filter { isAsciiLetter(it) }
        if (letters.isEmpty() || !word.all { isAsciiLetter(it) || it == '/' }) return null
        val parts = word.split('/')
        if (parts.size == 2 && parts.all { it.length >= 2 && it.lowercase() in knownWords }) return null
        val upper = letters.length >= 2 && letters.all { it.isUpperCase() }
        val lower = word.lowercase().toCharArray()
        // Harfe değen "//" "ll".
        var i = 0
        while (i + 1 < lower.size) {
            if (lower[i] == '/' && lower[i + 1] == '/' && ((i > 0 && lower[i - 1].isLetter()) || (i + 2 < lower.size && lower[i + 2].isLetter()))) {
                lower[i] = 'l'; lower[i + 1] = 'l'; i += 2
            } else i++
        }
        val slashes = lower.indices.filter { lower[it] == '/' }
        var result: String? = null
        if (slashes.isEmpty()) {
            result = String(lower)
        } else {
            // Tek harfin ardındaki "/" ("I/ uh," virgül okunuşu) sözcük sayılmaz.
            if (slashes.size > 3 || (slashes[0] != 0 && letters.length < 2)) return null
            val fs = lower.indices.filter { lower[it] == 'f' }.take(2)
            val hits = HashMap<String, Int>()
            fun visit(chars: CharArray, k: Int, ls: Int) {
                if (k == slashes.size) {
                    val candidate = String(chars)
                    if (candidate in knownWords) hits[candidate] = maxOf(hits[candidate] ?: -1, ls)
                    return
                }
                val at = slashes[k]
                for (letter in if (at == 0) "lti" else "lt") {
                    val next = chars.copyOf()
                    next[at] = letter
                    visit(next, k + 1, ls + if (letter == 'l') 1 else 0)
                }
            }
            for (mask in 0 until (1 shl fs.size)) {
                val chars = lower.copyOf()
                fs.forEachIndexed { bit, at -> if (mask and (1 shl bit) != 0) chars[at] = 't' }
                visit(chars, 0, 0)
            }
            val ranked = hits.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
            if (ranked.isNotEmpty() && (ranked.size == 1 || ranked[1].value < ranked[0].value)) {
                result = ranked[0].key
            } else if (ranked.isEmpty()) {
                val stem = String(lower, 0, lower.size - 1)
                if (slashes == listOf(lower.size - 1) && lineEnd && stem in knownWords) {
                    return (if (word[0].isUpperCase()) stem[0].uppercaseChar() + stem.substring(1) else stem) + "!"
                }
                if (slashes == listOf(0) && lower.size >= 3 && lower.drop(1).all { it.isLetter() } && word.drop(1).all { it.isLowerCase() }) {
                    result = "l" + String(lower, 1, lower.size - 1)
                }
            }
        }
        val fixed = result ?: return null
        if (upper) return fixed.uppercase()
        if (word[0].isUpperCase() || (word[0] == '/' && fixed[0] == 'i')) return fixed[0].uppercaseChar() + fixed.substring(1)
        return fixed
    }

    /** Konuşan adının iki noktası noktalı virgül okunur ("Jason; Here go.", "Tyrone; Y'all…", GitHub #1735 GTA 6): satırın başındaki tek büyük harfli sözcükten sonraki "; " iki nokta olur (sık sözcükler "Okay;", "Well;" dokunulmaz). Üç noktanın arasına virgül ya da tire karışır ("Hey,.. you", "Shit.-. who"): üç nokta olur. Windows ve Mac aynı. */
    private val semicolonName = Regex("""^(\p{Lu}\p{Ll}+); (?=\p{L})""")
    private val mixedDots = Regex("""(?<=\p{L}),\.\.(?!\.)|(?<=\p{L})\.-\.(?!\.)""")
    /** Noktalı virgülle biten ama konuşan adı olmayan sık sözcükler. */
    private val notSpeakers = setOf("okay", "ok", "well", "yes", "no", "now", "then", "and", "but", "so", "fine", "sure", "right", "look", "listen", "wait", "oh", "hey", "yeah", "however", "anyway", "first", "also", "note")

    /**
     * İki nokta: yazı tanıma üç noktanın birini kaçırıyor ("..Now I must bid farewell..", "So, go now.."). Aynı replik bir
     * okunuşta "..." bir okunuşta ".." olunca çeviri belleği tutmuyor, tekrar eden replik yeniden ve başka türlü
     * çevriliyordu (GitHub #1713, Dark Souls Remastered). Üç nokta olur; dört ve daha çok nokta dokunulmaz.
     */
    private val twoDots = Regex("""(?<!\.)\.\.(?!\.)""")

    /**
     * Yalnız harf karışmaları ("VV", "-r HE", "I-r's", "NFW", "YOU RE", "site ot grace"): ekran yazısında da güvenli (ünlem ve "Y o"
     * kuralları altyazıya özgü). Mac/iPhone ve Windows aynı.
     */
    /**
     * İnce kenarlıklı yazı tipinde (GTA 5, Android ML Kit, CS-5EVH2Y) harfler bölünüp birleşir: "m" "rn"/"ri"/"rri"/"rm",
     * "n" "rn"/"ri", "d" "cl", "h" "li" okunur ("He's dead to rie", "waste of tirne", "Corme on", "This is rriy rissiori,
     * clog. We're goirng.", "deacl"). Aynı replik her karede başka bozuk okunup ayrı satır olarak çevriliyordu. Bilinen
     * sözcük listesinde (core/Sources/CouchSubsCore/Resources/ocr/ocr-words.txt) olmayan küçük harfli sözcük, bu
     * değişimlerle (en çok üç yerde) listeden tek bir sözcüğe dönüşüyorsa onarılır; listedeki sözcüklere ("corn", "burn",
     * "clear", "lie", "clay") ve büyük harfli sözcüklere dokunulmaz, birden çok sözcüğe dönüşebilen okuma olduğu gibi
     * kalır. Mac/iPhone ve Windows aynı.
     */
    fun repairWords(line: String): String {
        if (knownWords.isEmpty() || line.none { it == 'r' || it == 'c' || it == 'l' }) return line
        val result = StringBuilder(line.length)
        val word = StringBuilder()
        fun flush() {
            if (word.isEmpty()) return
            val text = word.toString()
            result.append(repairedWord(text) ?: text)
            word.setLength(0)
        }
        for (c in line) {
            if (c in 'a'..'z' || c in 'A'..'Z') word.append(c) else { flush(); result.append(c) }
        }
        flush()
        return result.toString()
    }

    /** Harf karışması değişimleri (okunan → asıl). */
    private val letterSwaps = listOf(
        "rri" to "m", "rn" to "m", "rn" to "n", "rm" to "m", "ri" to "m", "ri" to "n", "cl" to "d", "li" to "h",
    )
    private val firstLetterSwaps = letterSwaps + ("ri" to "mi")

    /** Bilinen İngilizce sözcükler (ocr-words.txt; Mac/iPhone ve Windows aynı dosya; Java kaynağı olarak paketlenir). */
    val knownWords: Set<String> by lazy {
        val text = OcrLetters::class.java.getResourceAsStream("/ocr-words.txt")?.use { String(it.readBytes(), Charsets.UTF_8) }
            ?: return@lazy emptySet()
        text.lineSequence().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }.toHashSet()
    }

    private fun repairedWord(word: String): String? {
        if (word.length < 2) return null
        if (word.drop(1).any { it.isUpperCase() }) return null
        val lower = word.lowercase()
        if (lower in knownWords) return null
        if (listOf("rn", "ri", "rm", "cl", "li").none { it in lower }) return null
        val hits = HashSet<String>()
        swapVariants(lower, 0, 0, hits)
        val fix = hits.singleOrNull() ?: return null
        return if (word[0].isUpperCase()) fix.replaceFirstChar { it.uppercaseChar() } else fix
    }

    private fun swapVariants(word: String, start: Int, depth: Int, hits: MutableSet<String>) {
        if (depth >= 3) return
        for (i in start until word.length) {
            // Sözcük başında "m" yalnız "r" okunup ardındaki "i" kalır ("rissiori" → "mission").
            for ((read, real) in if (i == 0) firstLetterSwaps else letterSwaps) {
                if (!word.startsWith(read, i)) continue
                val changed = word.substring(0, i) + real + word.substring(i + read.length)
                if (changed in knownWords) hits.add(changed)
                swapVariants(changed, i + real.length, depth + 1, hits)
            }
        }
    }

    fun repairCaps(line: String): String {
        var text = line
        if ('V' in text || 'v' in text) text = doubleV.replace(text) { if (it.groupValues[1] == "V") "W" else "w" }
        if ("-r " in text || "–r " in text) text = dashedT.replace(text, "T")
        if ("I-r" in text) text = dashedIt.replace(text, "IT")
        if ("NFW" in text) text = nfwNew.replace(text, "NEW")
        if (" ot " in text) text = otOf.replace(text, "of")
        if (' ' in text) text = spacedContraction.replace(text) { match ->
            val g = (1 until match.groups.size step 2).firstOrNull { match.groups[it] != null }
            if (g == null) match.value else "${match.groups[g]!!.value}'${match.groups[g + 1]!!.value}"
        }
        return text
    }

    private fun exclamations(line: String): String {
        // Satırda alıntı tırnağı açılmışsa sondaki kesme onu kapatıyor olabilir.
        if (openingQuote.findAll(line).any { it.groupValues[1].lowercase() !in elisions }) return line
        return closingMark.replace(line) { match ->
            val index = match.range.first
            val last = line[index - 1]
            if (last == '.' || last == '!' || last == '?') return@replace ""
            var start = index
            while (start > 0 && line[start - 1].isLetter()) start--
            val word = line.substring(start, index).lowercase()
            // Kısaltmadan sonra yapışan kesme ("can't'") atılır; satırın ilk sözcüğünden sonraki kesme konuşan adının iki
            // noktasıdır ("Jason' We're selling…" → "Jason: We're…").
            if (start > 0 && (line[start - 1] == '\'' || line[start - 1] == '’')) return@replace ""
            if (word.endsWith("in") || word in droppedEndings) return@replace match.value
            val speaker = start == 0 && start < index && line[start].isUpperCase() && match.range.last + 1 < line.length
            if (speaker) ":" else "!"
        }
    }
}
