// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// Oturumda bilinen konuşan adlarıyla bozuk okunan konuşan etiketinin onarımı. GTA 6'da renkli ad her karede başka
/// okunuyor, <see cref="OcrNoise"/> kısa kırıntıları atıyordu ama uzun bozuk okunuşlar ("ancic;co:" = Francisco, "Cecal:" =
/// Local, "acai:"; g1257: "Dre Quan:", "IDI VQ)uan:" = Dre'Quan) cümleyle birlikte DeepL'e ve TV'ye yanlış ad olarak
/// gidiyordu (GitHub #1735, Windows beta.125). Etiket en çok üç parçadır; harfleri bilinen adla aynıysa o ada düzeltilir.
/// Altyazı hattı çeviriye giden satırların temiz konuşan adlarını öğrenir (<see cref="Learn"/>). Okunan etiket
/// (<see cref="Repair"/>): bilinen adsa dokunulmaz; temiz büyük harfli adsa (en az 4 harf) ve en az iki satırda geçmiş bir
/// bilinen ada benzerliği en az %60 ise o ada düzeltilir (aynı etiket iki ayrı cümlede okunduysa gerçek addır); harf dışı
/// im taşıyan ya da küçük harfle başlayan etiket bilinen bir ada ya da kenardan kesik parçasına %60 benziyorsa o ada
/// düzeltilir, benzemiyorsa (yalnız tek parçalı etiket) atılır (cümle kalır). Kısa gerçek adlar ("Cal", "Iao") dokunulmaz. Mac/iPhone
/// (SpeakerLabels.swift) ve Android (SpeakerLabels.kt) aynı; ortak deneme dosyası speaker-labels.json.
///
/// İki noktasız konuşan adı (<see cref="BareLabel"/>): RDR2 renkli adı iki nokta koymadan yazıyor ("Arthur We have to.");
/// etiket tanınmadığı için ad renklenmiyor, ad cümleyle birlikte çeviriye gidiyor, paket tutmuyordu (GitHub #1835, iPhone
/// 1.0.24). Satır başındaki en çok üç büyük harfli ad sözcüğü, ardından noktalama taşıyan, büyük harfle başlayan cümle en az
/// iki ayrı ilk sözcükle okunduysa ya da iki noktayla en az iki satırda öğrenilmiş adsa "Ad: cümle" olur. Hitap ("Arthur,
/// that…"), sık sözcük, kısaltma ("It's"), tümü büyük harfli yazı, görev fiili ("Meet Dutch in the saloon") ve aynı sözcükle
/// süren ad ("Lucia Caminos was…") etiket değildir. İki noktasız öğrenilmiş adın küçük harfli devamı da etikettir ("Dutch
/// where we don't have to hide."); iki noktayla okunmuş adda değil. Ardından iki büyük harfli ad sözcüğü gelirse ("Sheriff
/// Gray How…") uzun ad öğrenilene dek dokunulmaz.
///
/// Gerçek günlüklerin benzetiminde #1837 sık sözcükleri ve OCR kırıntılarını da ad öğreniyordu ("They push in here…",
/// "Ohr fuck!", "Yeahr well…", "Nah Get out!" GTA 6; "Parade Master"/"Parade Mastek!" ve iki noktalı reklam satırı
/// "Experience: Toyota in Japan!" Lies of P): TV'de satır başında "They:" çıkıyordu. Artık zamir/ünlem/sık sözcük
/// (<see cref="PlainWords"/>, SpeakerNameGuard.NotNames ile ortak), sonuna harf yapışmış sık sözcük ("Ohr", "Yeahr") ve
/// tireyle biten okunuş ad değildir; aynı sözcüğün OCR varyantları ("Master", "Mast", "Mastek"; "Beach", "Leacher") ayrı
/// ilk sözcük sayılmaz; iki noktayla öğrenilen ad en az iki ayrı cümlede okunmuş olmalı.
/// </summary>
public sealed class SpeakerLabels
{
    public const double MinSimilarity = 0.6;
    internal const int Capacity = 64;

    private readonly Dictionary<string, int> known = new(StringComparer.Ordinal);
    /// <summary>Ad → ardından okunan ayrı cümlelerin anahtarları (en çok iki; iki noktasız okunuşu etiket saymak için).</summary>
    private readonly Dictionary<string, HashSet<string>> knownSentences = new(StringComparer.Ordinal);
    private readonly List<string> order = [];
    private readonly Dictionary<string, (string Key, int Sentences)> raw = new(StringComparer.Ordinal);
    /// <summary>İki noktasız etiket adayı → ardından okunan cümlelerin ayrı ilk sözcükleri (<see cref="BareLabel"/>).</summary>
    private readonly Dictionary<string, HashSet<string>> bare = new(StringComparer.Ordinal);
    /// <summary>İki noktayla okunmuş temiz etiketler: bu adların küçük harfli devamı etiket sayılmaz ("Lucia and Jason…").</summary>
    private readonly HashSet<string> colonNames = new(StringComparer.Ordinal);

    public sealed record Fix(string Label, string? Name);

    /// <summary>Çeviriye giden satırın temiz konuşan adı öğrenilir.</summary>
    public void Learn(string source)
    {
        if (SpeakerPrefix.Parse(source) is not { } split) return;
        var name = split.Name;
        if (!IsClean(name) || name.Count(char.IsLetter) < 3 || OcrNoise.CommonWords.Contains(name.ToLowerInvariant())) return;
        if (!known.ContainsKey(name))
        {
            order.Add(name);
            if (order.Count > Capacity)
            {
                known.Remove(order[0]);
                knownSentences.Remove(order[0]);
                order.RemoveAt(0);
            }
        }
        known[name] = known.GetValueOrDefault(name) + 1;
        if (!knownSentences.TryGetValue(name, out var sentences)) knownSentences[name] = sentences = new HashSet<string>(StringComparer.Ordinal);
        if (sentences.Count < 2) sentences.Add(SentenceKey(split.Body));
    }

    /// <summary>Etiketi onarılmış satır ve yapılan iş (atıldıysa ad null); değişmediyse fix null.</summary>
    public (string Text, Fix? Fix) Repair(string line)
    {
        var tokens = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (SemicolonLabel(tokens) is { } semicolon) return semicolon;
        // Etiket en çok üç parça ("Dre Quan:", "IDI VQ)uan:"); ilk iki noktayla biten parçada biter.
        var end = Array.FindIndex(tokens, 0, Math.Min(3, tokens.Length), t => t.EndsWith(':') || t.EndsWith('：'));
        if (end < 0)
        {
            if (BareLabel(tokens) is not { } labelled) return (line, null);
            return (labelled.Text, new Fix(labelled.Name, labelled.Name));
        }
        if (end + 1 >= tokens.Length) return (line, null);
        var label = string.Join(' ', tokens[..(end + 1)])[..^1];
        if (IsClean(label) && label.Length <= SpeakerPrefix.MaxNameLength)
        {
            if (colonNames.Count >= Capacity) colonNames.Clear();
            colonNames.Add(label);
        }
        if (label.Length == 0 || label.Length > OcrNoise.GarbledLabelChars || !label.Any(char.IsLetter) || known.ContainsKey(label))
            return (line, null);
        var body = string.Join(' ', tokens[(end + 1)..]);
        if (!StartsSentence(body)) return (line, null);
        var letters = Letters(label);
        // Harfleri bilinen bir adla birebir aynı ("Dre Quan" = "Dre'Quan"): yalnız boşluk/im farkı.
        if (letters.Length >= 3 && known.Keys.FirstOrDefault(name => Letters(name) == letters) is { } same)
            return ($"{same}: {body}", new Fix(label, same));
        if (IsClean(label))
        {
            var lower = label.ToLowerInvariant();
            if (letters.Length < 4 || OcrNoise.CommonWords.Contains(lower) || SpeakerPrefix.NotNames.Contains(lower)) return (line, null);
            // Bilinen adın yazı tanıma karışmalı okunuşu ("Viruny", "Villiny" = "Vinny"; #1735 g1110): aynı okunuş iki ayrı
            // cümlede gelse de gerçek ad sayılmaz, bilinen ada düzeltilir.
            if (OcrTwin(label) is { } twin) return ($"{twin}: {body}", new Fix(label, twin));
            if (Sentences(label, body) >= 2 || Nearest(label, cut: false, minCount: 2) is not { } fixedName) return (line, null);
            return ($"{fixedName}: {body}", new Fix(label, fixedName));
        }
        if (letters.Length < 3) return (line, null);
        if (Nearest(label, cut: true, minCount: 1) is { } name) return ($"{name}: {body}", new Fix(label, name));
        var marked = label.Any(c => !char.IsLetter(c) && !"'’- ".Contains(c));
        var lowerStart = char.IsLower(label[0]) && !OcrNoise.CommonWords.Contains(label.ToLowerInvariant());
        // Atma yalnız tek parçalı etikette: çok parçalı olan ("you know what:", "Wait, listen:") cümlenin kendisi olabilir.
        if (end != 0 || (!marked && !lowerStart)) return (line, null);
        return (body, new Fix(label, null));
    }

    /// <summary>
    /// İki noktasız etiket sayılmayan sözcükler (sık sözcük ve görev adlarının dışında): ünlem, selam, görev/tuş fiili,
    /// sıfat/unvan ("Old Archibald didn't…") ve yer adı başı.
    /// </summary>
    internal static readonly HashSet<string> BareNotNames =
    [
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
    ];

    private static readonly string[] Contractions = ["'s", "’s", "n't", "n’t", "'re", "’re", "'ll", "’ll", "'ve", "’ve", "'d", "’d", "'m", "’m"];

    /// <summary>İki noktasız konuşan etiketli satır ("Arthur We have to." → "Arthur: We have to."); etiket değilse null.</summary>
    private (string Text, string Name)? BareLabel(string[] tokens)
    {
        if (tokens.Length < 2) return null;
        var lengths = new List<int>();
        for (var length = 1; length <= Math.Min(3, tokens.Length - 1); length++)
        {
            if (!IsBareWord(tokens[length - 1])) break;
            lengths.Add(length);
            var body = string.Join(' ', tokens[length..]);
            if (!StartsSentence(body) || !body.Any(c => ".!?…,".Contains(c))) continue;
            var first = new string(tokens[length].Where(char.IsLetter).ToArray()).ToLowerInvariant();
            var name = string.Join(' ', tokens[..length]);
            if (first.Length == 0 || name.Count(char.IsLetter) < 3 || name.Length > SpeakerPrefix.MaxNameLength) continue;
            if (!bare.ContainsKey(name) && bare.Count >= Capacity) bare.Clear();
            if (!bare.TryGetValue(name, out var seen)) bare[name] = seen = new HashSet<string>(StringComparer.Ordinal);
            if (seen.Count < 3 && IsNewFirstWord(first, seen)) seen.Add(first);
        }
        for (var i = lengths.Count - 1; i >= 0; i--)
        {
            var length = lengths[i];
            var name = string.Join(' ', tokens[..length]);
            var learnedBare = bare.TryGetValue(name, out var seen) && seen.Count >= 2;
            if ((knownSentences.TryGetValue(name, out var sentences) ? sentences.Count : 0) < 2 && !learnedBare) continue;
            var body = string.Join(' ', tokens[length..]);
            if (!StartsSentence(body))
            {
                // RDR2 adı cümlenin bölünen devamında da yazıyor ("Dutch where we don't have to hide."): yalnız iki noktasız
                // öğrenilmiş ad (iki noktalı oyunda "Jason and Lucia…" cümledir).
                if (!learnedBare || colonNames.Contains(name) || !char.IsLower(body[0])) return null;
                return ($"{name}: {body}", name);
            }
            // Ardından iki büyük harfli ad sözcüğü ("Sheriff Gray How…"): adın devamı olabilir, uzun ad öğrenilene dek
            // dokunulmaz. İki noktalı oyunda ardındaki ad sözcüğünün noktası iki noktanın yanlış okunuşu olabilir ("Papa
            // Audacity. I'll…"); iki noktasız oyunda nokta cümleyi bitirir ("Archibald Idiot. Now get after…").
            var next = colonNames.Count == 0 ? tokens[length] : tokens[length].Trim('.', ';');
            if (length + 1 < tokens.Length && IsBareWord(next) && char.IsUpper(tokens[length + 1][0]) && tokens[length + 1] != "I")
                return null;
            return ($"{name}: {body}", name);
        }
        return null;
    }

    /// <summary>
    /// Zamir, ünlem ve sık sözcükler: konuşan adı değildir (#1694 "It:", #1837 benzetimi "They", "Nah").
    /// <see cref="SpeakerNameGuard.NotNames"/> bunları da içerir (cümle içinde korunmaz). Mac/iPhone SpeakerLabels.plainWords,
    /// Android SpeakerLabels.plainWords aynı.
    /// </summary>
    public static readonly IReadOnlySet<string> PlainWords = new HashSet<string>(StringComparer.Ordinal)
    {
        "it", "it's", "its", "he", "she", "we", "they", "him", "her", "his", "us", "them", "me", "my", "our", "your",
        "this", "that", "these", "those", "there", "here", "what", "who", "why", "how", "when", "where", "yes", "yeah",
        "no", "not", "oh", "hey", "ok", "okay", "so", "go", "do", "is", "are", "was", "be", "in", "on", "at", "to",
        "up", "or", "if", "but", "now", "then", "well", "just", "with", "for", "from", "get", "got", "let's",
        "i", "you", "their", "the", "a", "an", "and", "all", "nah", "yep", "yup", "nope", "ooh", "ohh", "ah", "uh",
        "um", "hmm", "huh", "whoa", "wow", "hi", "hello", "alright", "right", "sure", "please", "sorry", "thanks",
        "look", "listen", "wait", "come", "see", "say", "yo", "damn", "shit", "fuck", "god", "jesus", "man",
        "were", "had", "has", "have", "did", "does", "can", "will", "would", "should", "could", "maybe", "anyway",
    };

    /// <summary>
    /// İki noktasız etiketin sözcüğü: baş harfi büyük, küçük harf de taşıyan ("Arthur"; tümü büyük harfli HUD/menü yazısı
    /// değil), yalnız harf/kesme/tire, kısaltma ("It's", "Couldn't"), sık sözcük ya da görev adı değil. Sonuna harf
    /// yapışmış sık sözcük ("Ohr", "Ohl", "Yeahr") ve tire/kesmeyle biten okunuş ("Lucia-") da ad değil.
    /// </summary>
    private static bool IsBareWord(string word)
    {
        var lower = word.ToLowerInvariant();
        return IsClean(word) && word.Skip(1).Any(char.IsLower) && word.Count(char.IsLetter) >= 2
            && !Contractions.Any(c => lower.EndsWith(c, StringComparison.Ordinal)) && !OcrNoise.CommonWords.Contains(lower)
            && !SpeakerPrefix.NotNames.Contains(lower) && !BareNotNames.Contains(lower) && !PlainWords.Contains(lower)
            && !IsStuckWord(lower) && char.IsLetter(word[^1]);
    }

    /// <summary>Sonuna "r"/"l" yapışmış zamir ya da ünlem ("ohr", "ohl", "yeahr", "theyr").</summary>
    internal static bool IsStuckWord(string lower)
    {
        if (lower.Length < 3 || lower[^1] is not ('r' or 'l')) return false;
        var stem = lower[..^1];
        return PlainWords.Contains(stem) || OcrNoise.CommonWords.Contains(stem);
    }

    /// <summary>
    /// Adın ardından okunan yeni ilk sözcük: önceki ilk sözcüklerin OCR varyantı değil ("Master", "Mast", "Mastek";
    /// "Beach", "Leacher"). Uzun olanın baştan kısa olan kadarı karşılaştırılır.
    /// </summary>
    private static bool IsNewFirstWord(string word, HashSet<string> seen) => !seen.Any(other =>
    {
        var shorter = Math.Min(word.Length, other.Length);
        if (shorter < 3) return false;
        if (other.StartsWith(word, StringComparison.Ordinal) || word.StartsWith(other, StringComparison.Ordinal)) return true;
        return shorter >= 4 && Similarity(word[..shorter], other[..shorter]) >= MinSimilarity - 1e-9;
    });

    private static string SentenceKey(string body)
    {
        var letters = new string(body.Where(char.IsLetter).ToArray()).ToLowerInvariant();
        return letters.Length > 12 ? letters[..12] : letters;
    }

    private static string Letters(string text) => new string(text.Where(char.IsLetter).ToArray()).ToLowerInvariant();

    /// <summary>
    /// Yazı tanımanın birbirine karıştırdığı harf öbekleri ("Vinny" → "Viruny", "Villiny"; "Karim" → "Karirn"). Etiket ve
    /// bilinen ad aynı biçime indirilir (<see cref="OcrForm"/>); eşitse etiket o adın okunuşudur. Mac/iPhone ve Android aynı liste.
    /// </summary>
    internal static readonly (string Read, string Real)[] OcrSwaps =
        [("rri", "m"), ("lli", "n"), ("rn", "m"), ("ri", "n"), ("ru", "n"), ("vv", "w"), ("cl", "d")];

    /// <summary>Harflerin karışma öbekleri tek harfe indirilmiş küçük harfli biçimi.</summary>
    internal static string OcrForm(string text)
    {
        var letters = Letters(text);
        var output = new System.Text.StringBuilder();
        var index = 0;
        while (index < letters.Length)
        {
            var swap = OcrSwaps.FirstOrDefault(s => string.CompareOrdinal(letters, index, s.Read, 0, s.Read.Length) == 0
                && index + s.Read.Length <= letters.Length);
            if (swap.Read is not null)
            {
                output.Append(swap.Real);
                index += swap.Read.Length;
            }
            else output.Append(letters[index++]);
        }
        return output.ToString();
    }

    /// <summary>Temiz etiketin yazı tanıma karışmasıyla okunduğu, en az iki satırda geçmiş tek bilinen ad (yoksa null).</summary>
    private string? OcrTwin(string label)
    {
        var form = OcrForm(label);
        if (form.Length < 4) return null;
        var twins = known.Where(pair => pair.Value >= 2 && pair.Key != label && Letters(pair.Key) != Letters(label)
            && OcrForm(pair.Key) == form).Select(pair => pair.Key).ToList();
        return twins.Count == 1 ? twins[0] : null;
    }

    /// <summary>
    /// Konuşan adının iki noktası noktalı virgül okunmuş ("'Vinny; This is us."; #1735 g1110): baştaki tırnak atılmış ad en
    /// az iki satırda geçmiş bilinen adsa ve ardından cümle başlıyorsa etiket "Vinny:" olur.
    /// </summary>
    private (string Text, Fix? Fix)? SemicolonLabel(string[] tokens)
    {
        if (tokens.Length < 2 || !tokens[0].EndsWith(';')) return null;
        var name = tokens[0].TrimStart('"', '\'', '“', '‘')[..^1];
        if (!known.TryGetValue(name, out var count) || count < 2) return null;
        var body = string.Join(' ', tokens[1..]);
        if (!StartsSentence(body)) return null;
        return ($"{name}: {body}", new Fix(tokens[0], name));
    }

    /// <summary>En çok üç sözcük, her sözcük büyük harfle başlıyor, harf ve kesme/tireden başka im yok.</summary>
    internal static bool IsClean(string label)
    {
        var words = label.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return words.Length > 0 && words.All(word => char.IsUpper(word[0]) && word.All(c => char.IsLetter(c) || "'’-".Contains(c)));
    }

    private static bool StartsSentence(string body)
    {
        var start = body.TrimStart('"', '\'', '“', '‘', '¿', '¡');
        return start.Length > 0 && char.IsUpper(start[0]) && body.Any(char.IsLower);
    }

    /// <summary>Temiz bilinmeyen etiketin okunduğu ayrı cümle sayısı (bu okuma dahil).</summary>
    private int Sentences(string label, string body)
    {
        var key = SentenceKey(body);
        if (raw.Count > Capacity) raw.Clear();
        if (!raw.TryGetValue(label, out var entry))
        {
            raw[label] = (key, 1);
            return 1;
        }
        if (entry.Key != key)
        {
            entry = (key, entry.Sentences + 1);
            raw[label] = entry;
        }
        return entry.Sentences;
    }

    /// <summary>
    /// Etikete en çok benzeyen bilinen ad (benzerlik ≥ <see cref="MinSimilarity"/>); iki ayrı ad aynı benzerlikteyse null.
    /// cut: adın kenardan kesik parçası da (en az 3 harf) karşılaştırılır.
    /// </summary>
    private string? Nearest(string label, bool cut, int minCount)
    {
        var core = new string(label.Where(char.IsLetter).ToArray()).ToLowerInvariant();
        string? best = null;
        var bestScore = 0.0;
        var tie = false;
        foreach (var (name, count) in known)
        {
            if (count < minCount) continue;
            var full = new string(name.Where(char.IsLetter).ToArray()).ToLowerInvariant();
            var score = Similarity(core, full);
            if (cut)
            {
                var shortest = Math.Max(3, core.Length - 1);
                for (var length = shortest; length < full.Length; length++)
                {
                    score = Math.Max(score, Similarity(core, full[..length]));
                    score = Math.Max(score, Similarity(core, full[^length..]));
                }
            }
            if (score < MinSimilarity - 1e-9) continue;
            if (best is null || score > bestScore + 1e-9)
            {
                best = name;
                bestScore = score;
                tie = false;
            }
            else if (Math.Abs(score - bestScore) <= 1e-9) tie = true;
        }
        return tie ? null : best;
    }

    /// <summary>1 - düzenleme uzaklığı / uzun olanın uzunluğu.</summary>
    internal static double Similarity(string a, string b)
    {
        var longest = Math.Max(a.Length, b.Length);
        if (longest == 0) return 1;
        var previous = Enumerable.Range(0, b.Length + 1).ToArray();
        for (var i = 1; i <= a.Length; i++)
        {
            var current = new int[b.Length + 1];
            current[0] = i;
            for (var j = 1; j <= b.Length; j++)
                current[j] = Math.Min(Math.Min(previous[j] + 1, current[j - 1] + 1), previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
            previous = current;
        }
        return 1 - (double)previous[b.Length] / longest;
    }
}
