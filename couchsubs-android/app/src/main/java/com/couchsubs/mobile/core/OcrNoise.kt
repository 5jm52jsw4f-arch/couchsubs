// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * Süslü yazı tiplerinde, solan ya da titreyen altyazıda yazı tanıma bazı sözcükleri harf, rakam ve simge karışımı
 * çöpe çevirir ("ou$3e", "waters2aljd"). Sözcük ortasında simge ya da harflerle rakamların iç içe geçtiği parçalar
 * atılır; gerçek bir sözcüğe yapışmış çöp sözcükten ayrılır. "PS5", "R2", "2nd", "100m", "$500" gibi olağan biçimler
 * korunur (Mac ve Windows'taki OcrNoise ile aynı kurallar).
 */
object OcrNoise {
    private const val SYMBOLS = "$@#%^*_=|\\~<>{}¢£¥§©®°±µ¶¤"
    private val leadingNumber = Regex("^\\d+(?:m|km|ft|yd)?[.?!:;]?$")
    private val usual = Regex(
        "^(?:[A-Za-z]{1,4}\\d{1,4}|\\d+(?:st|nd|rd|th|s|k|K|m|km|kg|cm|mm|p|x|fps|hp|HP|XP|xp|v|V|D|d)|[xX]\\d{1,3}|\\d+[.,]\\d+[A-Za-z]{0,3}|\\d{1,2}[:.]\\d{2}(?:am|pm|AM|PM)?)$"
    )

    /** [keepIdentifiers]: oyun telefonundaki kullanıcı adı ve etiketler ("@vice.305", "#NightRide", "2gether") çöp sayılmaz. */
    fun clean(line: String, keepIdentifiers: Boolean = false): String {
        // Eşya alma bildirimi (withoutPickupNotice) baştaki sayı aşağıda atılmadan ayrılır; sayısız ad ("Estus Flask")
        // cümleye yapışık kalıyordu (#1713).
        if (!keepIdentifiers) withoutPickupNotice(line)?.let { return clean(it) }
        val kept = mutableListOf<String>()
        val tokens = line.split(Regex("\\s+")).filter { it.isNotEmpty() }
        for ((index, token) in tokens.withIndex()) {
            // Kumanda simgesinin yeri (ButtonIcons.MARKER) çöp değildir.
            // Telefonda ([keepIdentifiers]) tek başına para simgesi mesajın parçasıdır ("$ in your mailbox"; beta.100'de
            // listede "$" düşüyordu).
            if (token[0] == ButtonIcons.MARKER ||
                (keepIdentifiers && (GamePhoneText.containsIdentifier(token) || GamePhoneText.isWrittenChatWord(token) ||
                    (token.codePointCount(0, token.length) == 1 &&
                        Character.getType(token.codePointAt(0)) == Character.CURRENCY_SYMBOL.toInt())))) {
                kept.add(token)
                continue
            }
            val (lead, core, trail) = split(token)
            // Konuşmanın başında kesmeyle okunan "'II" "I'll"dır (isMisreadIll).
            if (trail.isEmpty() && isMisreadIll(lead, core) && index + 1 < tokens.size &&
                tokens[index + 1].firstOrNull { it.isLetter() }?.isLowerCase() == true &&
                (kept.isEmpty() || kept.last().last() in ":.?!…")
            ) {
                kept.add(lead.dropLast(1) + "I'll")
                continue
            }
            // Tek başına "l" ya da "|" çoğu zaman yanlış okunmuş "I"dır; ardından küçük harfle başlayan sözcük yoksa
            // ve token ?/! ile bitmiyorsa altyazı kutusunun kenarı olabilir.
            val pronoun = misreadI(core)
            if (pronoun != null) {
                val next = if (index + 1 < tokens.size) tokens[index + 1].firstOrNull { it.isLetter() } ?: '\u0000' else '\u0000'
                val endsQuestionOrExclamation = trail.any { it == '?' || it == '!' }
                if (pronoun != "I" || next.isLowerCase() || endsQuestionOrExclamation) kept.add(lead + pronoun + trail)
                continue
            }
            // Yalnız "?!", ".", "," gibi işaretlerden oluşan parça: satır başında ya da cümle bittikten sonra yazı tanımanın
            // uydurmasıdır; sözcükten ayrı düşmüşse sözcüğe yapışır ("going ?!").
            if (core.isEmpty() && isStrayPunctuation(token)) {
                if (kept.isNotEmpty() && kept.last().last() !in ".?!…,;:") kept[kept.size - 1] = kept.last() + token
                continue
            }
            // Harfsiz, rakamsız ve yalnız simgeden oluşan parça ("_", "~", "=") yazı tanımanın uydurmasıdır: renkli
            // sözcüğün açık zeminde kaybolan harfleri "_" okunuyordu ("Get in the _ eedboat", GitHub #854, GTA 6).
            if (isSymbolOnly(core)) {
                if (trail.isNotEmpty() && kept.isNotEmpty()) kept[kept.size - 1] = kept.last() + trail
                continue
            }
            val fixed = cleanCore(core)
            if (fixed != null) kept.add(lead + fixed + trail)
            // Atılan çöpün ardındaki noktalama cümleye aittir ("ou$3e," → virgül kalır).
            else if (trail.isNotEmpty() && kept.isNotEmpty()) kept[kept.size - 1] = kept.last() + trail
        }
        // Altyazının yanındaki göstergenin sayısı satırın başına yapışıyor ("9? We'll lose", "23m CESARE: Here!").
        if (kept.size >= 3 && leadingNumber.matches(kept[0]) && kept[1][0].isUpperCase()) kept.removeAt(0)
        val cleaned = kept.joinToString(" ")
        return if (keepIdentifiers) cleaned else withoutLeadingMark(cleaned)
    }

    /** Satır sonunda yazı tanımanın uydurduğu kapanış imleri (altyazı kutusunun ya da ekran öğesinin kenarı). */
    private const val TRAIL_CLOSERS = ")]}|¦"

    /**
     * Cümle bittikten sonra satırın sonunda tek başına kalan kırıntı: "1", "l"; dik çizgilerden oluşan konuşma işareti
     * okunuşu ("'Ill", "II", "lll"); simgenin okunuşu olan tek küçük harf ("t"). GitHub #1735 g0049 (beta.131, GTA 6):
     * "Stranger: Fucking pussy! 'Ill" ve "Caden O: Come on, man! Yeah, whoa... t" aynı replik yeniden çevrilip TV'de
     * kırıntıyla tekrar gösteriliyordu. "I'll" gibi sözcükler dokunulmaz. Mac/iPhone ve Windows aynı.
     */
    internal fun isTrailingCrumb(token: String): Boolean {
        if (token == "1" || token == "l") return true
        if (token.length == 1 && token[0] in GLYPH_LETTERS) return true
        val core = token.trimStart('\'', '’', '`')
        return core.length in 2..3 && core.all { it in "Il|1i" } && core.any { it != 'i' }
    }

    /**
     * Satır sonundaki eşsiz kapanış imi atılır: yazı tanıma altyazının bittiği yerdeki kenarı ")", "]", "|" okuyor
     * ("You in?)", "Yen!)", "lid?)", "fixes m)", "Sure, if you … it, ]"; #1735 beta.124: TV'de ve geçmişte "Sen de var
     * mısın?)"). Çevirmen imi olduğu gibi taşıyordu. Yalnız satırda açılışı olmayan kapanış atılır ("(laughs)", "CAPACITY
     * (FULL)", "[DAVY!]" kalır); cümle bittikten sonra tek başına kalan "1", "l" de ("Mamma. 1") kenarın okunuşudur.
     * Gülen yüz (":)") ve harfsiz kalan satır dokunulmaz. Açılış okumanın başka satırındaysa ("(Laughs and" / "coughs)")
     * [others] onu sayar. Altyazı hattı okumanın satırlarına uygular ([Reading.withoutOcrNoise], [Reading.withoutLeadingMarks]);
     * telefon yazısı (keepIdentifiers) bu kuraldan geçmez. Mac/iPhone (OcrNoise.withoutTrailingMark) ve Windows
     * (OcrNoise.WithoutTrailingMark) aynı kuralı uygular.
     */
    fun withoutTrailingMark(line: String, others: String = ""): String {
        val tokens = line.split(Regex("\\s+")).filter { it.isNotEmpty() }.toMutableList()
        if (tokens.size < 2) return line
        var changed = false
        if (tokens.last().all { it in TRAIL_CLOSERS }) {
            // Tek başına kapanış imleri (" )", " ]", " |").
            tokens.removeAt(tokens.size - 1)
            changed = true
        } else if (tokens[tokens.size - 2].last() in ".?!…" && isTrailingCrumb(tokens.last())) {
            // Cümle bittikten sonra tek başına "1", "l", konuşma işaretinin okunuşu ("'Ill", "II") ya da simge harfi ("t").
            tokens.removeAt(tokens.size - 1)
            changed = true
        }
        var last = tokens.last()
        while (last.length > 1 && last.last() in TRAIL_CLOSERS && last[last.length - 2] !in ":;=" &&
            unmatched(others + " " + tokens.joinToString(" "), last.last())
        ) {
            last = last.dropLast(1)
            tokens[tokens.size - 1] = last
            changed = true
        }
        // Satır ortasında sözcüğe yapışık, kapanışı olmayan açılış ("so you can be (together."; #1735 g1219, Windows beta.127
        // GTA 6): yazı tanımanın uydurmasıdır, çeviride Türkçenin ortasında "(" kalıyordu. Yalnız küçük harfle süren sözcüğe
        // yapışık ve satırda (ya da okumanın öbür satırlarında) kapanışı yoksa atılır; "(I mean)", "(laughs)" kalır.
        for (index in 1 until tokens.size) {
            val token = tokens[index]
            if (token.length < 3 || (token[0] != '(' && token[0] != '[') || !token[1].isLetter() || !token[1].isLowerCase()) continue
            val open = token[0]
            val close = if (open == '(') ')' else ']'
            val text = others + " " + tokens.joinToString(" ")
            if (text.count { it == open } <= text.count { it == close }) continue
            tokens[index] = token.drop(1)
            changed = true
        }
        if (!changed || tokens.joinToString("").none { it.isLetter() }) return line
        return tokens.joinToString(" ")
    }

    /** Satırdaki kapanış imi açılışından çok mu ("|" ve "¦" hep eşsizdir). */
    private fun unmatched(text: String, closer: Char): Boolean {
        val opener = when (closer) { ')' -> '('; ']' -> '['; '}' -> '{'; else -> return true }
        return text.count { it == closer } > text.count { it == opener }
    }

    /** Konuşma işaretinin okunuşunda geçen dik çizgi benzeri imler ("II", "ll", "|", "1", "!"). */
    private const val STROKES = "Il|1i!¦"
    /** Konuşma işaretinin okunuşuna yapışan noktalama (";I..", ".1", "I'll"). */
    private const val MARK_PUNCTUATION = ".,;:'’`"
    /** Madde ve daire imleri. */
    private const val BULLETS = "•·●○◦▪■□►▶◆◇"
    /** İşaretin okunuşuna yapışan tire, alt çizgi ve çift tırnak (".1-", "1_•", "lil.--", "Ill..\""; #1443 beta.113). */
    private const val MARK_JUNK = "-_\"“”–—"
    /**
     * Simgenin okunuşu olan tek küçük harf ("e Please text me...", "j Your c", "b Bucke"; #1443 beta.116). Tek başına
     * sözcük olan harfler ("a", "o", "y", "u") ve "I"nın okunuşları ("i", "l") yok.
     */
    private const val GLYPH_LETTERS = "bcdefghjkmnpqrstvwxz"

    /**
     * Büyük harfle başlayan cümlenin önündeki küçük harfli kırıntı ("10 i Oh shit…", "g icy You'll see…", "o As soon we sign…",
     * "lar Nah, I don't wanna…", "is And if anything…"; GitHub #1735 g1446, Windows beta.127 GTA 6): renkli konuşan adı ya da
     * konuşma işareti küçük harf ve rakam parçaları olarak okunuyor, cümleyle birlikte çeviriye gidiyordu. Bir iki parça, her
     * biri en çok dört küçük harf ya da rakam, noktalamasız, en az biri harf taşır; ardından gelen sözcük cümle başı sözcüğüdür
     * ([sentenceOpeners]; "Oh", "Yeah", "As", "And", "You'll") ve cümle en az iki sözcük. Ad ve özel ad ("and Mia, your
     * mamma.", "or Dardan and…", "my God.") ve "I" ("and I said") cümle başı sayılmaz; kırıntıyı yineleyen sözcük ("no No")
     * dokunulmaz. Atılacak parça sayısı, yoksa 0. Windows (LowercaseCrumbs) ve Mac/iPhone (lowercaseCrumbs) aynı.
     */
    internal fun lowercaseCrumbs(tokens: List<String>): Int {
        for (count in 1..2) {
            if (tokens.size < count + 2) break
            val crumbs = tokens.take(count)
            if (!crumbs.all { t -> t.length in 1..4 && t.all { it.code < 128 && (it.isLowerCase() || it.isDigit()) } }) return 0
            val next = tokens[count]
            if (crumbs.none { t -> t.any { it.isLetter() } } || !next.first().isUpperCase()) continue
            val word = next.lowercase(java.util.Locale.ROOT).replace('’', '\'').trimEnd(',', '.', '!', '?', '…')
            if (word !in sentenceOpeners || word in crumbs) return 0
            return count
        }
        return 0
    }

    /**
     * Cümle başında büyük harfle gelen sık sözcükler ([lowercaseCrumbs]). "I", ad, "it", "the", "this", "that" yok (satır ortasında da
     * büyük harfle yazılabilir). Windows ve Mac/iPhone aynı liste.
     */
    internal val sentenceOpeners: Set<String> = setOf(
        "oh", "ah", "uh", "um", "hm", "hmm", "mm", "hey", "yeah", "yes", "yep", "no", "nah", "nope", "well", "okay", "ok",
        "alright", "so", "and", "but", "see", "look", "listen", "maybe", "as", "you", "you're", "you'll", "you've", "we",
        "we're", "we'll", "they", "they're", "what", "why", "how", "where", "who", "when", "come", "c'mon",
        "let's", "please", "wait", "now", "just", "shit", "fuck", "damn", "there", "here", "don't", "can't",
    )

    /**
     * Satır başındaki konuşma işaretinin yazıya dönmüş hali atılır: GTA 6 konuşan kişinin altyazısının soluna çubuk ya da
     * daire simgesi koyuyor, yazı tanıma onu "II", "ill .1", ";I..", "I'll", "0", "•" okuyordu ("II Let's go."). Bu hali
     * ayrı çevriliyor, TV'de cümlenin başında "II" görünüyor, aynı replik iki kez çevrilip işaretli ve işaretsiz okunuşu
     * birbirinin yerine geçiyordu (GitHub #1443). Yalnız satırın başındaki en çok üç parça ve ardından büyük harfle başlayan
     * cümle (en az bir küçük harfli sözcüğüyle; "II Fast Furious" gibi başlık kalır) varsa atılır. Satır ortasındaki "II"
     * ("Mafia II") dokunulmaz; tek başına "I" ancak renkli adın okunuşuysa atılır ([nameMark], #1576); "0"/"O"/"1" ancak cümle noktalamayla bitiyorsa işarettir. Ayrı okunan
     * işaret parçası cümleye satır birleşince yapışır; altyazı hattı birleşmiş satırda da uygular ([Reading.withoutLeadingMarks]).
     * Mac/iPhone (OcrNoise.withoutLeadingMark) ve Windows (OcrNoise.WithoutLeadingMark) aynı kuralı uygular.
     */
    fun withoutLeadingMark(line: String): String {
        withoutPickupNotice(line)?.let { return it }
        val tokens = line.split(Regex("\\s+")).filter { it.isNotEmpty() }
        // Konuşan adına yapışık açılan parantez ("[Billy: Holy shit."; #1576 beta.121): işaret adın önüne yapışmış.
        if (tokens.size > 1 && isBracketedLabel(tokens[0])) return (listOf(tokens[0].drop(1)) + tokens.drop(1)).joinToString(" ")
        val label = garbledLabel(tokens)
        if (label > 0) return tokens.drop(label).joinToString(" ")
        // Renkli adın yalnız imden ("[:") ya da bir iki harf ve iki imden ("Fl.-") oluşan okunuşu ("[: Fuck everyone else,
        // Lu.", "Fl.- Don't stop 'til Cuba."; #1735 g1747, Windows beta.127 GTA 6): ardından büyük harfle cümle başlıyorsa atılır.
        if (tokens.size > 1 && isPunctuatedCrumb(tokens[0]) && startsCapital(tokens[1]) &&
            tokens.drop(1).any { token -> token.any { it.isLowerCase() } }
        ) return tokens.drop(1).joinToString(" ")
        val crumbs = lowercaseCrumbs(tokens)
        if (crumbs > 0) return tokens.drop(crumbs).joinToString(" ")
        // Konuşan adından sonra iki noktanın kapanan parantezli okunuşu ("Villi: I)' Copy that, L."; #1735 g1219): işaret atılır,
        // ad kalır.
        if (tokens.size >= 3 && isBareLabel(tokens[0]) && isParenMark(tokens[1]) &&
            tokens[2].trimStart('"', '\'', '“', '‘').firstOrNull()?.isUpperCase() == true
        ) return (listOf(tokens[0]) + tokens.drop(2)).joinToString(" ")
        // Konuşan adından sonraki işaret ("Lucia: i; So what's up…", "Cop: ( Keep an eye…", "Jason: I. I'm not…"; #1735
        // g1214-1220): ad kalır, cümleye aynı kural uygulanır. Windows ve Mac/iPhone aynı.
        if (tokens.size >= 3 && isBareLabel(tokens[0])) {
            val body = tokens.drop(1).joinToString(" ")
            val cleaned = withoutLeadingMark(body)
            if (cleaned != body && cleaned.any { it.isLetter() }) return tokens[0] + " " + cleaned
        }
        var marks = if (tokens.size >= 3 && tokens[0] == "I" && tokens[1] == "I") 2 else 0
        var digit = false
        while (marks < 4 && marks < tokens.size - 1) {
            val kind = leadingMark(tokens[marks]) ?: nameMark(tokens, marks) ?: break
            digit = digit || kind
            marks++
        }
        if (marks == 0) return line
        // "Yr. Y o, what's up": adın kırıntısından sonraki "Y" küçük harfle süren sözcüğün ("Yo") baş harfidir (#1576).
        if (marks > 1 && tokens[marks - 1] == "Y" && tokens[marks].firstOrNull { it.isLetter() }?.isLowerCase() == true) marks--
        val rest = tokens.drop(marks)
        val first = rest[0]
        // Önceki altyazının süren cümlesinin önündeki ad kırıntısı ("I. it's probably the last one…", "i; has been for
        // nothing.", "L] it's not even…"; #1735 g1029): cümle küçük harfle sürer, yalnız kırıntı atılır.
        // Birden çok işaret parçasından sonra küçük harfle süren cümle ("II ill', • so we'll cross that one first."; #1735 g1245):
        // önceki altyazının süreni, aynı cümle işaretle yeniden çevrilip TV'de tekrar ediyordu. Parçalardan biri madde imi ya da
        // noktalama taşımalı ("Ill be there" gibi tek sözcük kalır); rakam işaretinde uygulanmaz.
        if (marks >= 2 && !digit && rest.size >= 2 && first[0].isLetter() && first[0].isLowerCase() &&
            tokens.take(marks).any { token -> token.any { it in BULLETS || it in MARK_PUNCTUATION || it in MARK_JUNK } }
        ) return rest.joinToString(" ")
        if (marks == 1 && rest.size >= 2 && isContinuationMark(tokens[0]) && first[0].isLetter() && first[0].isLowerCase()) {
            return rest.joinToString(" ")
        }
        val letter = first.firstOrNull { it.isLetter() } ?: return line
        if (!letter.isUpperCase() || first.trimStart('"', '\'', '“', '‘', '(', '[', '¿', '¡').firstOrNull() != letter) return line
        val speaker = first.endsWith(':')
        if (!speaker && first.none { it.isLowerCase() } && first.count { it.isLetter() } > 1) return line
        if (rest.size > 1 && !speaker && rest.drop(1).none { word -> word.firstOrNull { it.isLetter() }?.isLowerCase() == true } &&
            (digit || !hasSentenceBreak(rest))
        ) return line
        if (digit && !SubtitleStabilizer.endsSentence(line)) return line
        return rest.joinToString(" ")
    }

    /**
     * Parçalar arasında cümle sonu var mı ("There. That's Mile Zero."; #1735 g1110): başlık ("II Fast Furious") değil,
     * küçük harfle başlayan sözcüğü olmayan cümlelerdir. Kısaltma ("Mr.", "Dr.") cümle sonu sayılmaz. Mac/iPhone ve Windows aynı.
     */
    internal fun hasSentenceBreak(tokens: List<String>): Boolean {
        for (index in 0 until tokens.size - 1) {
            val word = tokens[index].trimEnd('"', '\'', '”', '’', ')')
            if (word.isEmpty() || word.last() !in ".!?") continue
            val stem = word.filter { it.isLetter() }
            if (stem.length < 2 || stem.lowercase() in SENTENCE_ABBREVIATIONS) continue
            val next = tokens[index + 1].trimStart('"', '\'', '“', '‘')
            if (next.isNotEmpty() && next[0].isUpperCase()) return true
        }
        return false
    }

    private val SENTENCE_ABBREVIATIONS = setOf("mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs")

    /**
     * Bozuk okunmuş konuşan adı: satırın başında en çok üç parça, [GARBLED_LABEL_CHARS] karakter, iki noktayla (ya da harfe
     * yapışık madde imiyle) biten ama geçerli ad olmayan etiket. GTA 6'da aksanlı renkli ad ("Andrés", "Lucia", "Elonzo") her
     * karede başka okunuyordu: "I .utia: Thank you.", "Aru t-es: He's fun.", "I -Ion zo: Y o, I don't know, man.", "And' ds:
     * And you guys…", "res: Holy shit.", "At Adréq• I don't know, man!", "( -Irirniinal: 'Ey, yo!" (GitHub #1735, Windows
     * beta.124). Etiket ad sayılmadığı için cümleyle birlikte motora gidiyor, TV'de çevirinin başında "I .utia:" gibi harfler
     * görünüyor, aynı replik adlı ve adsız iki kez çevriliyordu. Bozukluk belirtisi: bir parçanın harf dışı imle başlaması
     * ("-Ion", ".utia:", "("), son parçanın küçük harfle başlayan en çok üç harfli ya da tireli kırıntı olması ("t-es:", "ds:",
     * "res:"; [commonWords] değil) ya da harfe yapışık madde imi. Ardından büyük harfle başlayan, küçük harf taşıyan cümle
     * gelmeli. Etiketin sonundan geçerli bir ad okunuyorsa ("• Jason:", "J Lucia:") ve parantezli açıklama ("(Sighs):")
     * dokunulmaz; uzun küçük harfli parça ("Kat fill:") ve "Y ago:" da. Dönen değer atılacak parça sayısı (yoksa 0).
     * Windows (OcrNoise.GarbledLabel) ve Mac/iPhone (OcrNoise.garbledLabel) aynı kuralı uygular.
     */
    internal fun garbledLabel(tokens: List<String>): Int {
        // Renkli adın harfleri dik çizgi okunmuşsa ("I III I I a: It's now or never, Jay!"; #1735 g1709, Windows beta.127
        // GTA 6) etiketin önünde çizgi parçaları dizilir; TV'de çevirinin başında "| | |" gibi görünüyordu. Bu dizi etikete
        // sayılır ve etiket bozuktur.
        val strokeCount = strokeRun(tokens)
        val limit = maxOf(3, strokeCount + 1)
        var count = 1
        while (count <= limit && count < tokens.size) {
            val last = tokens[count - 1]
            val bullet = last.length > 1 && last.last() in BULLETS && last[last.length - 2].isLetter()
            val paren = isParenColon(last)
            if (!bullet && !paren && last.last() != ':' && last.last() != '：') { count++; continue }
            val label = tokens.take(count).joinToString(" ")
            if (label.length > GARBLED_LABEL_CHARS || label.none { it.isLetter() }) return 0
            // İki noktası kapanan parantez ve kesme okunan ad ("Vimta)' Southwest. Go.", "Villi-I)' Target is below.", "Wii
            // MI-I)' Dinghy... set... go!"; #1735 g1219, Windows beta.127 GTA 6, renkli "Vinny:"): etikette açılış yoksa bozuk
            // addır, atılır. Ardından büyük harfle başlayan, küçük harf taşıyan cümle gelmeli.
            if (paren) {
                if ('(' in label || '[' in label) return 0
                val opening = tokens[count].trimStart('"', '\'', '“', '‘', '¿', '¡')
                return if (opening.firstOrNull()?.isUpperCase() == true &&
                    tokens.drop(count).any { token -> token.any { it.isLowerCase() } }) count else 0
            }
            val questioned = tokens.take(count).any(::questionedLabel)
            // Soru imli kırıntıdan sonra iki harfli "ad" ("R? II:") adın okunuşu değil, işaret kırıntısıdır.
            if (!bullet && (0 until count).any { start ->
                    val name = SpeakerPrefix.nameOnly(tokens.subList(start, count).joinToString(" "))
                    name != null && !(questioned && name.count { it.isLetter() } <= 2)
                }) return 0
            if (label.first() == '(' && label.trimEnd(':', '：').endsWith(")")) return 0
            val core = last.dropLast(1)
            val garbled = bullet || questioned || (count >= 3 && strokeCount >= count - 1) ||
                tokens.take(count).any { !it.first().isLetter() } ||
                (core.firstOrNull()?.isLowerCase() == true && (core.count { it.isLetter() } <= 3 || core.contains('-')) &&
                    core.lowercase(java.util.Locale.ROOT) !in commonWords)
            if (!garbled) return 0
            val first = tokens[count].trimStart('"', '\'', '“', '‘', '¿', '¡')
            // Soru imli etiketten sonra cümle küçük harfle de sürebilir ("R? II: there is literally…"; #1735 g1212).
            val opensSentence = first.firstOrNull()?.isUpperCase() == true ||
                (questioned && first.firstOrNull()?.isLowerCase() == true && count + 1 < tokens.size)
            if (!opensSentence || tokens.drop(count).none { token -> token.any { it.isLowerCase() } }) return 0
            return count
        }
        return 0
    }

    /**
     * İmli ad kırıntısı: bir iki harf ve ardından en az iki farklı im ("Fl.-", "I:-"; "Oh...", "Uh--" değil) ya da harfsiz, iki nokta taşıyan im dizisi
     * ("[:", "(:"). Windows (IsPunctuatedCrumb) ve Mac/iPhone (isPunctuatedCrumb) aynı.
     */
    private fun isPunctuatedCrumb(token: String): Boolean {
        val marks = ".-:;_–—"
        if (token.length !in 2..5) return false
        if (token.none { it.isLetterOrDigit() }) return ':' in token && token.all { it in marks || it in "[]()" }
        val letters = token.takeWhile { it.isLetter() }.length
        val tail = token.drop(letters)
        return letters in 1..2 && tail.length >= 2 && tail.all { it in marks } && tail.toSet().size >= 2
    }

    private fun startsCapital(token: String): Boolean {
        val first = token.trimStart('"', '\'', '“', '‘', '¿', '¡').firstOrNull() ?: return false
        return first.isLetter() && first.isUpperCase()
    }

    /**
     * Satır başındaki yalnız dik çizgiden ("I", "III", "l", "|", "1") oluşan parçaların sayısı; en çok beş. Windows
     * (StrokeRun) ve Mac/iPhone (strokeRun) aynı.
     */
    private fun strokeRun(tokens: List<String>): Int {
        var run = 0
        while (run < 5 && run < tokens.size && tokens[run].length in 1..3 && tokens[run].all { it in STROKES }) run++
        return run
    }

    /**
     * Etiket parçasında soru imi: sözcüğün içinde ("Ra?ul:") ya da en çok iki harfli kırıntının sonunda ("R?"). Adın renkli
     * harfleri "?" okunuyor ("R? II: there is literally something wrong with you."; GitHub #1735 g1212, Windows beta.126 GTA 6).
     * Gerçek soru sözcüğü ("What?", "Why?") etiket kırıntısı sayılmaz. Windows (QuestionedLabel) ve Mac/iPhone aynı.
     */
    private fun questionedLabel(token: String): Boolean {
        val core = token.trimEnd(':', '：')
        val mark = core.indexOf('?')
        if (mark < 0) return false
        return mark < core.length - 1 || core.count { it.isLetter() } <= 2
    }

    /** Konuşan adının iki noktası kapanan parantez ve kesme okunmuş sonu ("Vimta)'", "MI-I)'", "I)’"; #1735 g1219). */
    private fun isParenColon(token: String): Boolean =
        token.length >= 3 && token.last() in "'’" && token[token.length - 2] in ")]"

    /** Addan sonra kalan, iki noktanın kapanan parantezli okunuşu: en çok üç dik çizgi ya da tire ve ")'" ("I)'", "I-I)'"). */
    private fun isParenMark(token: String): Boolean {
        if (!isParenColon(token)) return false
        val core = token.dropLast(2)
        return core.length in 1..3 && core.all { it in STROKES || it in MARK_JUNK } && core.any { it in STROKES }
    }

    /** Bozuk ad etiketinin en çok uzunluğu ([garbledLabel]). */
    internal const val GARBLED_LABEL_CHARS = 16

    /**
     * Ad kırıntısı sayılmayan sık sözcükler: küçük harfli kısa etiket ("how: …", "Y ago: …"; [garbledLabel]) ve iki noktası
     * okunmamış ad (isPrefixedReread) için. Windows ve Mac/iPhone aynı liste.
     */
    internal val commonWords = setOf(
        "ago", "how", "why", "who", "now", "too", "yes", "no", "so", "me", "you", "him", "her", "it", "us", "end", "one",
        "two", "all", "out", "up", "on", "off", "is", "was", "are", "do", "did", "go", "see", "say", "be", "for", "and",
        "but", "or", "the", "a", "an", "to", "of", "in", "at", "by", "as", "if", "its", "not", "yet", "ok", "oh", "hey",
        "man", "day", "way", "yo", "bro", "guy", "boy", "sir", "god", "okay", "yeah", "well", "look", "wait", "come",
        "please", "sorry", "thanks", "hello", "alright", "right", "listen", "just", "also", "still", "maybe", "really",
        "stop", "run", "dude", "buddy", "guys", "damn", "shit", "fuck", "jesus", "christ", "then", "there", "here", "what",
        "this", "that",
    )

    /**
     * Eşya alma bildirimi ("5 Estus Flask", "2 Undead Asylum F2 East Key"): sayı ve büyük harfle başlayan en çok altı
     * sözcüklük ad, hemen ardından üç noktayla başlayan konuşma cümlesi. Bildirim altyazıyla aynı satırda okununca cümlenin
     * başına yapışıyordu. Kullanıcı bildirimi (GitHub #1713, Dark Souls Remastered, mobil): "5 Estus Flask..I would hate to
     * harm you af ter death...So, go now.." diye çevrilip TV'de "5 Estus Şişesi... Ölümden sonra…" görünüyordu. Yalnız
     * ardından üç nokta ve büyük harfle süren, küçük harf taşıyan en az üç sözcüklük cümle varsa bildirim atılır; cümle
     * olduğu gibi kalır. Tek başına okunan bildirim ("5 Estus Flask") dokunulmaz.
     */
    private val pickupNotice =
        Regex("""^\d{1,3}\s+\p{Lu}[\p{L}\p{N}'’\-]*(?:\s+(?:of|the|\p{Lu}[\p{L}\p{N}'’\-]*)){0,5}\s*(?=(?:\.{2,}|…)\s*["'“]?\p{Lu})""")

    /**
     * Satır başındaki eşya alma bildirimi atılmış konuşma ([pickupNotice]); bildirim yoksa null. Mac/iPhone
     * (OcrNoise.withoutPickupNotice) ve Windows (OcrNoise.WithoutPickupNotice) aynı.
     */
    internal fun withoutPickupNotice(line: String): String? {
        if (line.isEmpty() || line[0] !in '0'..'9') return null
        val match = pickupNotice.find(line) ?: return null
        val rest = line.substring(match.range.last + 1)
        if (rest.split(Regex("\\s+")).count { it.isNotEmpty() } < 3 || rest.none { it.isLowerCase() }) return null
        return rest
    }

    /** Parça konuşma işaretinin okunuşu mu: null değil; true ise rakam ya da daire ("0", "O", "1"). */
    private fun leadingMark(token: String): Boolean? {
        if (token.all { it in BULLETS }) return false
        if (token == "0" || token == "O") return true
        if (token.length == 1 && token[0] in GLYPH_LETTERS) return false
        val strokes = token.filter { it !in MARK_PUNCTUATION && it !in BULLETS && it !in MARK_JUNK }
        if (strokes.isEmpty() || strokes.length > 3 || !strokes.all { it in STROKES }) return null
        // Tek başına "I" zamirdir; önünde noktalama varsa (";I..") işarettir. Tırnakla başlayan "I" (alıntı) ve tireyle
        // kekeleyen "I-I" zamirdir.
        if (strokes == "I" && (token[0] == 'I' || token[0] == '"' || token[0] == '“')) return null
        if (isStutter(token)) return null
        // Tire, alt çizgi, tırnak ya da madde imi yapışmış "1" sayı değil işarettir (".1-", "1_•"): cümle sonu aranmaz.
        val junk = token.any { it in BULLETS || it in MARK_JUNK }
        return !junk && strokes.all { it == '1' }
    }

    /** Tireyle kekeleyen zamir ("I-I", "I-I-I,"); "II-I" kekeleme değil işarettir (#1576). */
    private fun isStutter(token: String): Boolean {
        val core = token.trimEnd('.', ',', ';', ':', '!', '?')
        if (core.length < 3 || core.length % 2 == 0) return false
        return core.withIndex().all { (i, c) -> if (i % 2 == 0) c == 'I' else c == '-' || c == '–' || c == '—' }
    }

    /**
     * Satır başında kendi başına işaret olan kırıntı: tek açılan parantez ("( Niggas..."), noktalamalı simge harfi ("h:",
     * "f.", "h'", "N'"), tek kapanan parantez ya da kesme (") What the hell", "' Eat my…"), açılan parantezli çizgi
     * ("(III"), renkli adın "Y" okunuşu ("Y", "(Y.", "yr", [isNameRemnant]) ya da başka bir işaretten sonra gelen tire
     * ("I - We can..."). En çok dört parça atılır ("k' ) N' v You a bitch…", #1576 beta.121).
     */
    private fun isLooseMark(token: String, afterMark: Boolean): Boolean {
        if (token in listOf("(", "[", ")", "]", "'", "’")) return true
        if (afterMark && token.isNotEmpty() && token.all { it == '-' || it == '–' || it == '—' }) return true
        if (isNameRemnant(token, afterMark)) return true
        // Açılan parantezli çizgi ("(III There's…", "[i Little digging…"; #1735 beta.124; tek çizgide zamir "(I" değil) ve kesmeli büyük simge harfi ("N'"; #1576 beta.121).
        if (token.length in 2..4 && (token[0] == '(' || token[0] == '[') && token.drop(1).all { it in STROKES } &&
            token != "(I" && token != "[I") return true
        if (token.length == 2 && token[0].lowercaseChar() in GLYPH_LETTERS && (token[1] == '\'' || token[1] == '’')) return true
        if (token.length < 2 || token[0] !in GLYPH_LETTERS) return false
        return token.drop(1).all { it in ".,;:'’" }
    }

    /** Büyük harfle başlayıp iki noktayla biten tek sözcüklü ad ("Lucia:", "Bae-Luxe:"). */
    private fun isBareLabel(token: String): Boolean {
        if (token.length < 3 || token.last() != ':' || !token[0].isUpperCase()) return false
        val body = token.substring(1, token.length - 1)
        return body.all { it.isLetter() || it in "'’.-" } && body.any { it.isLowerCase() }
    }

    /** Açılan parantez yapışmış konuşan adı ("[Billy:", "(Lucia:"); kapanan parantez yok. */
    private fun isBracketedLabel(token: String): Boolean =
        token.length >= 4 && (token[0] == '[' || token[0] == '(') && isBareLabel(token.drop(1))

    /**
     * Renkli konuşan adının (Roxy, Bae-Luxe…) "Y", "Y.", "(Y.", "yr", "Yr." okunuşu (#1576 beta.121, GTA 6: "Y Stupid-ass
     * nigga.", "yr Stupid-ass nigga.", "(Y. He gonna have to…", "h' y Ay, real-ass…"). Küçük "y" yalnız başka bir işaretten
     * sonra kırıntıdır ("y" İspanyolcada sözcüktür). Ardından küçük harfle süren okuma ("Y o, I got…", "Y up.", "Y ago:")
     * adın ya da sözcüğün bölünmüş halidir; withoutLeadingMark onu büyük harf koşuluyla korur. Mac/iPhone
     * (OcrNoise.isNameRemnant) ve Windows (OcrNoise.IsNameRemnant) aynı kuralı uygular.
     */
    private fun isNameRemnant(token: String, afterMark: Boolean): Boolean {
        val core = token.trimStart('(').trimEnd('.', ',', ';', ':', '\'', '’')
        return core == "Y" || core == "Yr" || core == "yr" || (afterMark && token == "y")
    }

    /**
     * Renkli konuşan adının "I", "I.", "I:", "I.-", "I," okunuşu (#1576 beta.120, GTA 6: "I. How you know...", "I: Yeah,
     * all the way...", "I - They gotta be tracking it!", "I Them sneakers sold out..."). Ardından (başka işaretler atlanarak)
     * büyük harfle başlayan ve zamir "I" olmayan sözcük gelirse işarettir; "I," ancak hemen ardından işaret gelirse ("I,
     * Ili. You see..."; "I, for one" ve "I, Jason" kalır). Kekeleyen "I-I" ve "I - I don't know." dokunulmaz.
     * Mac/iPhone (OcrNoise.nameMark) ve Windows (OcrNoise.NameMark) aynı kuralı uygular.
     */
    private fun nameMark(tokens: List<String>, index: Int): Boolean? {
        var token = tokens[index]
        if (isLooseMark(token, index > 0)) return false
        // Noktalamalı tek harf ("I.", "I:", "L]") ardından küçük harfle süren sözcük: adın okunuşu, cümle öncekinden sürüyor.
        if (index == 0 && isContinuationMark(token) && index + 1 < tokens.size && tokens[index + 1][0].isLowerCase()) return false
        // Küçük "i" kırıntısından sonraki en çok iki harfli küçük parça ("i if Maybe... I kill you!"; #1735 g1029, renkli
        // "Mattia:" adının okunuşu): ardından büyük harfle cümle başlatan sık sözcük gelirse o da kırıntıdır.
        if (index == 1 && tokens[0] == "i" && token.length in 1..2 && token.all { it.isLetter() && it.isLowerCase() } &&
            index + 1 < tokens.size && startsSentence(tokens[index + 1]) && !isPronounI(tokens[index + 1])) return false
        // Konuşan adının önündeki tek büyük simge harfi ("J Lucia: All that,"; #1576 beta.121).
        if (token.length == 1 && token[0].isUpperCase() && token[0].lowercaseChar() in GLYPH_LETTERS &&
            index + 1 < tokens.size && isBareLabel(tokens[index + 1])) return false
        // Renkli adın "It:" okunuşu ("It: Oh, fuck."; #1677 beta.122, GTA 6): ardından büyük harfle başlayan sözcük
        // gelirse işarettir. Ad sanılınca TV'de cümlenin başında "It:" görünüyordu.
        if (token == "It:" || token == "lt:") {
            val first = tokens.getOrNull(index + 1)?.trimStart('"', '\'', '“', '‘')?.firstOrNull() ?: return null
            return if (first.isLetter() && first.isUpperCase()) false else null
        }
        // Renkli adın tek büyük harf okunuşu ("G Yeah, good idea.", "L. I mean, we've been…", "F - Yeah, I know.",
        // "D, I got Maleek settled."; #1735 beta.127, GTA 6): ardından (tire atlanarak) büyük harfle başlayan sık sözcük ya da
        // zamir gelirse işarettir. Ad ("J Lucia was here.", "J. Edgar") ve başlık kalır (Windows: OcrNoise.NameMark).
        if (isLetterMark(token)) {
            var after = index + 1
            while (after < tokens.size && isLooseMark(tokens[after], true)) after++
            return if (after < tokens.size && startsSentence(tokens[after])) false else null
        }
        // Açılan parantezli "I" ("[I Whole world is just full…"; #1735 beta.125, GTA 6): satırda kapanışı yoksa renkli adın
        // okunuşudur, ardından gelen sözcük aynı koşulla (büyük harf, zamir değil) bakılır. "(I mean)", "(I Want You) is…"
        // gibi kapanan parantez korunur.
        if (token.length >= 2 && (token[0] == '[' || token[0] == '(')) {
            val close = if (token[0] == '[') ']' else ')'
            if (tokens.any { close in it }) return null
            token = token.substring(1)
        }
        if (token[0] != 'I' || !token.drop(1).all { it in ".,;:-–—" }) return null
        var next = index + 1
        while (next < tokens.size && (leadingMark(tokens[next]) != null || isLooseMark(tokens[next], true))) next++
        if (next >= tokens.size) return null
        if (token == "I," && next == index + 1) return null
        val word = tokens[next]
        // "I: I'm just doing me", "I. I'm gonna try Abe" (#1735 beta.127): tek iki nokta ya da tek noktadan sonra gelen zamir
        // kekeleme değil, adın okunuşunun ardından başlayan cümledir. "I... I'm", "I - I don't know" kalır.
        val named = (token == "I:" || token == "I.") && next == index + 1 &&
            (word == "I" || word.startsWith("I'") || word.startsWith("I’"))
        if (!named && (word == "I" || listOf("I'", "I’", "I-", "I–", "I—").any { word.startsWith(it) })) return null
        val letter = word.trimStart('"', '\'', '“', '‘').firstOrNull() ?: return null
        return if (letter.isLetter() && letter.isUpperCase()) false else null
    }

    /**
     * Renkli adın noktalamalı tek harf okunuşu ("I.", "I:", "i;", "L]"): İngilizcede ardından küçük harfle süren sözcük
     * gelemez. Virgül yok ("I, for one"). Mac/iPhone (isContinuationMark) ve Windows (IsContinuationMark) aynı.
     */
    internal fun isContinuationMark(token: String): Boolean = token.length == 2 && token[0] in "IilL" && token[1] in ".:;]"

    /** Zamir "I" ve kısaltmaları ("I", "I'm", "I'll"). */
    private fun isPronounI(word: String): Boolean = word == "I" || word.startsWith("I'") || word.startsWith("I’")

    /** Renkli adın tek büyük harf okunuşu: "G", "L.", "D,", "W:" (A, I, O, U, Y sözcük ya da başka kuralla ayrı). */
    private fun isLetterMark(token: String): Boolean =
        (token.length == 1 || token.length == 2) && token[0] in "BCDEFGHJKLMNPQRSTVWXZ" &&
            (token.length == 1 || token[1] in ".,:;")

    /** Tek harf işaretinden sonra cümle başlatan sözcük: büyük harfli sık sözcük ya da zamir ("Yeah", "I", "He's", "In"). */
    private fun startsSentence(word: String): Boolean {
        val core = word.trimStart('"', '\'', '“', '‘')
        if (core.isEmpty() || !core[0].isUpperCase()) return false
        val stem = core.takeWhile { it.isLetter() }.lowercase()
        return stem in commonWords || stem in SENTENCE_PRONOUNS
    }

    private val SENTENCE_PRONOUNS = setOf("i", "he", "she", "we", "they", "let", "nah", "uh")

    /** Bir okumanın ne kadar sözcük gibi göründüğü; aynı karenin iki okumasından iyisini seçmek için. */
    fun score(text: String): Int {
        var score = 0
        for (token in text.split(Regex("\\s+")).filter { it.isNotEmpty() }) {
            val core = split(token).second
            val letters = core.filter { it.isLetter() }
            if (letters.isEmpty()) continue
            val clean = cleanCore(core) == core && normalCase(core) && core.none { it in "[]()" } && !vowelless(letters)
            score += if (clean) letters.length else -2 * letters.length
        }
        return score
    }

    /**
     * Okuma çöp gibi mi: harflerinin altıda birinden çoğu bozuk sözcüklerde (karışık büyük-küçük harf, simge, ünlüsüz
     * "Gtt"). Altyazılar geçişte birbirinin üstüne solarken yazı tanıma iki satırı karıştırıp noktayla biten bir çöp
     * okuyabiliyor ("Gtt solkolfege."); nokta yüzünden ilk karede çevrilmesin (Mac: OcrNoise.looksGarbled).
     */
    fun looksGarbled(text: String): Boolean {
        var good = 0
        var bad = 0
        for (token in text.split(Regex("\\s+")).filter { it.isNotEmpty() }) {
            val core = split(token).second
            val letters = core.filter { it.isLetter() }
            if (letters.isEmpty()) continue
            val clean = cleanCore(core) == core && normalCase(core) && core.none { it in "[]()" } && !vowelless(letters)
            if (clean) good += letters.length else bad += letters.length
        }
        return bad * 6 > good + bad
    }

    /**
     * Kapanmayan köşeli ya da normal parantezle bölünmüş okuma ("One [Ikan Ipufl", "ne [Ikan Ipufla"): yazı tanıma Türkçe
     * "Ç"yi "[" ya da "(" okuyor (PS5'in Türkçe menüsü "Öne Çıkan İpuçları"). Satırda karşılığı olmayan, büyük harfle
     * başlayan sözcüğe yapışık açılış parantezi taşıyan sözcük bozuk sayılır; eşik [looksGarbled] ile aynıdır (harflerin
     * altıda birinden çoğu bozuk sözcüklerde). Kapanan parantez ("[Laughs] Come here.") etkilenmez. Yalnız çevirmene
     * gidecek kararlı satırda kullanılır (Mac: OcrNoise.looksBracketGarbled, Windows: LooksBracketGarbled).
     */
    fun looksBracketGarbled(text: String): Boolean {
        val trimmed = text.trim()
        var good = 0
        var bad = 0
        var bracketed = false
        for (token in trimmed.split(Regex("\\s+")).filter { it.isNotEmpty() }) {
            val core = split(token).second
            val letters = core.filter { it.isLetter() }
            if (letters.isEmpty()) continue
            val open = token.length > 1 && (token[0] == '[' || token[0] == '(') && token[1].isLetter() && token[1].isUpperCase() &&
                !trimmed.contains(if (token[0] == '[') ']' else ')')
            if (open) bracketed = true
            val clean = !open && cleanCore(core) == core && normalCase(core) && core.none { it in "[]()" } && !vowelless(letters)
            if (clean) good += letters.length else bad += letters.length
        }
        return bracketed && bad * 6 > good + bad
    }

    /** Parça yalnız simgelerden mi oluşuyor (harf ve rakam yok, en az bir [SYMBOLS] imi). */
    private fun isSymbolOnly(core: String) =
        core.isNotEmpty() && core.none { it.isLetter() || TextMatch.isNumber(it) } && core.any { it in SYMBOLS }

    /**
     * Satır bir okuma kırıntısı mı: altyazı ya da görev değil, ekrandaki küçük bir göstergenin ya da solan satırın yazı
     * tanımadan kalan parçası ("one ready.", "ar.", "kulak"). En çok üç sözcüklü ve küçük harfle (ya da harf dışı bir
     * imle) başlayan, ya da hiç gerçek sözcük (en az iki harfli, ünlü taşıyan) taşımayan, ya da çöp gibi okunan satır.
     * Büyük harfle başlayan kısa konuşma ("Go!", "Okay.") kırıntı değildir. Kırıntı yanındaki uzun konuşmayı "eski"
     * gösterip altyazıdan attırmaz, görev satırı da sayılmaz ([StickyRows], [MissionLine]; GitHub #854, #882).
     * Mac/iPhone (OcrNoise.isCrumb) ve Windows (OcrNoise.IsCrumb) aynı kuralı uygular.
     */
    fun isCrumb(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return true
        if (looksGarbled(trimmed)) return true
        val words = trimmed.split(Regex("\\s+")).filter { word -> word.any { it.isLetter() } }
        if (words.size > 3) return false
        val first = trimmed.firstOrNull { it.isLetter() || TextMatch.isNumber(it) }
        if (first != null && !(first.isLetter() && first.isUpperCase())) return true
        return words.none { word ->
            val letters = word.filter { it.isLetter() }.lowercase()
            letters.length >= 2 && letters.any { it in "aeiouyäöüıàáâèéêìíîòóôùúû" }
        }
    }

    /**
     * Sözcük (harfleri) İngilizcede bir sözcük olamaz: ünlüsüz ([vowelless]), İngilizcede hiç yan yana gelmeyen iki harf
     * taşıyor ("ijz": "jz") ya da harf-rakam/simge karışık. Yalnız aynı satırın iki okumasından hangisinin bozuk olduğuna
     * karar verirken kullanılır ([SubtitleStabilizer]); tek başına satır atmaz.
     */
    fun isNonWord(word: String): Boolean {
        val core = split(word).second
        val letters = core.filter { it.isLetter() }
        if (letters.length < 2) return false
        if (cleanCore(core) != core || vowelless(letters)) return true
        return letters.lowercase().zipWithNext { a, b -> "$a$b" }.any { it in impossiblePairs }
    }

    /** İngilizce sözcüklerde yan yana gelmeyen harf çiftleri (yazı tanımanın "lives" → "Ijz" gibi uydurmalarında çıkar). */
    private val impossiblePairs = setOf(
        "bx", "cj", "cv", "cx", "dx", "fq", "fx", "gq", "gx", "hx", "jc", "jf", "jg", "jq", "js", "jv", "jw", "jx", "jz",
        "kq", "kx", "mx", "px", "pz", "qb", "qc", "qd", "qf", "qg", "qh", "qj", "qk", "ql", "qm", "qn", "qp", "qr", "qs",
        "qt", "qv", "qw", "qx", "qy", "qz", "sx", "vb", "vf", "vh", "vj", "vm", "vp", "vq", "vw", "vx", "wx", "xj", "xx",
        "zj", "zq", "zx",
    )

    /** Üç ve daha çok harfli, ünlüsüz ve kısaltma olmayan (tümü büyük harf değil) sözcük: İngilizcede olmaz ("Gtt", "rnnk"). */
    private fun vowelless(letters: String): Boolean =
        letters.length >= 3 && !letters.all { it.isUpperCase() } && letters.lowercase().none { it in "aeiouyäöüıàáâèéêìíîòóôùúû" } &&
            collapsed(letters.lowercase()) !in interjections

    /** Ünlüsüz ama gerçek ünlemler ("Hmm", "Shh", "Brr", "Grr", "Psst", "Pfft", "Mmm", "Zzz", "Tsk"); art arda tekrarlar tek harf sayılır. */
    private val interjections = setOf("hm", "m", "sh", "br", "gr", "pst", "pft", "tsk", "hrm", "z", "pht")

    private fun collapsed(text: String): String {
        val result = StringBuilder()
        for (character in text) if (result.isEmpty() || result.last() != character) result.append(character)
        return result.toString()
    }

    private fun normalCase(core: String): Boolean {
        val letters = core.filter { it.isLetter() }
        if (letters.all { it.isUpperCase() } || letters.drop(1).all { it.isLowerCase() }) return true
        return letters.drop(1).count { it.isUpperCase() } == 1 && letters.count { it.isLowerCase() } >= 2
    }

    /**
     * Kesmeyle başlayan iki ya da üç dik çizgi ("'II", "'ll", "'Il", "’lI", "'III"; #1576 beta.121):
     * yazı tanıma "I'll"ın baştaki "I"sını kaçırıp kesmeden
     * sonraki "ll"yi "II" okuyor ("Stranger: 'II bet you did.", GitHub #1443, beta.113 Windows günlüğü). Yalnız konuşmanın
     * başında (satır başı, konuşan adından ya da cümle sonundan sonra), ardında küçük harfle başlayan sözcük varsa "I'll"
     * yazılır; kesmesiz "II"/"Il" ("Il est", "Mafia II") ve büyük harfle süren satır (konuşma işareti,
     * [withoutLeadingMark]) dokunulmaz. Mac/iPhone (OcrNoise.isMisreadIll) ve Windows (OcrNoise.IsMisreadIll) aynı.
     */
    private fun isMisreadIll(lead: String, core: String): Boolean =
        lead.isNotEmpty() && (lead.last() == '\'' || lead.last() == '’') && core.length in 2..3 &&
            core.all { it == 'I' || it == 'l' || it == '|' }

    /** "l", "|", "l'm", "|'ll" → "I", "I'm", "I'll" (null: böyle bir okuma değil). */
    private fun misreadI(core: String): String? {
        if (core.isEmpty() || (core[0] != 'l' && core[0] != '|')) return null
        if (core.length == 1) return "I"
        if ((core[1] != '\'' && core[1] != '’') || core.substring(2) !in setOf("m", "ll", "ve", "d")) return null
        return "I" + core.substring(1)
    }

    /** Yalnız ? ! . , ; : işaretlerinden oluşan parça; üç nokta ("...") gerçek noktalamadır. */
    private fun isStrayPunctuation(token: String) =
        token.isNotEmpty() && token.all { it in "?!.,;:" } && !(token.length >= 2 && token.all { it == '.' })

    /** Sözcüğün kendisi; null ise tamamen çöptür. */
    private fun cleanCore(core: String): String? {
        val letters = core.count { it.isLetter() }
        val digits = core.count(TextMatch::isNumber)
        val hasSymbol = core.any { it in SYMBOLS }
        if (letters == 0) return core
        if (!hasSymbol && digits == 0) return core
        if (!hasSymbol && isUsualMix(core)) return core
        // Gerçek sözcüğe yapışmış çöp: baştaki en az 3 harf korunur ("waters2aljd" → "waters").
        val prefix = core.takeWhile { it.isLetter() || it == '\'' || it == '’' || it == '-' }
        return if (prefix.count { it.isLetter() } >= 3) prefix else null
    }

    private fun isUsualMix(core: String) = core.split('-').all { part -> part.none(TextMatch::isNumber) || usual.matches(part) }

    /** .NET'teki char.IsPunctuation / char.IsSymbol. */
    private fun isEdge(c: Char): Boolean {
        if (c in SYMBOLS) return false
        val type = Character.getType(c).toByte()
        val punctuation = type == Character.CONNECTOR_PUNCTUATION || type == Character.DASH_PUNCTUATION ||
            type == Character.START_PUNCTUATION || type == Character.END_PUNCTUATION ||
            type == Character.INITIAL_QUOTE_PUNCTUATION || type == Character.FINAL_QUOTE_PUNCTUATION ||
            type == Character.OTHER_PUNCTUATION
        val symbol = type == Character.MATH_SYMBOL || type == Character.CURRENCY_SYMBOL ||
            type == Character.MODIFIER_SYMBOL || type == Character.OTHER_SYMBOL
        return punctuation || symbol || c in "\"'“”‘’«»()[]"
    }

    private fun split(token: String): Triple<String, String, String> {
        var start = 0
        var end = token.length
        while (start < end && isEdge(token[start])) start++
        while (end > start && isEdge(token[end - 1])) end--
        return Triple(token.substring(0, start), token.substring(start, end), token.substring(end))
    }
}
