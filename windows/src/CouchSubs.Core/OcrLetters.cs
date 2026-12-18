// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.RegularExpressions;

namespace CouchSubs.Core;

/// <summary>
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
///   başında ya da konuşan adının hemen ardında ("Freddie: Y o... listen up.", #1735) birleşir.
/// - Büyük harfli yazıda "IT'S" "I-r's" okunur ("I-r's TIME CHILD."), "NEW" "NFW" okunur ("NFW WEAPON ACQUIRED"; çeviri
///   "Silah elde edilmedi" çıkıyordu) ve kısaltmanın kesmesi boşluk okunur ("YOU RE NOT.", "DON T", "LET S", "I M"):
///   büyük harfli bilinen kısaltma kalıpları birleşir. Bu kurallar (<see cref="RepairCaps"/>) ekran yazısında da uygulanır.
/// Mac/iPhone (OcrLetters.swift) ve Android (OcrLetters.kt) aynı kuralları uygular; ortak deneme ocr-misreads.json "letters".
/// </summary>
public static partial class OcrLetters
{
    [GeneratedRegex(@"(?<![\p{L}'’])([Vv])[Vv](?=\p{L})")]
    private static partial Regex DoubleV();

    [GeneratedRegex(@"(?<![\p{L}\p{N}])[-–]r (?=\p{Lu}{2,}(?!\p{Ll}))")]
    private static partial Regex DashedT();

    [GeneratedRegex(@"(?<![\p{L}'’])I-r(?=['’][sS](?!\p{L}))")]
    private static partial Regex DashedIt();

    [GeneratedRegex(@"(?<![\p{L}'’])NFW(?= \p{Lu}{2,})")]
    private static partial Regex NfwNew();

    /// <summary>Küçük harfli iki sözcük arasında "of" "ot" okunur ("Rest at site ot grace", #1677; İngilizcede "ot" yok).</summary>
    [GeneratedRegex(@"(?<=\p{Ll} )ot(?= \p{Ll})")]
    private static partial Regex OtOf();

    /// <summary>Kesmesi boşluk okunmuş büyük harfli kısaltma ("YOU RE", "DON T", "LET S", "I M").</summary>
    [GeneratedRegex(@"(?<![\p{L}'’])(?:(YOU|WE|THEY|WHO) (RE|VE|LL)|(DON|CAN|WON|ISN|AREN|DIDN|DOESN|WASN|WEREN|HAVEN|HASN|HADN|SHOULDN|WOULDN|COULDN|AIN) (T)|(IT|THAT|THERE|WHAT|LET|HE|SHE|WHO) (S)|(I) (M|LL|VE))(?![\p{L}'’])")]
    private static partial Regex SpacedContraction();

    [GeneratedRegex(@"^((?:\p{Lu}\p{Ll}+: )?)Y (?=(?:o|up|ep|eah|['’]know|['’]all)(?!\p{L}))")]
    private static partial Regex SplitYo();

    /// <summary>
    /// "I'm" satır başında, konuşan adının ardında ya da cümle başında "Pm" okunur ("Pm going home.", "César: Pm here.";
    /// #1735 g1033; İngilizcede "Pm" diye başlayan cümle yok, "PM" saat dokunulmaz).
    /// </summary>
    [GeneratedRegex(@"(^(?:\p{Lu}\p{Ll}+: )?|[.!?] )Pm (?=\p{L})")]
    private static partial Regex PmIm();

    /// <summary>"Hey" "I-ley" okunur (H'nin iki dikmesi "I-l"; #1735 g1033).</summary>
    [GeneratedRegex(@"(?<![\p{L}'’])I-ley(?!\p{L})")]
    private static partial Regex DashedHey();

    /// <summary>
    /// İspanyolca "señor" (#1782, Indiana Jones): yazı tanıma "ñ"yi "ö", "h", "fi", "fl", "ri" ya da "n" okuyor ("seöor",
    /// "Sehor", "sefior"); çeviri motoru bozuk sözcüğü olduğu gibi taşıyordu ("seör"). İngilizcede bu biçimlerde sözcük yok;
    /// "señora", "señorita", "señores" de. Ardından "Adi, señor" ("Adiós" sonundaki "ós" okunmamış; motor "Adi efendi"
    /// çeviriyordu) "Adiós" olur. Mac ve Android aynı.
    /// </summary>
    [GeneratedRegex(@"(?<![\p{L}'’])([Ss])e(?:ö|ő|ô|õ|ó|ò|h|fi|fl|ri|rl|ii|n)(?=or(?:a|ita|es|as)?(?![\p{L}]))")]
    private static partial Regex Senor();

    [GeneratedRegex(@"(?<![\p{L}'’])Adi(?:o|ö|ó)?s?(?=[,.!]? [Ss]eñor)")]
    private static partial Regex Adios();

    /// <summary>
    /// Cümle sonundaki "?" tek "0"/"O" okunur ("These guys didn't think of that 0"; #1735 g1212, Windows beta.126 GTA 6): aynı
    /// replik "?"li ve "0"lı iki satır sayılıp ikinci kez çevriliyor, TV'de çevirinin sonunda "0" görünüyordu. İlk kural yalnız
    /// kapalı bir sözcük listesinden ("that", "it", "you"…) sonra uyguluyordu; "Rocco, the celebrity drug dog 0", "…, Jay 0",
    /// "Yo, whaddup 0" (#1735 g1219, beta.127) kaçıyordu. Artık satırın sonundaki tek "0" ardından sayı gelebilecek bir
    /// sözcükten (<see cref="NumberWords"/>: "level", "is", "at", "room"…) sonra gelmiyorsa ve satırda başka rakam yoksa "?"
    /// olur; "O" yalnız küçük harfli sözcükten sonra ("Big O" kalır). "level 0", "is 10", "2 or 0" dokunulmaz. Mac/iPhone ve
    /// Android aynı (ortak deneme ocr-misreads.json "letters").
    /// </summary>
    internal static string WithStrayQuestion(string text)
    {
        if (!(text.EndsWith(" 0", StringComparison.Ordinal) || text.EndsWith(" O", StringComparison.Ordinal)) || text.Count(char.IsDigit) > 1)
            return text;
        var tokens = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length < 2) return text;
        var word = tokens[^2];
        if (word.Count(char.IsLetter) < 2 || !word.All(c => char.IsLetter(c) || c is '\'' or '’') || !char.IsLetter(word[0])
            || NumberWords.Contains(word.ToLowerInvariant())) return text;
        if (tokens[^1] == "O" && !char.IsLower(word[0])) return text;
        return text[..^1].TrimEnd() + "?";
    }

    /// <summary>Ardından sayı gelebilen sözcükler: bunlardan sonraki sondaki "0" gerçek sayıdır ("level 0", "Room 0", "is 0").</summary>
    internal static readonly HashSet<string> NumberWords =
    [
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
    ];

    /// <summary>Kesmeli sözcük sonu ve ardından satır sonu ya da büyük harfle başlayan sözcük ("hands'", "honking' You").</summary>
    [GeneratedRegex(@"(?<=[\p{L}.!?])['’](?=$|\s+[""“]?\p{Lu})")]
    private static partial Regex ClosingMark();

    /// <summary>Kesmeyle açılan alıntı ("'Real good.", "'my truck is big"); söyleyiş kesmeleri ("'em", "'cause") sayılmaz.</summary>
    [GeneratedRegex(@"(?:^|\s)['‘’](\p{L}+)")]
    private static partial Regex OpeningQuote();

    /// <summary>Söyleyişte sözcüğün sonundaki harfin yerine konan kesme ("gon'", "ol'", "wit'", "an'").</summary>
    private static readonly HashSet<string> DroppedEndings =
        ["gon", "ol", "wit", "an", "o", "n", "fo", "lil", "tha", "th", "ya", "y", "mo"];

    private static readonly HashSet<string> Elisions =
    [
        "em", "cause", "cuz", "bout", "til", "till", "sup", "round", "kay", "n", "nother", "tis", "twas", "fore", "ere", "ey", "ay",
    ];

    /// <summary>Satırın harf hataları düzeltilmiş hali.</summary>
    public static string Repair(string line)
    {
        var text = RepairWords(RepairCaps(RepairItalic(line)));
        if (text.StartsWith("Y ", StringComparison.Ordinal) || text.Contains(": Y ", StringComparison.Ordinal))
            text = SplitYo().Replace(text, "${1}Y");
        if (text.Contains("Pm ", StringComparison.Ordinal)) text = PmIm().Replace(text, m => m.Groups[1].Value + "I'm ");
        if (text.Contains("I-ley", StringComparison.Ordinal)) text = DashedHey().Replace(text, "Hey");
        if (text.Contains("se", StringComparison.OrdinalIgnoreCase))
        {
            text = Senor().Replace(text, "${1}eñ");
            if (text.Contains("Adi", StringComparison.Ordinal)) text = Adios().Replace(text, "Adiós");
        }
        text = WithStrayQuestion(text);
        if (text.Contains('\'') || text.Contains('’')) text = Exclamations(text);
        if (text.Contains(';')) text = SemicolonName().Replace(text, m =>
            NotSpeakers.Contains(m.Groups[1].Value.ToLowerInvariant()) ? m.Value : m.Groups[1].Value + ": ");
        if (text.Contains(",..", StringComparison.Ordinal) || text.Contains(".-.", StringComparison.Ordinal))
            text = MixedDots().Replace(text, "...");
        if (text.Contains("..", StringComparison.Ordinal)) text = TwoDots().Replace(text, "...");
        return text;
    }

    /// <summary>
    /// İtalik yazı tipi (GitHub #1882, Windows beta.130, Stranger Than Heaven demosu): yazı tanıma eğik "l"yi ve "I"yı "/"
    /// okuyor, kesmenin önüne boşluk koyuyor, "t"yi "f" okuyor ("Where the he// did he go!?", "/ gotta eat something...",
    /// "/t's not even…", "/'// give you that.", "Why don 'f you fry looking for the ac/ua/ ki//er?", "gettin '", "fo remind").
    /// Tek başına "/" ardından küçük harfli sözcük (ya da "/") gelince "I" ("press / to" dokunulmaz); harfe değen "//" "ll";
    /// sözcükteki tek "/" "l"/"t" (başta "I") okunuşlarından bilinen sözcük listesinde tek sözcük çıkıyorsa o (aynı sözcükte
    /// "f" "t" sayılabilir); çıkmazsa sözcük başındaki "/" küçük harften önce "l", bilinen sözcüğün sonundaki "/" satır sonunda
    /// "!"; "and/or", "1/2", "km/h" dokunulmaz. Kesmenin önündeki boşluk atılır ("don 't", "YOU 're", "gettin '"); "don'f"
    /// "don't"; tek başına "fo" "to" olur. Mac (OcrLetters.swift) ve Android (OcrLetters.kt) aynı; ocr-misreads.json "letters".
    /// </summary>
    public static string RepairItalic(string line)
    {
        var text = line;
        if (text.Contains('/'))
        {
            text = LoneSlash().Replace(text, "I");
            text = RepairSlashWords(text);
        }
        if (text.Contains('\'') || text.Contains('’'))
        {
            text = SpacedMark().Replace(text, m =>
            {
                string head = m.Groups[1].Value, mark = m.Groups[2].Value, tail = m.Groups[3].Value;
                var lower = head.ToLowerInvariant();
                if ((tail == "t" || tail == "f") && Negations.Contains(lower)) return head + mark + "t";
                if (tail != "t" && tail != "f" && Pronouns.Contains(lower)) return head + mark + tail;
                return m.Value;
            });
            text = StuckNegation().Replace(text, m =>
                Negations.Contains(m.Groups[1].Value.ToLowerInvariant()) ? m.Groups[1].Value + m.Groups[2].Value + "t" : m.Value);
            text = DroppedG().Replace(text, "$1");
        }
        if (text.Contains("fo ", StringComparison.Ordinal)) text = FoTo().Replace(text, "to");
        return text;
    }

    [GeneratedRegex(@"(?<![^\s])/(?=\s+(?:/|(?!to(?!\p{L}))\p{Ll}{2}))")]
    private static partial Regex LoneSlash();

    [GeneratedRegex(@"(?<![\p{L}'’])(\p{L}+) (['’])(t|f|re|ll|ve|m|d|s)(?![\p{L}'’])")]
    private static partial Regex SpacedMark();

    [GeneratedRegex(@"(?<![\p{L}'’])(\p{L}+)(['’])f(?![\p{L}'’])")]
    private static partial Regex StuckNegation();

    [GeneratedRegex(@"(?<=\p{Ll}in) (['’])(?=$|[\s.,!?])")]
    private static partial Regex DroppedG();

    [GeneratedRegex(@"(?<![\p{L}'’/])fo(?= \p{L})")]
    private static partial Regex FoTo();

    [GeneratedRegex(@"^(?:\s*$|\s+[""“\p{Lu}])")]
    private static partial Regex LineEndAfter();

    /// <summary>Olumsuzluk kısaltmalarının kökleri ("don't", "wasn't") ve kesmeyle kısalan zamirler ("you're", "I've").</summary>
    internal static readonly HashSet<string> Negations =
    [
        "don", "can", "won", "didn", "doesn", "isn", "aren", "wasn", "weren", "haven", "hasn", "hadn", "shouldn", "wouldn",
        "couldn", "ain", "mustn", "needn",
    ];
    internal static readonly HashSet<string> Pronouns = ["i", "you", "we", "they", "he", "she", "it", "that", "there", "what", "who", "let"];
    private static readonly HashSet<string> ContractionTails = ["t", "re", "ll", "ve", "m", "d", "s"];

    private static bool IsRunChar(char c) => char.IsAsciiLetter(c) || c == '/' || c == '\'' || c == '’';

    private static string RepairSlashWords(string text)
    {
        var result = new System.Text.StringBuilder(text.Length);
        var index = 0;
        while (index < text.Length)
        {
            if (!IsRunChar(text[index])) { result.Append(text[index]); index++; continue; }
            var end = index;
            while (end < text.Length && IsRunChar(text[end])) end++;
            var run = text[index..end];
            var beforeDigit = index > 0 && char.IsDigit(text[index - 1]);
            var afterDigit = end < text.Length && char.IsDigit(text[end]);
            // "/'//" ("I'll") harfsiz olsa da kesmeli kısaltmadır.
            string? fixedRun = null;
            if (run.Contains('/') && run.Any(c => char.IsAsciiLetter(c) || c == '\'' || c == '’') && !beforeDigit && !afterDigit)
                fixedRun = RepairedSlashRun(run, text[end..]);
            result.Append(fixedRun ?? run);
            index = end;
        }
        return result.ToString();
    }

    private static string? RepairedSlashRun(string run, string rest)
    {
        // Baştaki ve sondaki kesme ("'em", alıntı) dokunulmadan kalır.
        var start = 0;
        var stop = run.Length;
        while (start < stop && (run[start] == '\'' || run[start] == '’')) start++;
        while (stop > start && (run[stop - 1] == '\'' || run[stop - 1] == '’')) stop--;
        string lead = run[..start], trail = run[stop..], body = run[start..stop];
        var marks = body.Count(c => c == '\'' || c == '’');
        if (marks > 1) return null;
        if (marks == 1)
        {
            var at = body.IndexOfAny(['\'', '’']);
            string head = body[..at], tail = body[(at + 1)..];
            var realTail = tail.Replace('/', 'l');
            if (!ContractionTails.Contains(realTail.ToLowerInvariant())) return null;
            var fixedTail = realTail.Length > 1 && realTail.All(char.IsUpper) ? realTail.ToUpperInvariant() : realTail.ToLowerInvariant();
            string fixedHead;
            if (head == "/") fixedHead = "I";
            else if (head.Contains('/'))
            {
                var word = RepairedSlashWord(head, lineEnd: false);
                if (word is null) return null;
                fixedHead = word;
            }
            else fixedHead = head;
            if (fixedHead.Length == 0) return null;
            return lead + fixedHead + body[at] + fixedTail + trail;
        }
        var lineEnd = trail.Length == 0 && LineEndAfter().IsMatch(rest);
        var repaired = RepairedSlashWord(body, lineEnd);
        return repaired is null ? null : lead + repaired + trail;
    }

    /// <summary>"/" içeren tek sözcük (kesmesiz).</summary>
    internal static string? RepairedSlashWord(string word, bool lineEnd)
    {
        var letters = new string(word.Where(char.IsAsciiLetter).ToArray());
        if (letters.Length == 0 || !word.All(c => char.IsAsciiLetter(c) || c == '/')) return null;
        var parts = word.Split('/');
        if (parts.Length == 2 && parts.All(p => p.Length >= 2 && KnownWords.Contains(p.ToLowerInvariant()))) return null;
        var upper = letters.Length >= 2 && letters.All(char.IsUpper);
        var lower = word.ToLowerInvariant().ToCharArray();
        // Harfe değen "//" "ll".
        for (var i = 0; i + 1 < lower.Length;)
        {
            if (lower[i] == '/' && lower[i + 1] == '/' && ((i > 0 && char.IsLetter(lower[i - 1])) || (i + 2 < lower.Length && char.IsLetter(lower[i + 2]))))
            {
                lower[i] = 'l'; lower[i + 1] = 'l'; i += 2;
            }
            else i++;
        }
        var slashes = Enumerable.Range(0, lower.Length).Where(i => lower[i] == '/').ToArray();
        string? result = null;
        if (slashes.Length == 0) result = new string(lower);
        else
        {
            // Tek harfin ardındaki "/" ("I/ uh," virgül okunuşu) sözcük sayılmaz.
            if (slashes.Length > 3 || (slashes[0] != 0 && letters.Length < 2)) return null;
            var fs = Enumerable.Range(0, lower.Length).Where(i => lower[i] == 'f').Take(2).ToArray();
            var hits = new Dictionary<string, int>(StringComparer.Ordinal);
            void Visit(char[] chars, int k, int ls)
            {
                if (k == slashes.Length)
                {
                    var candidate = new string(chars);
                    if (KnownWords.Contains(candidate)) hits[candidate] = Math.Max(hits.GetValueOrDefault(candidate, -1), ls);
                    return;
                }
                var at = slashes[k];
                foreach (var letter in at == 0 ? "lti" : "lt")
                {
                    var next = (char[])chars.Clone();
                    next[at] = letter;
                    Visit(next, k + 1, ls + (letter == 'l' ? 1 : 0));
                }
            }
            for (var mask = 0; mask < 1 << fs.Length; mask++)
            {
                var chars = (char[])lower.Clone();
                for (var bit = 0; bit < fs.Length; bit++) if ((mask & (1 << bit)) != 0) chars[fs[bit]] = 't';
                Visit(chars, 0, 0);
            }
            var ranked = hits.OrderByDescending(h => h.Value).ThenBy(h => h.Key, StringComparer.Ordinal).ToList();
            if (ranked.Count > 0 && (ranked.Count == 1 || ranked[1].Value < ranked[0].Value)) result = ranked[0].Key;
            else if (ranked.Count == 0)
            {
                var stem = new string(lower, 0, lower.Length - 1);
                if (slashes.Length == 1 && slashes[0] == lower.Length - 1 && lineEnd && KnownWords.Contains(stem))
                    return (char.IsUpper(word[0]) ? char.ToUpperInvariant(stem[0]) + stem[1..] : stem) + "!";
                if (slashes.Length == 1 && slashes[0] == 0 && lower.Length >= 3 && lower.Skip(1).All(char.IsLetter) && word.Skip(1).All(char.IsLower))
                    result = "l" + new string(lower, 1, lower.Length - 1);
            }
        }
        if (result is null) return null;
        if (upper) return result.ToUpperInvariant();
        if (char.IsUpper(word[0]) || (word[0] == '/' && result[0] == 'i')) return char.ToUpperInvariant(result[0]) + result[1..];
        return result;
    }

    /// <summary>
    /// Konuşan adının iki noktası noktalı virgül okunur ("Jason; Here go.", "Tyrone; Y'all…", GitHub #1735 GTA 6): satırın başındaki tek büyük harfli sözcükten sonraki "; " iki nokta olur (sık sözcükler "Okay;", "Well;" dokunulmaz). Üç noktanın arasına virgül ya da tire karışır ("Hey,.. you", "Shit.-. who"): üç nokta olur. Mac ve Android aynı.
    /// </summary>
    [GeneratedRegex(@"^(\p{Lu}\p{Ll}+); (?=\p{L})")]
    private static partial Regex SemicolonName();

    [GeneratedRegex(@"(?<=\p{L}),\.\.(?!\.)|(?<=\p{L})\.-\.(?!\.)")]
    private static partial Regex MixedDots();

    /// <summary>Noktalı virgülle biten ama konuşan adı olmayan sık sözcükler.</summary>
    private static readonly HashSet<string> NotSpeakers = ["okay", "ok", "well", "yes", "no", "now", "then", "and", "but", "so", "fine", "sure", "right", "look", "listen", "wait", "oh", "hey", "yeah", "however", "anyway", "first", "also", "note"];

    /// <summary>
    /// İki nokta: yazı tanıma üç noktanın birini kaçırıyor ("..Now I must bid farewell..", "So, go now.."). Aynı replik bir
    /// okunuşta "..." bir okunuşta ".." olunca çeviri belleği tutmuyor, tekrar eden replik yeniden ve başka türlü
    /// çevriliyordu (GitHub #1713, Dark Souls Remastered). Üç nokta olur; dört ve daha çok nokta dokunulmaz.
    /// </summary>
    [GeneratedRegex(@"(?<!\.)\.\.(?!\.)")]
    private static partial Regex TwoDots();

    /// <summary>
    /// Yalnız harf karışmaları ("VV", "-r HE", "I-r's", "NFW", "YOU RE", "site ot grace"): ekran yazısında da güvenli (ünlem ve "Y o"
    /// kuralları altyazıya özgü).
    /// </summary>
    public static string RepairCaps(string line)
    {
        var text = line;
        if (text.Contains('V') || text.Contains('v')) text = DoubleV().Replace(text, m => m.Groups[1].Value == "V" ? "W" : "w");
        if (text.Contains("-r ") || text.Contains("–r ")) text = DashedT().Replace(text, "T");
        if (text.Contains("I-r", StringComparison.Ordinal)) text = DashedIt().Replace(text, "IT");
        if (text.Contains("NFW", StringComparison.Ordinal)) text = NfwNew().Replace(text, "NEW");
        if (text.Contains(" ot ", StringComparison.Ordinal)) text = OtOf().Replace(text, "of");
        if (text.Contains(' ')) text = SpacedContraction().Replace(text, m =>
        {
            for (var g = 1; g < m.Groups.Count; g += 2)
                if (m.Groups[g].Success) return m.Groups[g].Value + "'" + m.Groups[g + 1].Value;
            return m.Value;
        });
        return text;
    }

    /// <summary>
    /// İnce kenarlıklı yazı tipinde (GTA 5, Android ML Kit, CS-5EVH2Y) harfler bölünüp birleşir: "m" "rn"/"ri"/"rri"/"rm",
    /// "n" "rn"/"ri", "d" "cl", "h" "li" okunur ("He's dead to rie", "waste of tirne", "Corme on", "This is rriy rissiori,
    /// clog. We're goirng.", "deacl"). Aynı replik her karede başka bozuk okunup ayrı satır olarak çevriliyordu. Bilinen
    /// sözcük listesinde (core/Sources/CouchSubsCore/Resources/ocr/ocr-words.txt) olmayan küçük harfli sözcük, bu değişimlerle
    /// (en çok üç yerde) listeden tek bir sözcüğe dönüşüyorsa onarılır; listedeki sözcüklere ("corn", "burn", "clear", "lie",
    /// "clay") ve büyük harfli sözcüklere dokunulmaz, birden çok sözcüğe dönüşebilen okuma olduğu gibi kalır. Mac ve Android aynı.
    /// </summary>
    public static string RepairWords(string line)
    {
        if (KnownWords.Count == 0 || line.IndexOfAny(['r', 'c', 'l']) < 0) return line;
        var result = new System.Text.StringBuilder(line.Length);
        var word = new System.Text.StringBuilder();
        void Flush()
        {
            if (word.Length == 0) return;
            var text = word.ToString();
            result.Append(RepairedWord(text) ?? text);
            word.Clear();
        }
        foreach (var c in line)
        {
            if (char.IsAsciiLetter(c)) word.Append(c);
            else { Flush(); result.Append(c); }
        }
        Flush();
        return result.ToString();
    }

    /// <summary>Harf karışması değişimleri (okunan → asıl).</summary>
    private static readonly (string Read, string Real)[] LetterSwaps =
        [("rri", "m"), ("rn", "m"), ("rn", "n"), ("rm", "m"), ("ri", "m"), ("ri", "n"), ("cl", "d"), ("li", "h")];

    /// <summary>Bilinen İngilizce sözcükler (ocr-words.txt; Mac ve Android aynı dosya).</summary>
    public static readonly HashSet<string> KnownWords = LoadKnownWords();

    private static HashSet<string> LoadKnownWords()
    {
        using var stream = typeof(OcrLetters).Assembly.GetManifestResourceStream("ocr-words.txt");
        if (stream is null) return [];
        using var reader = new StreamReader(stream, System.Text.Encoding.UTF8);
        return reader.ReadToEnd().Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0 && !l.StartsWith('#')).ToHashSet(StringComparer.Ordinal);
    }

    private static string? RepairedWord(string word)
    {
        if (word.Length < 2) return null;
        for (var i = 1; i < word.Length; i++) if (char.IsUpper(word[i])) return null;
        var lower = word.ToLowerInvariant();
        if (KnownWords.Contains(lower)) return null;
        if (!lower.Contains("rn") && !lower.Contains("ri") && !lower.Contains("rm") && !lower.Contains("cl") && !lower.Contains("li")) return null;
        var hits = new HashSet<string>(StringComparer.Ordinal);
        SwapVariants(lower, 0, 0, hits);
        if (hits.Count != 1) return null;
        var fix = hits.First();
        return char.IsUpper(word[0]) ? char.ToUpperInvariant(fix[0]) + fix[1..] : fix;
    }

    private static void SwapVariants(string word, int start, int depth, HashSet<string> hits)
    {
        if (depth >= 3) return;
        for (var i = start; i < word.Length; i++)
        {
            // Sözcük başında "m" yalnız "r" okunup ardındaki "i" kalır ("rissiori" → "mission").
            (string Read, string Real)[] swaps = i == 0 ? [.. LetterSwaps, ("ri", "mi")] : LetterSwaps;
            foreach (var (read, real) in swaps)
            {
                if (string.CompareOrdinal(word, i, read, 0, read.Length) != 0 || i + read.Length > word.Length) continue;
                var changed = word[..i] + real + word[(i + read.Length)..];
                if (KnownWords.Contains(changed)) hits.Add(changed);
                SwapVariants(changed, i + real.Length, depth + 1, hits);
            }
        }
    }

    private static string Exclamations(string line)
    {
        // Satırda alıntı tırnağı açılmışsa sondaki kesme onu kapatıyor olabilir.
        foreach (Match match in OpeningQuote().Matches(line))
            if (!Elisions.Contains(match.Groups[1].Value.ToLowerInvariant())) return line;
        return ClosingMark().Replace(line, match =>
        {
            var last = line[match.Index - 1];
            if (last is '.' or '!' or '?') return "";
            var start = match.Index;
            while (start > 0 && char.IsLetter(line[start - 1])) start--;
            var word = line[start..match.Index].ToLowerInvariant();
            // Kısaltmadan sonra yapışan kesme ("can't'") atılır; satırın ilk sözcüğünden sonraki kesme konuşan adının iki
            // noktasıdır ("Jason' We're selling…" → "Jason: We're…").
            if (start > 0 && line[start - 1] is '\'' or '’') return "";
            if (word.EndsWith("in", StringComparison.Ordinal) || DroppedEndings.Contains(word)) return match.Value;
            var speaker = start == 0 && start < match.Index && char.IsUpper(line[start]) && match.Index + match.Length < line.Length;
            return speaker ? ":" : "!";
        });
    }
}
