// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import java.util.Locale
import kotlin.math.abs
import kotlin.math.max

/**
 * Oturumda bilinen konuşan adlarıyla bozuk okunan konuşan etiketinin onarımı. GTA 6'da renkli ad her karede başka
 * okunuyor, [OcrNoise] kısa kırıntıları atıyordu ama uzun bozuk okunuşlar ("ancic;co:" = Francisco, "Cecal:" = Local,
 * "acai:"; g1257: "Dre Quan:", "IDI VQ)uan:" = Dre'Quan) cümleyle birlikte DeepL'e ve TV'ye yanlış ad olarak gidiyordu
 * (GitHub #1735, Windows beta.125). Etiket en çok üç parçadır; harfleri bilinen adla aynıysa o ada düzeltilir.
 * Altyazı hattı çeviriye giden satırların temiz konuşan adlarını öğrenir ([learn]). Okunan etiket ([repair]): bilinen
 * adsa dokunulmaz; temiz büyük harfli adsa (en az 4 harf) ve en az iki satırda geçmiş bir bilinen ada benzerliği en az %60
 * ise o ada düzeltilir (aynı etiket iki ayrı cümlede okunduysa gerçek addır); harf dışı im taşıyan ya da küçük harfle
 * başlayan etiket bilinen bir ada ya da kenardan kesik parçasına %60 benziyorsa o ada düzeltilir, benzemiyorsa (yalnız tek
 * parçalı etiket) atılır (cümle kalır). Kısa gerçek adlar ("Cal", "Iao") dokunulmaz. Mac/iPhone (SpeakerLabels.swift) ve Windows
 * (SpeakerLabels.cs) aynı; ortak deneme dosyası fixtures/speaker-labels.json.
 *
 * İki noktasız konuşan adı ([bareLabel]): RDR2 renkli adı iki nokta koymadan yazıyor ("Arthur We have to."); etiket
 * tanınmadığı için ad renklenmiyor, ad cümleyle birlikte çeviriye gidiyor, paket tutmuyordu (GitHub #1835, iPhone 1.0.24).
 * Satır başındaki en çok üç büyük harfli ad sözcüğü, ardından noktalama taşıyan, büyük harfle başlayan cümle en az iki ayrı
 * ilk sözcükle okunduysa ya da iki noktayla en az iki satırda öğrenilmiş adsa "Ad: cümle" olur. Hitap ("Arthur, that…"),
 * sık sözcük, kısaltma ("It's"), tümü büyük harfli yazı, görev fiili ("Meet Dutch in the saloon") ve aynı sözcükle süren
 * ad ("Lucia Caminos was…") etiket değildir. İki noktasız öğrenilmiş adın küçük harfli devamı da etikettir ("Dutch where we
 * don't have to hide."); iki noktayla okunmuş adda değil. Ardından iki büyük harfli ad sözcüğü gelirse ("Sheriff Gray
 * How…") uzun ad öğrenilene dek dokunulmaz.
 *
 * Gerçek günlüklerin benzetiminde #1837 sık sözcükleri ve OCR kırıntılarını da ad öğreniyordu ("They push in here…",
 * "Ohr fuck!", "Yeahr well…", "Nah Get out!" GTA 6; "Parade Master"/"Parade Mastek!" ve iki noktalı reklam satırı
 * "Experience: Toyota in Japan!" Lies of P): TV'de satır başında "They:" çıkıyordu. Artık zamir/ünlem/sık sözcük
 * ([plainWords], SpeakerNameGuard.NOT_NAMES ile ortak), sonuna harf yapışmış sık sözcük ("Ohr", "Yeahr") ve tireyle biten
 * okunuş ad değildir; aynı sözcüğün OCR varyantları ("Master", "Mast", "Mastek"; "Beach", "Leacher") ayrı ilk sözcük
 * sayılmaz; iki noktayla öğrenilen ad en az iki ayrı cümlede okunmuş olmalı.
 */
class SpeakerLabels {
    data class Fix(val label: String, val name: String?)
    data class Result(val text: String, val fix: Fix?)

    private val known = HashMap<String, Int>()
    /** Ad → ardından okunan ayrı cümlelerin anahtarları (en çok iki; iki noktasız okunuşu etiket saymak için). */
    private val knownSentences = HashMap<String, MutableSet<String>>()
    private val order = ArrayList<String>()
    private val raw = HashMap<String, Pair<String, Int>>()
    /** İki noktasız etiket adayı → ardından okunan cümlelerin ayrı ilk sözcükleri ([bareLabel]). */
    private val bare = HashMap<String, MutableSet<String>>()
    /** İki noktayla okunmuş temiz etiketler: bu adların küçük harfli devamı etiket sayılmaz ("Lucia and Jason…"). */
    private val colonNames = HashSet<String>()

    /** Çeviriye giden satırın temiz konuşan adı öğrenilir. */
    @Synchronized
    fun learn(source: String) {
        val split = SpeakerPrefix.split(source) ?: return
        val name = split.name
        if (!isClean(name) || name.count { it.isLetter() } < 3 || name.lowercase(Locale.ROOT) in OcrNoise.commonWords) return
        if (name !in known) {
            order.add(name)
            if (order.size > CAPACITY) {
                val dropped = order.removeAt(0)
                known.remove(dropped)
                knownSentences.remove(dropped)
            }
        }
        known[name] = (known[name] ?: 0) + 1
        val sentences = knownSentences.getOrPut(name) { HashSet() }
        if (sentences.size < 2) sentences.add(sentenceKey(split.body))
    }

    /** Etiketi onarılmış satır ve yapılan iş (atıldıysa ad null); değişmediyse fix null. */
    @Synchronized
    fun repair(line: String): Result {
        val unchanged = Result(line, null)
        val tokens = line.split(Regex("\\s+")).filter { it.isNotEmpty() }
        semicolonLabel(tokens)?.let { return it }
        // Etiket en çok üç parça ("Dre Quan:", "IDI VQ)uan:"); ilk iki noktayla biten parçada biter.
        val end = tokens.take(3).indexOfFirst { it.endsWith(':') || it.endsWith('：') }
        if (end < 0) return bareLabel(tokens)?.let { Result(it, Fix(it.substringBefore(':'), it.substringBefore(':'))) } ?: unchanged
        if (end + 1 >= tokens.size) return unchanged
        val label = tokens.take(end + 1).joinToString(" ").dropLast(1)
        if (isClean(label) && label.length <= SpeakerPrefix.MAX_NAME_LENGTH) {
            if (colonNames.size >= CAPACITY) colonNames.clear()
            colonNames.add(label)
        }
        if (label.isEmpty() || label.length > OcrNoise.GARBLED_LABEL_CHARS || label.none { it.isLetter() } || label in known) return unchanged
        val body = tokens.drop(end + 1).joinToString(" ")
        if (!startsSentence(body)) return unchanged
        val letters = letters(label)
        // Harfleri bilinen bir adla birebir aynı ("Dre Quan" = "Dre'Quan"): yalnız boşluk/im farkı.
        if (letters.length >= 3) known.keys.firstOrNull { letters(it) == letters }?.let { return Result("$it: $body", Fix(label, it)) }
        if (isClean(label)) {
            val lower = label.lowercase(Locale.ROOT)
            if (letters.length < 4 || lower in OcrNoise.commonWords || lower in SubtitleSegmenter.notNames) return unchanged
            // Bilinen adın yazı tanıma karışmalı okunuşu ("Viruny", "Villiny" = "Vinny"; #1735 g1110): aynı okunuş iki ayrı
            // cümlede gelse de gerçek ad sayılmaz, bilinen ada düzeltilir.
            ocrTwin(label)?.let { return Result("$it: $body", Fix(label, it)) }
            if (sentences(label, body) >= 2) return unchanged
            val name = nearest(label, cut = false, minCount = 2) ?: return unchanged
            return Result("$name: $body", Fix(label, name))
        }
        if (letters.length < 3) return unchanged
        nearest(label, cut = true, minCount = 1)?.let { return Result("$it: $body", Fix(label, it)) }
        val marked = label.any { !it.isLetter() && it !in "'’- " }
        val lowerStart = label[0].isLowerCase() && label.lowercase(Locale.ROOT) !in OcrNoise.commonWords
        // Atma yalnız tek parçalı etikette: çok parçalı olan ("you know what:", "Wait, listen:") cümlenin kendisi olabilir.
        if (end != 0 || (!marked && !lowerStart)) return unchanged
        return Result(body, Fix(label, null))
    }

    /** Temiz etiketin yazı tanıma karışmasıyla okunduğu, en az iki satırda geçmiş tek bilinen ad (yoksa null). */
    private fun ocrTwin(label: String): String? {
        val form = ocrForm(label)
        if (form.length < 4) return null
        val twins = known.filter { (name, count) -> count >= 2 && name != label && letters(name) != letters(label) && ocrForm(name) == form }.keys
        return twins.singleOrNull()
    }

    /**
     * Konuşan adının iki noktası noktalı virgül okunmuş ("'Vinny; This is us."; #1735 g1110): baştaki tırnak atılmış ad en
     * az iki satırda geçmiş bilinen adsa ve ardından cümle başlıyorsa etiket "Vinny:" olur.
     */
    private fun semicolonLabel(tokens: List<String>): Result? {
        if (tokens.size < 2 || !tokens[0].endsWith(';')) return null
        val name = tokens[0].trimStart('"', '\'', '“', '‘').dropLast(1)
        if ((known[name] ?: 0) < 2) return null
        val body = tokens.drop(1).joinToString(" ")
        if (!startsSentence(body)) return null
        return Result("$name: $body", Fix(tokens[0], name))
    }

    /** İki noktasız konuşan etiketli satır ("Arthur We have to." → "Arthur: We have to."); etiket değilse null. */
    private fun bareLabel(tokens: List<String>): String? {
        if (tokens.size < 2) return null
        val lengths = ArrayList<Int>()
        for (length in 1..minOf(3, tokens.size - 1)) {
            if (!isBareWord(tokens[length - 1])) break
            lengths.add(length)
            val body = tokens.drop(length).joinToString(" ")
            if (!startsSentence(body) || body.none { it in ".!?…," }) continue
            val first = tokens[length].filter { it.isLetter() }.lowercase(Locale.ROOT)
            val name = tokens.take(length).joinToString(" ")
            if (first.isEmpty() || name.count { it.isLetter() } < 3 || name.length > SpeakerPrefix.MAX_NAME_LENGTH) continue
            if (name !in bare && bare.size >= CAPACITY) bare.clear()
            val seen = bare.getOrPut(name) { HashSet() }
            if (seen.size < 3 && isNewFirstWord(first, seen)) seen.add(first)
        }
        for (length in lengths.reversed()) {
            val name = tokens.take(length).joinToString(" ")
            val learnedBare = (bare[name]?.size ?: 0) >= 2
            if ((knownSentences[name]?.size ?: 0) < 2 && !learnedBare) continue
            val body = tokens.drop(length).joinToString(" ")
            if (!startsSentence(body)) {
                // RDR2 adı cümlenin bölünen devamında da yazıyor ("Dutch where we don't have to hide."): yalnız iki noktasız
                // öğrenilmiş ad (iki noktalı oyunda "Jason and Lucia…" cümledir).
                if (!learnedBare || name in colonNames || !body[0].isLowerCase()) return null
                return "$name: $body"
            }
            // Ardından iki büyük harfli ad sözcüğü ("Sheriff Gray How…"): adın devamı olabilir, uzun ad öğrenilene dek
            // dokunulmaz. İki noktalı oyunda ardındaki ad sözcüğünün noktası iki noktanın yanlış okunuşu olabilir ("Papa
            // Audacity. I'll…"); iki noktasız oyunda nokta cümleyi bitirir ("Archibald Idiot. Now get after…").
            val next = if (colonNames.isEmpty()) tokens[length] else tokens[length].trim('.', ';')
            if (length + 1 < tokens.size && isBareWord(next) && tokens[length + 1][0].isUpperCase() && tokens[length + 1] != "I") {
                return null
            }
            return "$name: $body"
        }
        return null
    }

    /** Temiz bilinmeyen etiketin okunduğu ayrı cümle sayısı (bu okuma dahil). */
    private fun sentences(label: String, body: String): Int {
        val key = sentenceKey(body)
        if (raw.size > CAPACITY) raw.clear()
        val entry = raw[label] ?: return 1.also { raw[label] = key to 1 }
        if (entry.first == key) return entry.second
        val next = key to entry.second + 1
        raw[label] = next
        return next.second
    }

    /**
     * Etikete en çok benzeyen bilinen ad (benzerlik ≥ [MIN_SIMILARITY]); iki ayrı ad aynı benzerlikteyse null. [cut]: adın
     * kenardan kesik parçası da (en az 3 harf) karşılaştırılır.
     */
    private fun nearest(label: String, cut: Boolean, minCount: Int): String? {
        val core = label.filter { it.isLetter() }.lowercase(Locale.ROOT)
        var best: String? = null
        var bestScore = 0.0
        var tie = false
        for ((name, count) in known) {
            if (count < minCount) continue
            val full = name.filter { it.isLetter() }.lowercase(Locale.ROOT)
            var score = similarity(core, full)
            if (cut) {
                for (length in max(3, core.length - 1) until full.length) {
                    score = max(score, similarity(core, full.take(length)))
                    score = max(score, similarity(core, full.takeLast(length)))
                }
            }
            if (score < MIN_SIMILARITY - 1e-9) continue
            if (best == null || score > bestScore + 1e-9) {
                best = name
                bestScore = score
                tie = false
            } else if (abs(score - bestScore) <= 1e-9) {
                tie = true
            }
        }
        return if (tie) null else best
    }

    companion object {
        const val MIN_SIMILARITY = 0.6
        internal const val CAPACITY = 64

        /** En çok üç sözcük, her sözcük büyük harfle başlıyor, harf ve kesme/tireden başka im yok. */
        internal fun isClean(label: String): Boolean {
            val words = label.split(' ').filter { it.isNotEmpty() }
            return words.isNotEmpty() && words.all { word -> word[0].isUpperCase() && word.all { it.isLetter() || it in "'’-" } }
        }

        private fun letters(text: String) = text.filter { it.isLetter() }.lowercase(Locale.ROOT)

        /**
         * Yazı tanımanın birbirine karıştırdığı harf öbekleri ("Vinny" → "Viruny", "Villiny"; "Karim" → "Karirn"). Etiket ve
         * bilinen ad aynı biçime indirilir ([ocrForm]); eşitse etiket o adın okunuşudur. Mac/iPhone ve Windows aynı liste.
         */
        internal val OCR_SWAPS = listOf("rri" to "m", "lli" to "n", "rn" to "m", "ri" to "n", "ru" to "n", "vv" to "w", "cl" to "d")

        /** Harflerin karışma öbekleri tek harfe indirilmiş küçük harfli biçimi. */
        internal fun ocrForm(text: String): String {
            val letters = letters(text)
            val out = StringBuilder()
            var index = 0
            while (index < letters.length) {
                val swap = OCR_SWAPS.firstOrNull { letters.startsWith(it.first, index) }
                if (swap != null) {
                    out.append(swap.second)
                    index += swap.first.length
                } else {
                    out.append(letters[index++])
                }
            }
            return out.toString()
        }

        /**
         * İki noktasız etiket sayılmayan sözcükler (sık sözcük ve görev adlarının dışında): ünlem, selam, görev/tuş fiili,
         * sıfat/unvan ("Old Archibald didn't…") ve yer adı başı.
         */
        internal val bareNotNames = setOf(
            "thank", "good", "dear", "great", "fine", "sure", "hi", "ah", "uh", "um", "hmm", "huh", "whoa", "wow", "aye",
            "yep", "nope", "mister", "miss", "lord", "hell", "excuse", "welcome", "morning", "evening", "goodbye", "bye",
            "never", "always", "every", "some", "any", "into", "after", "before", "when", "where", "while", "because", "like",
            "meet", "follow", "return", "find", "get", "ride", "kill", "take", "bring", "collect", "deliver", "escape",
            "lose", "hunt", "help", "talk", "speak", "search", "chase", "catch", "defend", "protect", "rob", "loot", "hide",
            "enter", "leave", "head", "use", "press", "hold", "tap", "select", "open", "rest", "buy", "sell", "visit",
            "track", "escort", "board", "reach", "climb", "call", "answer", "new", "objective", "mission", "chapter",
            "old", "young", "little", "big", "poor", "mr", "mrs", "ms", "dr", "saint", "fort", "lake", "river", "mount",
            "port", "north", "south", "east", "west", "guess", "think", "know", "believe", "hope", "wish", "reckon", "mean",
            "tell", "told", "said", "check", "keep", "let", "make", "give", "put", "try", "stay", "watch", "move", "hurry",
            "nice", "cool", "thought", "maybe", "perhaps", "sounds", "looks", "seems", "feels", "liberty", "vice", "city",
        )

        /**
         * Zamir, ünlem ve sık sözcükler: konuşan adı değildir (#1694 "It:", #1837 benzetimi "They", "Nah").
         * SpeakerNameGuard.NOT_NAMES bunları da içerir (cümle içinde korunmaz). Mac/iPhone SpeakerLabels.plainWords, Windows
         * SpeakerLabels.PlainWords aynı.
         */
        val plainWords: Set<String> = setOf(
            "it", "it's", "its", "he", "she", "we", "they", "him", "her", "his", "us", "them", "me", "my", "our", "your",
            "this", "that", "these", "those", "there", "here", "what", "who", "why", "how", "when", "where", "yes", "yeah",
            "no", "not", "oh", "hey", "ok", "okay", "so", "go", "do", "is", "are", "was", "be", "in", "on", "at", "to",
            "up", "or", "if", "but", "now", "then", "well", "just", "with", "for", "from", "get", "got", "let's",
            "i", "you", "their", "the", "a", "an", "and", "all", "nah", "yep", "yup", "nope", "ooh", "ohh", "ah", "uh",
            "um", "hmm", "huh", "whoa", "wow", "hi", "hello", "alright", "right", "sure", "please", "sorry", "thanks",
            "look", "listen", "wait", "come", "see", "say", "yo", "damn", "shit", "fuck", "god", "jesus", "man",
            "were", "had", "has", "have", "did", "does", "can", "will", "would", "should", "could", "maybe", "anyway",
        )

        private fun sentenceKey(body: String) = body.filter { it.isLetter() }.lowercase(Locale.ROOT).take(12)

        /** Sonuna "r"/"l" yapışmış zamir ya da ünlem ("ohr", "ohl", "yeahr", "theyr"). */
        internal fun isStuckWord(lower: String): Boolean {
            if (lower.length < 3 || lower.last() !in "rl") return false
            val stem = lower.dropLast(1)
            return stem in plainWords || stem in OcrNoise.commonWords
        }

        /**
         * Adın ardından okunan yeni ilk sözcük: önceki ilk sözcüklerin OCR varyantı değil ("Master", "Mast", "Mastek";
         * "Beach", "Leacher"). Uzun olanın baştan kısa olan kadarı karşılaştırılır.
         */
        private fun isNewFirstWord(word: String, seen: Set<String>): Boolean = seen.none { other ->
            val shorter = minOf(word.length, other.length)
            when {
                shorter < 3 -> false
                other.startsWith(word) || word.startsWith(other) -> true
                else -> shorter >= 4 && similarity(word.take(shorter), other.take(shorter)) >= MIN_SIMILARITY - 1e-9
            }
        }

        private val contractions = listOf("'s", "’s", "n't", "n’t", "'re", "’re", "'ll", "’ll", "'ve", "’ve", "'d", "’d", "'m", "’m")

        /**
         * İki noktasız etiketin sözcüğü: baş harfi büyük, küçük harf de taşıyan ("Arthur"; tümü büyük harfli HUD/menü yazısı
         * değil), yalnız harf/kesme/tire, kısaltma ("It's", "Couldn't"), sık sözcük ya da görev adı değil. Sonuna harf
         * yapışmış sık sözcük ("Ohr", "Ohl", "Yeahr") ve tire/kesmeyle biten okunuş ("Lucia-") da ad değil.
         */
        private fun isBareWord(word: String): Boolean {
            val lower = word.lowercase(Locale.ROOT)
            return isClean(word) && word.drop(1).any { it.isLowerCase() } && word.count { it.isLetter() } >= 2 &&
                contractions.none { lower.endsWith(it) } && lower !in OcrNoise.commonWords &&
                lower !in SubtitleSegmenter.notNames && lower !in bareNotNames && lower !in plainWords &&
                !isStuckWord(lower) && word.last().isLetter()
        }

        private fun startsSentence(body: String): Boolean {
            val start = body.dropWhile { it in "\"'“‘¿¡" }
            return start.isNotEmpty() && start[0].isUpperCase() && body.any { it.isLowerCase() }
        }

        /** 1 - düzenleme uzaklığı / uzun olanın uzunluğu. */
        internal fun similarity(a: String, b: String): Double {
            val longest = max(a.length, b.length)
            if (longest == 0) return 1.0
            var previous = IntArray(b.length + 1) { it }
            for (i in 1..a.length) {
                val current = IntArray(b.length + 1)
                current[0] = i
                for (j in 1..b.length) {
                    current[j] = minOf(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + if (a[i - 1] == b[j - 1]) 0 else 1)
                }
                previous = current
            }
            return 1 - previous[b.length].toDouble() / longest
        }
    }
}
