// SPDX-License-Identifier: AGPL-3.0-only

using System.Globalization;
using System.Text.RegularExpressions;

namespace CouchSubs.Core;

/// <summary>
/// Süslü yazı tiplerinde, solan ya da titreyen altyazıda yazı tanıma bazı sözcükleri harf, rakam ve simge
/// karışımı çöpe çevirir ("ou$3e", "waters2aljd"). Bunlar hiçbir dilde sözcük değildir; çevirmen onları
/// olduğu gibi taşır. Sözcük ortasında simge ya da harflerle rakamların iç içe geçtiği parçalar atılır;
/// gerçek bir sözcüğe yapışmış çöp ("waters2aljd") sözcükten ayrılır. "PS5", "R2", "2nd", "100m", "$500"
/// gibi olağan biçimler korunur (Mac'teki OcrNoise ile aynı kurallar).
/// </summary>
public static partial class OcrNoise
{
    private const string Symbols = "$@#%^*_=|\\~<>{}¢£¥§©®°±µ¶¤";

    public static string Clean(string line) => Clean(line, false);

    internal static string Clean(string line, bool keepIdentifiers)
    {
        // Eşya alma bildirimi (WithoutPickupNotice) baştaki sayı aşağıda atılmadan ayrılır; sayısız ad ("Estus Flask")
        // cümleye yapışık kalıyordu (#1713).
        if (!keepIdentifiers && WithoutPickupNotice(line) is { } spoken) return Clean(spoken, false);
        var kept = new List<string>();
        var tokens = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        for (var index = 0; index < tokens.Length; index++)
        {
            var token = tokens[index];
            // Kumanda simgesinin yeri (ButtonIcons.Marker) çöp değildir.
            // Telefonda (keepIdentifiers) tek başına para simgesi mesajın parçasıdır ("$ in your mailbox"; beta.100'de
            // listede "$" düşüyordu).
            if (token[0] == ButtonIcons.Marker || (keepIdentifiers &&
                (GamePhoneText.ContainsIdentifier(token) || GamePhoneText.IsWrittenChatWord(token)
                 || (token.Length == 1 && char.GetUnicodeCategory(token[0]) == System.Globalization.UnicodeCategory.CurrencySymbol))))
            {
                kept.Add(token);
                continue;
            }
            var (lead, core, trail) = Split(token);
            // Konuşmanın başında kesmeyle okunan "'II" "I'll"dır (IsMisreadIll).
            if (trail.Length == 0 && IsMisreadIll(lead, core) && index + 1 < tokens.Length
                && char.IsLower(tokens[index + 1].FirstOrDefault(char.IsLetter))
                && (kept.Count == 0 || ":.?!…".Contains(kept[^1][^1])))
            {
                kept.Add(lead[..^1] + "I'll");
                continue;
            }
            // Tek başına "l" ya da "|" çoğu zaman yanlış okunmuş "I"dır ("l don't know", "|'ll go"); ardından küçük
            // harfle başlayan sözcük yoksa ve token ?/! ile bitmiyorsa altyazı kutusunun kenarı olabilir.
            if (MisreadI(core) is { } pronoun)
            {
                var next = index + 1 < tokens.Length ? tokens[index + 1].FirstOrDefault(char.IsLetter) : '\0';
                var endsQuestionOrExclamation = trail.IndexOfAny(['?', '!']) >= 0;
                if (pronoun != "I" || char.IsLower(next) || endsQuestionOrExclamation) kept.Add(lead + pronoun + trail);
                continue;
            }
            // Yalnız "?!", ".", "," gibi işaretlerden oluşan parça: satır başında ya da cümle bittikten sonra yazı
            // tanımanın uydurmasıdır ("?! Where", "car. ?!"); sözcükten ayrı düşmüşse sözcüğe yapışır ("going ?!").
            if (core.Length == 0 && IsStrayPunctuation(token))
            {
                if (kept.Count > 0 && !".?!…,;:".Contains(kept[^1][^1])) kept[^1] += token;
                continue;
            }
            // Harfsiz, rakamsız ve yalnız simgeden oluşan parça ("_", "~", "=") yazı tanımanın uydurmasıdır: renkli
            // sözcüğün açık zeminde kaybolan harfleri "_" okunuyordu ("Get in the _ eedboat", GitHub #854, GTA 6).
            if (IsSymbolOnly(core))
            {
                if (trail.Length > 0 && kept.Count > 0) kept[^1] += trail;
                continue;
            }
            if (CleanCore(core) is { } fixedCore)
                kept.Add(lead + fixedCore + trail);
            else if (trail.Length > 0 && kept.Count > 0)
                // Atılan çöpün ardındaki noktalama cümleye aittir ("ou$3e," → virgül kalır).
                kept[^1] += trail;
        }
        // Altyazının yanındaki göstergenin sayısı satırın başına yapışıyor ("9? We'll lose", "100. Mac and John").
        // Mesafe işareti de öyle ("23m CESARE: Here!"). Tek başına sayı ve ardından büyük harfle başlayan cümle: sayı atılır.
        if (kept.Count >= 3 && LeadingNumber().IsMatch(kept[0]) && char.IsUpper(kept[1][0])) kept.RemoveAt(0);
        var cleaned = string.Join(' ', kept);
        return keepIdentifiers ? cleaned : WithoutLeadingMark(cleaned);
    }

    /// <summary>Satır sonunda yazı tanımanın uydurduğu kapanış imleri (altyazı kutusunun ya da ekran öğesinin kenarı).</summary>
    private const string TrailClosers = ")]}|¦";

    /// <summary>
    /// Cümle bittikten sonra satırın sonunda tek başına kalan kırıntı: "1", "l"; dik çizgilerden oluşan konuşma işareti
    /// okunuşu ("'Ill", "II", "lll"); simgenin okunuşu olan tek küçük harf ("t"). GitHub #1735 g0049 (beta.131, GTA 6):
    /// "Stranger: Fucking pussy! 'Ill" ve "Caden O: Come on, man! Yeah, whoa... t" aynı replik yeniden çevrilip TV'de
    /// kırıntıyla tekrar gösteriliyordu. "I'll" gibi sözcükler dokunulmaz. Mac/iPhone (isTrailingCrumb) ve Android aynı.
    /// </summary>
    internal static bool IsTrailingCrumb(string token)
    {
        if (token is "1" or "l") return true;
        if (token.Length == 1 && GlyphLetters.Contains(token[0])) return true;
        var core = token.TrimStart('\'', '’', '`');
        return core.Length is >= 2 and <= 3 && core.All(c => "Il|1i".Contains(c)) && core.Any(c => c != 'i');
    }

    /// <summary>
    /// Satır sonundaki eşsiz kapanış imi atılır: yazı tanıma altyazının bittiği yerdeki kenarı ")", "]", "|" okuyor
    /// ("You in?)", "Yen!)", "lid?)", "fixes m)", "Sure, if you … it, ]"; #1735 beta.124: TV'de ve geçmişte "Sen de var
    /// mısın?)"). Çevirmen imi olduğu gibi taşıyordu. Yalnız satırda açılışı olmayan kapanış atılır ("(laughs)", "CAPACITY
    /// (FULL)", "[DAVY!]" kalır); cümle bittikten sonra tek başına kalan "1", "l", "|" de ("Mamma. 1") kenarın okunuşudur.
    /// Gülen yüz (":)") ve harfsiz kalan satır dokunulmaz. Açılış okumanın başka satırındaysa ("(Laughs and" / "coughs)")
    /// <paramref name="others"/> onu sayar. Altyazı hattı okumanın satırlarına uygular (Reading.WithoutOcrNoise,
    /// Reading.WithoutLeadingMarks); telefon yazısı (keepIdentifiers) bu kuraldan geçmez. Mac/iPhone
    /// (OcrNoise.withoutTrailingMark) ve Android (OcrNoise.withoutTrailingMark) aynı kuralı uygular.
    /// </summary>
    /// <param name="others">Okumanın öbür satırları (açılış imi orada olabilir).</param>
    public static string WithoutTrailingMark(string line, string others = "")
    {
        var tokens = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).ToList();
        if (tokens.Count < 2) return line;
        var changed = false;
        // Tek başına kapanış imleri (" )", " ]", " |").
        if (tokens[^1].All(c => TrailClosers.Contains(c)))
        {
            tokens.RemoveAt(tokens.Count - 1);
            changed = true;
        }
        // Cümle bittikten sonra tek başına "1", "l", konuşma işaretinin okunuşu ("'Ill", "II") ya da simge harfi ("t").
        else if (".?!…".Contains(tokens[^2][^1]) && IsTrailingCrumb(tokens[^1]))
        {
            tokens.RemoveAt(tokens.Count - 1);
            changed = true;
        }
        var last = tokens[^1];
        while (last.Length > 1 && TrailClosers.Contains(last[^1]) && !":;=".Contains(last[^2]) && Unmatched(others + " " + string.Join(' ', tokens), last[^1]))
        {
            last = last[..^1];
            tokens[^1] = last;
            changed = true;
        }
        // Satır ortasında sözcüğe yapışık, kapanışı olmayan açılış ("so you can be (together."; #1735 g1219, Windows beta.127
        // GTA 6): yazı tanımanın uydurmasıdır, çeviride Türkçenin ortasında "(" kalıyordu. Yalnız küçük harfle süren sözcüğe
        // yapışık ve satırda (ya da okumanın öbür satırlarında) kapanışı yoksa atılır; "(I mean)", "(laughs)" kalır.
        for (var index = 1; index < tokens.Count; index++)
        {
            var token = tokens[index];
            if (token.Length < 3 || token[0] is not ('(' or '[') || !char.IsLetter(token[1]) || !char.IsLower(token[1])) continue;
            var open = token[0];
            var close = open == '(' ? ')' : ']';
            var text = others + " " + string.Join(' ', tokens);
            if (text.Count(c => c == open) <= text.Count(c => c == close)) continue;
            tokens[index] = token[1..];
            changed = true;
        }
        if (!changed || !string.Concat(tokens).Any(char.IsLetter)) return line;
        return string.Join(' ', tokens);
    }

    /// <summary>Satırdaki kapanış imi açılışından çok mu ("|" ve "¦" hep eşsizdir).</summary>
    private static bool Unmatched(string text, char closer)
    {
        var opener = closer switch { ')' => '(', ']' => '[', '}' => '{', _ => '\0' };
        return opener == '\0' || text.Count(c => c == closer) > text.Count(c => c == opener);
    }

    /// <summary>Konuşma işaretinin okunuşunda geçen dik çizgi benzeri imler ("II", "ll", "|", "1", "!").</summary>
    private const string Strokes = "Il|1i!¦";
    /// <summary>Konuşma işaretinin okunuşuna yapışan noktalama (";I..", ".1", "I'll").</summary>
    private const string MarkPunctuation = ".,;:'’`";
    /// <summary>Madde ve daire imleri.</summary>
    private const string Bullets = "•·●○◦▪■□►▶◆◇";
    /// <summary>
    /// İşaretin okunuşuna yapışan tire, alt çizgi ve çift tırnak (".1-", "1_•", "lil.--", "Ill..\""; #1443 beta.113).
    /// </summary>
    private const string MarkJunk = "-_\"“”–—";
    /// <summary>
    /// Simgenin okunuşu olan tek küçük harf ("e Please text me...", "j Your c", "b Bucke"; #1443 beta.116). Tek başına
    /// sözcük olan harfler ("a", "o", "y", "u") ve "I"nın okunuşları ("i", "l") yok.
    /// </summary>
    private const string GlyphLetters = "bcdefghjkmnpqrstvwxz";

    /// <summary>
    /// Büyük harfle başlayan cümlenin önündeki küçük harfli kırıntı ("10 i Oh shit…", "g icy You'll see…", "o As soon we sign…",
    /// "lar Nah, I don't wanna…", "is And if anything…"; GitHub #1735 g1446, Windows beta.127 GTA 6): renkli konuşan adı ya da
    /// konuşma işareti küçük harf ve rakam parçaları olarak okunuyor, cümleyle birlikte çeviriye gidiyordu. Bir iki parça, her
    /// biri en çok dört küçük harf ya da rakam, noktalamasız, en az biri harf taşır; ardından gelen sözcük cümle başı sözcüğüdür
    /// (<see cref="SentenceOpeners"/>; "Oh", "Yeah", "As", "And", "You'll") ve cümle en az iki sözcük. Ad ve özel ad ("and Mia,
    /// your mamma.", "or Dardan and…", "my God.") ve "I" ("and I said") cümle başı sayılmaz; kırıntıyı yineleyen sözcük ("no
    /// No") dokunulmaz. Atılacak parça sayısı, yoksa 0. Mac/iPhone ve Android (lowercaseCrumbs) aynı.
    /// </summary>
    internal static int LowercaseCrumbs(string[] tokens)
    {
        for (var count = 1; count <= 2 && tokens.Length >= count + 2; count++)
        {
            var crumbs = tokens[..count];
            if (!crumbs.All(t => t.Length is >= 1 and <= 4 && t.All(c => c < 128 && (char.IsLower(c) || char.IsDigit(c))))) return 0;
            var next = tokens[count];
            if (!crumbs.Any(t => t.Any(char.IsLetter)) || !char.IsUpper(next[0])) continue;
            var word = next.ToLowerInvariant().Replace('’', '\'').TrimEnd(',', '.', '!', '?', '…');
            if (!SentenceOpeners.Contains(word) || crumbs.Contains(word)) return 0;
            return count;
        }
        return 0;
    }

    /// <summary>
    /// Cümle başında büyük harfle gelen sık sözcükler (<see cref="LowercaseCrumbs"/>). "I", ad, "it", "the", "this", "that" yok (satır
    /// ortasında da büyük harfle yazılabilir). Mac/iPhone ve Android aynı liste.
    /// </summary>
    internal static readonly HashSet<string> SentenceOpeners =
    [
        "oh", "ah", "uh", "um", "hm", "hmm", "mm", "hey", "yeah", "yes", "yep", "no", "nah", "nope", "well", "okay", "ok",
        "alright", "so", "and", "but", "see", "look", "listen", "maybe", "as", "you", "you're", "you'll", "you've", "we",
        "we're", "we'll", "they", "they're", "what", "why", "how", "where", "who", "when", "come", "c'mon",
        "let's", "please", "wait", "now", "just", "shit", "fuck", "damn", "there", "here", "don't", "can't",
    ];

    /// <summary>
    /// Satır başındaki konuşma işaretinin yazıya dönmüş hali atılır: GTA 6 konuşan kişinin altyazısının soluna çubuk ya da
    /// daire simgesi koyuyor, yazı tanıma onu "II", "ill .1", ";I..", "I'll", "0", "•" okuyordu ("II Let's go."). Bu hali
    /// ayrı çevriliyor, TV'de cümlenin başında "II" görünüyor, aynı replik iki kez çevrilip işaretli ve işaretsiz okunuşu
    /// birbirinin yerine geçiyordu (GitHub #1443). Yalnız satırın başındaki en çok üç parça ve ardından büyük harfle başlayan
    /// cümle (en az bir küçük harfli sözcüğüyle; "II Fast Furious" gibi başlık kalır) varsa atılır. Satır ortasındaki "II"
    /// ("Mafia II") dokunulmaz; tek başına "I" ancak renkli adın okunuşuysa atılır (<see cref="NameMark"/>, #1576); "0"/"O"/"1" ancak cümle noktalamayla bitiyorsa işarettir. Ayrı okunan
    /// işaret parçası cümleye satır birleşince yapışır; altyazı hattı birleşmiş satırda da uygular (Reading.WithoutLeadingMarks).
    /// Mac/iPhone (OcrNoise.withoutLeadingMark) ve Android (OcrNoise.withoutLeadingMark) aynı kuralı uygular.
    /// </summary>
    public static string WithoutLeadingMark(string line)
    {
        if (WithoutPickupNotice(line) is { } spoken) return spoken;
        var tokens = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        // Konuşan adına yapışık açılan parantez ("[Billy: Holy shit."; #1576 beta.121): işaret adın önüne yapışmış.
        if (tokens.Length > 1 && IsBracketedLabel(tokens[0])) return string.Join(' ', [tokens[0][1..], .. tokens[1..]]);
        if (GarbledLabel(tokens) is > 0 and var label) return string.Join(' ', tokens[label..]);
        // Renkli adın yalnız imden ("[:") ya da bir iki harf ve iki imden ("Fl.-") oluşan okunuşu ("[: Fuck everyone else,
        // Lu.", "Fl.- Don't stop 'til Cuba."; #1735 g1747, Windows beta.127 GTA 6): ardından büyük harfle cümle başlıyorsa atılır.
        if (tokens.Length > 1 && IsPunctuatedCrumb(tokens[0]) && StartsCapital(tokens[1]) && tokens[1..].Any(t => t.Any(char.IsLower)))
            return string.Join(' ', tokens[1..]);
        if (LowercaseCrumbs(tokens) is > 0 and var crumbs) return string.Join(' ', tokens[crumbs..]);
        // Konuşan adından sonra iki noktanın kapanan parantezli okunuşu ("Villi: I)' Copy that, L."; #1735 g1219): işaret atılır,
        // ad kalır.
        if (tokens.Length >= 3 && IsBareLabel(tokens[0]) && IsParenMark(tokens[1])
            && tokens[2].TrimStart('"', '\'', '“', '‘') is { Length: > 0 } next && char.IsUpper(next[0]))
            return string.Join(' ', [tokens[0], .. tokens[2..]]);
        // Konuşan adından sonraki işaret ("Lucia: i; So what's up…", "Cop: ( Keep an eye…", "Jason: I. I'm not…"; #1735
        // g1214-1220, Windows beta.131 GTA 6): #1888'den beri Windows'ta renkli ad yeniden okunuyor, işaret satır başında
        // değil adın ardında kalıyor ve çeviriye gidiyordu. Ad kalır, cümleye aynı kural uygulanır.
        if (tokens.Length >= 3 && IsBareLabel(tokens[0]))
        {
            var body = string.Join(' ', tokens[1..]);
            var cleaned = WithoutLeadingMark(body);
            if (cleaned != body && cleaned.Any(char.IsLetter)) return tokens[0] + " " + cleaned;
        }
        var marks = tokens.Length >= 3 && tokens[0] == "I" && tokens[1] == "I" ? 2 : 0;
        var digit = false;
        while (marks < 4 && marks < tokens.Length - 1 && (LeadingMark(tokens[marks]) ?? NameMark(tokens, marks)) is { } kind)
        {
            digit |= kind;
            marks++;
        }
        if (marks == 0) return line;
        // "Yr. Y o, what's up": adın kırıntısından sonraki "Y" küçük harfle süren sözcüğün ("Yo") baş harfidir (#1576).
        if (marks > 1 && tokens[marks - 1] == "Y" && char.IsLower(tokens[marks].FirstOrDefault(char.IsLetter))) marks--;
        var rest = tokens[marks..];
        var first = rest[0];
        // Önceki altyazının süren cümlesinin önündeki ad kırıntısı ("I. it's probably the last one…", "i; has been for
        // nothing.", "L] it's not even…"; #1735 g1029): cümle küçük harfle sürer, yalnız kırıntı atılır.
        // Birden çok işaret parçasından sonra küçük harfle süren cümle ("II ill', • so we'll cross that one first."; #1735 g1245):
        // önceki altyazının süreni, aynı cümle işaretle yeniden çevrilip TV'de tekrar ediyordu. Parçalardan biri madde imi ya da
        // noktalama taşımalı ("Ill be there" gibi tek sözcük kalır); rakam işaretinde uygulanmaz.
        if (marks >= 2 && !digit && rest.Length >= 2 && char.IsLetter(first[0]) && char.IsLower(first[0])
            && tokens[..marks].Any(token => token.Any(c => Bullets.Contains(c) || MarkPunctuation.Contains(c) || MarkJunk.Contains(c))))
            return string.Join(' ', rest);
        if (marks == 1 && rest.Length >= 2 && IsContinuationMark(tokens[0]) && char.IsLetter(first[0]) && char.IsLower(first[0]))
            return string.Join(' ', rest);
        var letter = first.FirstOrDefault(char.IsLetter);
        if (letter == '\0' || !char.IsUpper(letter) || first.TrimStart('"', '\'', '“', '‘', '(', '[', '¿', '¡')[0] != letter) return line;
        var speaker = first.EndsWith(':');
        if (!speaker && !first.Any(char.IsLower) && first.Count(char.IsLetter) > 1) return line;
        if (rest.Length > 1 && !speaker && !rest.Skip(1).Any(word => word.FirstOrDefault(char.IsLetter) is var c && char.IsLower(c))
            && (digit || !HasSentenceBreak(rest))) return line;
        if (digit && !SubtitleStabilizer.EndsSentence(line)) return line;
        return string.Join(' ', rest);
    }

    /// <summary>
    /// Parçalar arasında cümle sonu var mı ("There. That's Mile Zero."; #1735 g1110): başlık ("II Fast Furious") değil,
    /// küçük harfle başlayan sözcüğü olmayan cümlelerdir. Kısaltma ("Mr.", "Dr.") cümle sonu sayılmaz. Mac/iPhone
    /// (hasSentenceBreak) ve Android (hasSentenceBreak) aynı.
    /// </summary>
    internal static bool HasSentenceBreak(string[] tokens)
    {
        for (var index = 0; index < tokens.Length - 1; index++)
        {
            var word = tokens[index].TrimEnd('"', '\'', '”', '’', ')');
            if (word.Length == 0 || !".!?".Contains(word[^1])) continue;
            var stem = new string(word.Where(char.IsLetter).ToArray());
            if (stem.Length < 2 || SentenceAbbreviations.Contains(stem.ToLowerInvariant())) continue;
            var next = tokens[index + 1].TrimStart('"', '\'', '“', '‘');
            if (next.Length > 0 && char.IsUpper(next[0])) return true;
        }
        return false;
    }

    private static readonly HashSet<string> SentenceAbbreviations = ["mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs"];

    /// <summary>
    /// Bozuk okunmuş konuşan adı: satırın başında en çok üç parça, <see cref="GarbledLabelChars"/> karakter, iki noktayla
    /// (ya da harfe yapışık madde imiyle) biten ama geçerli ad olmayan etiket. GTA 6'da aksanlı renkli ad ("Andrés", "Lucia",
    /// "Elonzo") her karede başka okunuyordu: "I .utia: Thank you.", "Aru t-es: He's fun.", "I -Ion zo: Y o, I don't know,
    /// man.", "And' ds: And you guys…", "res: Holy shit.", "At Adréq• I don't know, man!", "( -Irirniinal: 'Ey, yo!"
    /// (GitHub #1735, Windows beta.124). Etiket ad sayılmadığı için cümleyle birlikte motora gidiyor, TV'de çevirinin başında
    /// "I .utia:" gibi harfler görünüyor, aynı replik adlı ve adsız iki kez çevriliyordu. Bozukluk belirtisi: bir parçanın harf
    /// dışı imle başlaması ("-Ion", ".utia:", "("), son parçanın küçük harfle başlayan en çok üç harfli ya da tireli kırıntı
    /// olması ("t-es:", "ds:", "res:"; <see cref="CommonWords"/> değil) ya da harfe yapışık madde imi. Ardından büyük harfle
    /// başlayan, küçük harf taşıyan cümle gelmeli. Etiketin sonundan geçerli bir ad okunuyorsa ("• Jason:", "J Lucia:") ve
    /// parantezli açıklama ("(Sighs):") dokunulmaz; uzun küçük harfli parça ("Kat fill:") ve "Y ago:" da. Dönen değer atılacak
    /// parça sayısı (yoksa 0). Mac/iPhone (OcrNoise.garbledLabel) ve Android (OcrNoise.garbledLabel) aynı kuralı uygular.
    /// </summary>
    internal static int GarbledLabel(string[] tokens)
    {
        // Renkli adın harfleri dik çizgi okunmuşsa ("I III I I a: It's now or never, Jay!"; #1735 g1709, Windows beta.127
        // GTA 6) etiketin önünde çizgi parçaları dizilir; TV'de çevirinin başında "| | |" gibi görünüyordu. Bu dizi etikete
        // sayılır ve etiket bozuktur.
        var strokes = StrokeRun(tokens);
        var limit = Math.Max(3, strokes + 1);
        for (var count = 1; count <= limit && count < tokens.Length; count++)
        {
            var last = tokens[count - 1];
            var bullet = last.Length > 1 && Bullets.Contains(last[^1]) && char.IsLetter(last[^2]);
            var paren = IsParenColon(last);
            if (!bullet && !paren && last[^1] is not (':' or '：')) continue;
            var label = string.Join(' ', tokens[..count]);
            if (label.Length > GarbledLabelChars || !label.Any(char.IsLetter)) return 0;
            // İki noktası kapanan parantez ve kesme okunan ad ("Vimta)' Southwest. Go.", "Villi-I)' Target is below.", "Wii
            // MI-I)' Dinghy... set... go!"; #1735 g1219, Windows beta.127 GTA 6, renkli "Vinny:"): etikette açılış yoksa bozuk
            // addır, atılır. Ardından büyük harfle başlayan, küçük harf taşıyan cümle gelmeli.
            if (paren)
            {
                if (label.Contains('(') || label.Contains('[')) return 0;
                var opening = tokens[count].TrimStart('"', '\'', '“', '‘', '¿', '¡');
                return opening.Length > 0 && char.IsUpper(opening[0]) && tokens[count..].Any(token => token.Any(char.IsLower)) ? count : 0;
            }
            var questioned = tokens[..count].Any(QuestionedLabel);
            // Soru imli kırıntıdan sonra iki harfli "ad" ("R? II:") adın okunuşu değil, işaret kırıntısıdır.
            if (!bullet && Enumerable.Range(0, count).Any(start => SpeakerPrefix.NameOnly(string.Join(' ', tokens[start..count])) is { } name
                    && !(questioned && name.Count(char.IsLetter) <= 2))) return 0;
            if (label[0] == '(' && label.TrimEnd(':', '：').EndsWith(')')) return 0;
            var core = last[..^1];
            var garbled = bullet || questioned || (count >= 3 && strokes >= count - 1)
                          || tokens[..count].Any(token => !char.IsLetter(token[0]))
                          || (core.Length > 0 && char.IsLower(core[0]) && (core.Count(char.IsLetter) <= 3 || core.Contains('-'))
                              && !CommonWords.Contains(core.ToLowerInvariant()));
            if (!garbled) return 0;
            var first = tokens[count].TrimStart('"', '\'', '“', '‘', '¿', '¡');
            // Soru imli etiketten sonra cümle küçük harfle de sürebilir ("R? II: there is literally…"; #1735 g1212).
            if (first.Length == 0 || !(char.IsUpper(first[0]) || questioned && char.IsLower(first[0]) && count + 1 < tokens.Length)
                || !tokens[count..].Any(token => token.Any(char.IsLower))) return 0;
            return count;
        }
        return 0;
    }

    /// <summary>
    /// İmli ad kırıntısı: bir iki harf ve ardından en az iki farklı im ("Fl.-", "I:-"; "Oh...", "Uh--" değil) ya da harfsiz, iki nokta taşıyan im dizisi
    /// ("[:", "(:"). Mac/iPhone (isPunctuatedCrumb) ve Android (isPunctuatedCrumb) aynı.
    /// </summary>
    private static bool IsPunctuatedCrumb(string token)
    {
        const string marks = ".-:;_–—";
        if (token.Length is < 2 or > 5) return false;
        if (!token.Any(char.IsLetterOrDigit))
            return token.Contains(':') && token.All(c => marks.Contains(c) || c is '[' or ']' or '(' or ')');
        var letters = token.TakeWhile(char.IsLetter).Count();
        var tail = token[letters..];
        return letters is 1 or 2 && tail.Length >= 2 && tail.All(c => marks.Contains(c)) && tail.Distinct().Count() >= 2;
    }

    private static bool StartsCapital(string token) =>
        token.TrimStart('"', '\'', '“', '‘', '¿', '¡').FirstOrDefault() is var c && char.IsLetter(c) && char.IsUpper(c);

    /// <summary>
    /// Satır başındaki yalnız dik çizgiden ("I", "III", "l", "|", "1") oluşan parçaların sayısı; en çok beş. Mac/iPhone
    /// (strokeRun) ve Android (strokeRun) aynı.
    /// </summary>
    private static int StrokeRun(string[] tokens)
    {
        var run = 0;
        while (run < 5 && run < tokens.Length && tokens[run].Length is >= 1 and <= 3 && tokens[run].All(c => Strokes.Contains(c))) run++;
        return run;
    }

    /// <summary>
    /// Etiket parçasında soru imi: sözcüğün içinde ("Ra?ul:") ya da en çok iki harfli kırıntının sonunda ("R?"). Adın renkli
    /// harfleri "?" okunuyor ("R? II: there is literally something wrong with you."; GitHub #1735 g1212, Windows beta.126 GTA 6).
    /// Gerçek soru sözcüğü ("What?", "Why?") etiket kırıntısı sayılmaz.
    /// </summary>
    private static bool QuestionedLabel(string token)
    {
        var core = token.TrimEnd(':', '：');
        var mark = core.IndexOf('?');
        if (mark < 0) return false;
        return mark < core.Length - 1 || core.Count(char.IsLetter) <= 2;
    }

    /// <summary>Konuşan adının iki noktası kapanan parantez ve kesme okunmuş sonu ("Vimta)'", "MI-I)'", "I)’"; #1735 g1219).</summary>
    private static bool IsParenColon(string token) =>
        token.Length >= 3 && token[^1] is '\'' or '’' && token[^2] is ')' or ']';

    /// <summary>Addan sonra kalan, iki noktanın kapanan parantezli okunuşu: en çok üç dik çizgi ya da tire ve ")'" ("I)'", "I-I)'").</summary>
    private static bool IsParenMark(string token)
    {
        if (!IsParenColon(token)) return false;
        var core = token[..^2];
        return core.Length is >= 1 and <= 3 && core.All(c => Strokes.Contains(c) || MarkJunk.Contains(c)) && core.Any(c => Strokes.Contains(c));
    }

    /// <summary>Bozuk ad etiketinin en çok uzunluğu (<see cref="GarbledLabel"/>).</summary>
    internal const int GarbledLabelChars = 16;

    /// <summary>
    /// Ad kırıntısı sayılmayan sık sözcükler: küçük harfli kısa etiket ("how: …", "Y ago: …"; <see cref="GarbledLabel"/>) ve
    /// iki noktası okunmamış ad (SubtitlePipeline.IsPrefixedReread) için. Mac/iPhone ve Android aynı liste.
    /// </summary>
    internal static readonly HashSet<string> CommonWords =
    [
        "ago", "how", "why", "who", "now", "too", "yes", "no", "so", "me", "you", "him", "her", "it", "us", "end", "one",
        "two", "all", "out", "up", "on", "off", "is", "was", "are", "do", "did", "go", "see", "say", "be", "for", "and",
        "but", "or", "the", "a", "an", "to", "of", "in", "at", "by", "as", "if", "its", "not", "yet", "ok", "oh", "hey",
        "man", "day", "way", "yo", "bro", "guy", "boy", "sir", "god", "okay", "yeah", "well", "look", "wait", "come",
        "please", "sorry", "thanks", "hello", "alright", "right", "listen", "just", "also", "still", "maybe", "really",
        "stop", "run", "dude", "buddy", "guys", "damn", "shit", "fuck", "jesus", "christ", "then", "there", "here", "what",
        "this", "that",
    ];

    /// <summary>
    /// Eşya alma bildirimi ("5 Estus Flask", "2 Undead Asylum F2 East Key"): sayı ve büyük harfle başlayan en çok altı
    /// sözcüklük ad, hemen ardından üç noktayla başlayan konuşma cümlesi. Bildirim altyazıyla aynı satırda okununca cümlenin
    /// başına yapışıyordu. Kullanıcı bildirimi (GitHub #1713, Dark Souls Remastered, mobil): "5 Estus Flask..I would hate to
    /// harm you af ter death...So, go now.." diye çevrilip TV'de "5 Estus Şişesi... Ölümden sonra…" görünüyordu. Yalnız
    /// ardından üç nokta ve büyük harfle süren, küçük harf taşıyan en az üç sözcüklük cümle varsa bildirim atılır; cümle
    /// olduğu gibi kalır. Tek başına okunan bildirim ("5 Estus Flask") dokunulmaz.
    /// </summary>
    [GeneratedRegex(@"^\d{1,3}\s+\p{Lu}[\p{L}\p{N}'’\-]*(?:\s+(?:of|the|\p{Lu}[\p{L}\p{N}'’\-]*)){0,5}\s*(?=(?:\.{2,}|…)\s*[""'“]?\p{Lu})")]
    private static partial Regex PickupNotice();

    /// <summary>
    /// Satır başındaki eşya alma bildirimi atılmış konuşma (<see cref="PickupNotice"/>); bildirim yoksa null. Mac/iPhone
    /// (OcrNoise.withoutPickupNotice) ve Android (OcrNoise.withoutPickupNotice) aynı.
    /// </summary>
    internal static string? WithoutPickupNotice(string line)
    {
        if (line.Length == 0 || line[0] is < '0' or > '9') return null;
        var match = PickupNotice().Match(line);
        if (!match.Success) return null;
        var rest = line[(match.Index + match.Length)..];
        if (rest.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length < 3 || !rest.Any(char.IsLower)) return null;
        return rest;
    }

    /// <summary>Parça konuşma işaretinin okunuşu mu: null değil; true ise rakam ya da daire ("0", "O", "1").</summary>
    private static bool? LeadingMark(string token)
    {
        if (token.All(c => Bullets.Contains(c))) return false;
        if (token is "0" or "O") return true;
        if (token.Length == 1 && GlyphLetters.Contains(token[0])) return false;
        var strokes = new string(token.Where(c => !MarkPunctuation.Contains(c) && !Bullets.Contains(c) && !MarkJunk.Contains(c)).ToArray());
        if (strokes.Length is 0 or > 3 || !strokes.All(c => Strokes.Contains(c))) return null;
        // Tek başına "I" zamirdir; önünde noktalama varsa (";I..") işarettir. Tırnakla başlayan "I" (alıntı) ve tireyle
        // kekeleyen "I-I" zamirdir.
        if (strokes == "I" && (token[0] is 'I' or '"' or '“')) return null;
        if (IsStutter(token)) return null;
        // Tire, alt çizgi, tırnak ya da madde imi yapışmış "1" sayı değil işarettir (".1-", "1_•"): cümle sonu aranmaz.
        var junk = token.Any(c => Bullets.Contains(c) || MarkJunk.Contains(c));
        return !junk && strokes.All(c => c is '1');
    }

    /// <summary>Tireyle kekeleyen zamir ("I-I", "I-I-I,"); "II-I" kekeleme değil işarettir (#1576).</summary>
    private static bool IsStutter(string token)
    {
        var core = token.TrimEnd('.', ',', ';', ':', '!', '?');
        if (core.Length < 3 || core.Length % 2 == 0) return false;
        for (var i = 0; i < core.Length; i++)
            if (i % 2 == 0 ? core[i] != 'I' : core[i] is not ('-' or '–' or '—')) return false;
        return true;
    }

    /// <summary>
    /// Satır başında kendi başına işaret olan kırıntı: tek açılan parantez ("( Niggas..."), noktalamalı simge harfi ("h:",
    /// "f.", "h'", "N'"), tek kapanan parantez ya da kesme (") What the hell", "' Eat my…"), açılan parantezli çizgi
    /// ("(III"), renkli adın "Y" okunuşu ("Y", "(Y.", "yr", <see cref="IsNameRemnant"/>) ya da başka bir işaretten sonra
    /// gelen tire ("I - We can..."). En çok dört parça atılır ("k' ) N' v You a bitch…", #1576 beta.121).
    /// </summary>
    private static bool IsLooseMark(string token, bool afterMark)
    {
        if (token is "(" or "[" or ")" or "]" or "'" or "’") return true;
        if (afterMark && token.Length > 0 && token.All(c => c is '-' or '–' or '—')) return true;
        if (IsNameRemnant(token, afterMark)) return true;
        // Açılan parantezli çizgi ("(III There's…", "[i Little digging…"; #1735 beta.124; tek çizgide zamir "(I" değil) ve kesmeli büyük simge harfi ("N'"; #1576 beta.121).
        if (token.Length is >= 2 and <= 4 && token[0] is '(' or '[' && token.Skip(1).All(c => Strokes.Contains(c))
            && token != "(I" && token != "[I") return true;
        if (token.Length == 2 && GlyphLetters.Contains(char.ToLowerInvariant(token[0])) && token[1] is '\'' or '’') return true;
        if (token.Length < 2 || !GlyphLetters.Contains(token[0])) return false;
        return token.Skip(1).All(c => ".,;:'’".Contains(c));
    }

    /// <summary>Büyük harfle başlayıp iki noktayla biten tek sözcüklü ad ("Lucia:", "Bae-Luxe:").</summary>
    private static bool IsBareLabel(string token) =>
        token.Length >= 3 && token[^1] == ':' && char.IsUpper(token[0])
        && token[1..^1].All(c => char.IsLetter(c) || c is '\'' or '’' or '.' or '-') && token[1..^1].Any(char.IsLower);

    /// <summary>Açılan parantez yapışmış konuşan adı ("[Billy:", "(Lucia:"); kapanan parantez yok.</summary>
    private static bool IsBracketedLabel(string token) => token.Length >= 4 && token[0] is '[' or '(' && IsBareLabel(token[1..]);

    /// <summary>
    /// Renkli konuşan adının (Roxy, Bae-Luxe…) "Y", "Y.", "(Y.", "yr", "Yr." okunuşu (#1576 beta.121, GTA 6: "Y Stupid-ass
    /// nigga.", "yr Stupid-ass nigga.", "(Y. He gonna have to…", "h' y Ay, real-ass…"). Küçük "y" yalnız başka bir işaretten
    /// sonra kırıntıdır ("y" İspanyolcada sözcüktür). Ardından küçük harfle süren okuma ("Y o, I got…", "Y up.", "Y ago:")
    /// adın ya da sözcüğün bölünmüş halidir; WithoutLeadingMark onu büyük harf koşuluyla korur. Mac/iPhone
    /// (OcrNoise.isNameRemnant) ve Android (OcrNoise.isNameRemnant) aynı kuralı uygular.
    /// </summary>
    private static bool IsNameRemnant(string token, bool afterMark)
    {
        var core = token.TrimStart('(').TrimEnd('.', ',', ';', ':', '\'', '’');
        return core is "Y" or "Yr" or "yr" || (afterMark && token == "y");
    }

    /// <summary>
    /// Renkli konuşan adının "I", "I.", "I:", "I.-", "I," okunuşu (#1576 beta.120, GTA 6: "I. How you know...", "I: Yeah,
    /// all the way...", "I - They gotta be tracking it!", "I Them sneakers sold out..."). Ardından (başka işaretler atlanarak)
    /// büyük harfle başlayan ve zamir "I" olmayan sözcük gelirse işarettir; "I," ancak hemen ardından işaret gelirse ("I,
    /// Ili. You see..."; "I, for one" ve "I, Jason" kalır). Kekeleyen "I-I" ve "I - I don't know." dokunulmaz.
    /// Mac/iPhone (OcrNoise.nameMark) ve Android (OcrNoise.nameMark) aynı kuralı uygular.
    /// </summary>
    private static bool? NameMark(string[] tokens, int index)
    {
        var token = tokens[index];
        if (IsLooseMark(token, index > 0)) return false;
        // Noktalamalı tek harf ("I.", "I:", "L]") ardından küçük harfle süren sözcük: adın okunuşu, cümle öncekinden sürüyor.
        if (index == 0 && IsContinuationMark(token) && index + 1 < tokens.Length && char.IsLower(tokens[index + 1][0])) return false;
        // Küçük "i" kırıntısından sonraki en çok iki harfli küçük parça ("i if Maybe... I kill you!"; #1735 g1029, renkli
        // "Mattia:" adının okunuşu): ardından büyük harfle cümle başlatan sık sözcük gelirse o da kırıntıdır.
        if (index == 1 && tokens[0] == "i" && token.Length is 1 or 2 && token.All(c => char.IsLetter(c) && char.IsLower(c))
            && index + 1 < tokens.Length && StartsSentence(tokens[index + 1]) && !IsPronounI(tokens[index + 1])) return false;
        // Konuşan adının önündeki tek büyük simge harfi ("J Lucia: All that,"; #1576 beta.121).
        if (token.Length == 1 && char.IsUpper(token[0]) && GlyphLetters.Contains(char.ToLowerInvariant(token[0]))
            && index + 1 < tokens.Length && IsBareLabel(tokens[index + 1])) return false;
        // Renkli adın "It:" okunuşu ("It: Oh, fuck."; #1677 beta.122, GTA 6): ardından büyük harfle başlayan sözcük
        // gelirse işarettir. Ad sanılınca TV'de cümlenin başında "It:" görünüyordu.
        if (token is "It:" or "lt:")
            return index + 1 < tokens.Length && tokens[index + 1].TrimStart('"', '\'', '“', '‘').FirstOrDefault() is var first
                   && char.IsLetter(first) && char.IsUpper(first) ? false : null;
        // Renkli adın tek büyük harf okunuşu ("G Yeah, good idea.", "L. I mean, we've been…", "F - Yeah, I know.",
        // "D, I got Maleek settled."; #1735 beta.127, GTA 6): ardından (tire atlanarak) büyük harfle başlayan sık sözcük ya da
        // zamir gelirse işarettir. Ad ("J Lucia was here.", "J. Edgar") ve başlık kalır; TV'de cümlenin başında harf görünüyordu.
        if (IsLetterMark(token))
        {
            var after = index + 1;
            while (after < tokens.Length && IsLooseMark(tokens[after], true)) after++;
            return after < tokens.Length && StartsSentence(tokens[after]) ? false : null;
        }
        // Açılan parantezli "I" ("[I Whole world is just full…"; #1735 beta.125, GTA 6): satırda kapanışı yoksa renkli adın
        // okunuşudur, ardından gelen sözcük aynı koşulla (büyük harf, zamir değil) bakılır. "(I mean)", "(I Want You) is…"
        // gibi kapanan parantez korunur.
        if (token.Length >= 2 && token[0] is '[' or '(')
        {
            var close = token[0] == '[' ? ']' : ')';
            if (tokens.Any(t => t.Contains(close))) return null;
            token = token[1..];
        }
        if (token[0] != 'I' || !token.Skip(1).All(c => ".,;:-–—".Contains(c))) return null;
        var next = index + 1;
        while (next < tokens.Length && (LeadingMark(tokens[next]) is not null || IsLooseMark(tokens[next], true))) next++;
        if (next >= tokens.Length) return null;
        if (token == "I," && next == index + 1) return null;
        var word = tokens[next];
        // "I: I'm just doing me", "I. I'm gonna try Abe" (#1735 beta.127): tek iki nokta ya da tek noktadan sonra gelen zamir
        // kekeleme değil, adın okunuşunun ardından başlayan cümledir. "I... I'm", "I - I don't know" kalır.
        var named = token is "I:" or "I." && next == index + 1 && (word == "I" || word.StartsWith("I'") || word.StartsWith("I’"));
        if (!named && (word == "I" || new[] { "I'", "I’", "I-", "I–", "I—" }.Any(word.StartsWith))) return null;
        var letter = word.TrimStart('"', '\'', '“', '‘').FirstOrDefault();
        return char.IsLetter(letter) && char.IsUpper(letter) ? false : null;
    }

    /// <summary>
    /// Renkli adın noktalamalı tek harf okunuşu ("I.", "I:", "i;", "L]"): İngilizcede ardından küçük harfle süren sözcük
    /// gelemez. Virgül yok ("I, for one"). Mac/iPhone (isContinuationMark) ve Android (isContinuationMark) aynı.
    /// </summary>
    internal static bool IsContinuationMark(string token) => token.Length == 2 && "IilL".Contains(token[0]) && ".:;]".Contains(token[1]);

    /// <summary>Zamir "I" ve kısaltmaları ("I", "I'm", "I'll").</summary>
    private static bool IsPronounI(string word) => word == "I" || word.StartsWith("I'") || word.StartsWith("I’");

    /// <summary>Renkli adın tek büyük harf okunuşu: "G", "L.", "D,", "W:" (A, I, O, U, Y sözcük ya da başka kuralla ayrı).</summary>
    private static bool IsLetterMark(string token) =>
        token.Length is 1 or 2 && "BCDEFGHJKLMNPQRSTVWXZ".Contains(token[0]) && (token.Length == 1 || token[1] is '.' or ',' or ':' or ';');

    /// <summary>Tek harf işaretinden sonra cümle başlatan sözcük: büyük harfli sık sözcük ya da zamir ("Yeah", "I", "He's", "In").</summary>
    private static bool StartsSentence(string word)
    {
        var core = word.TrimStart('"', '\'', '“', '‘');
        if (core.Length == 0 || !char.IsUpper(core[0])) return false;
        var stem = new string(core.TakeWhile(char.IsLetter).ToArray()).ToLowerInvariant();
        return CommonWords.Contains(stem) || SentencePronouns.Contains(stem);
    }

    private static readonly HashSet<string> SentencePronouns = ["i", "he", "she", "we", "they", "let", "nah", "uh"];

    [GeneratedRegex(@"^\d+(?:m|km|ft|yd)?[.?!:;]?$")]
    private static partial Regex LeadingNumber();

    /// <summary>
    /// Bir okumanın ne kadar sözcük gibi göründüğü: düzgün sözcüklerin harfleri artı, çöp ve karışık büyük-küçük
    /// harfli parçalar ("CESAREiVJütt'h") eksi sayılır. Aynı karenin iki okumasından iyisini seçmek için.
    /// </summary>
    public static int Score(string text)
    {
        var score = 0;
        foreach (var token in text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            var core = Split(token).Core;
            var letters = new string(core.Where(char.IsLetter).ToArray());
            if (letters.Length == 0) continue;
            // Sözcük ortasındaki parantez ("the[lil") de okuma karışıklığıdır.
            var clean = CleanCore(core) == core && NormalCase(core) && core.IndexOfAny(['[', ']', '(', ')']) < 0 && !Vowelless(letters);
            score += clean ? letters.Length : -2 * letters.Length;
        }
        return score;
    }

    /// <summary>
    /// Okuma çöp gibi mi: harflerinin altıda birinden çoğu bozuk sözcüklerde (karışık büyük-küçük harf, simge, ünlüsüz
    /// "Gtt"). Altyazılar geçişte birbirinin üstüne solarken yazı tanıma iki satırı karıştırıp ("Gtt solkolfege.")
    /// noktayla biten bir çöp okuyordu; nokta yüzünden ilk karede çevriliyor, TV'de anlamsız bir cümle beliriyordu (Mac ile aynı).
    /// </summary>
    public static bool LooksGarbled(string text)
    {
        int good = 0, bad = 0;
        foreach (var token in text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            var core = Split(token).Core;
            var letters = new string(core.Where(char.IsLetter).ToArray());
            if (letters.Length == 0) continue;
            var clean = CleanCore(core) == core && NormalCase(core) && core.IndexOfAny(['[', ']', '(', ')']) < 0 && !Vowelless(letters);
            if (clean) good += letters.Length; else bad += letters.Length;
        }
        return bad * 6 > good + bad;
    }

    /// <summary>
    /// Kapanmayan köşeli ya da normal parantezle bölünmüş okuma ("One [Ikan Ipufl", "ne [Ikan Ipufla"): yazı tanıma Türkçe
    /// "Ç"yi "[" ya da "(" okuyor (PS5'in Türkçe menüsü "Öne Çıkan İpuçları"). Satırda karşılığı olmayan, büyük harfle
    /// başlayan sözcüğe yapışık açılış parantezi taşıyan sözcük bozuk sayılır; eşik <see cref="LooksGarbled"/> ile aynıdır
    /// (harflerin altıda birinden çoğu bozuk sözcüklerde). Kapanan parantez ("[Laughs] Come here.") etkilenmez. Yalnız
    /// çevirmene gidecek kararlı satırda kullanılır (Mac: OcrNoise.looksBracketGarbled, Android: looksBracketGarbled).
    /// </summary>
    public static bool LooksBracketGarbled(string text)
    {
        var trimmed = text.Trim();
        int good = 0, bad = 0;
        var bracketed = false;
        foreach (var token in trimmed.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            var core = Split(token).Core;
            var letters = new string(core.Where(char.IsLetter).ToArray());
            if (letters.Length == 0) continue;
            var open = token.Length > 1 && (token[0] == '[' || token[0] == '(') && char.IsLetter(token[1]) && char.IsUpper(token[1])
                && !trimmed.Contains(token[0] == '[' ? ']' : ')');
            if (open) bracketed = true;
            var clean = !open && CleanCore(core) == core && NormalCase(core) && core.IndexOfAny(['[', ']', '(', ')']) < 0 && !Vowelless(letters);
            if (clean) good += letters.Length; else bad += letters.Length;
        }
        return bracketed && bad * 6 > good + bad;
    }

    /// <summary>Parça yalnız simgelerden mi oluşuyor (harf ve rakam yok, en az bir <see cref="Symbols"/> imi).</summary>
    private static bool IsSymbolOnly(string core) =>
        core.Length > 0 && !core.Any(c => char.IsLetter(c) || char.IsNumber(c)) && core.Any(c => Symbols.Contains(c));

    /// <summary>
    /// Satır bir okuma kırıntısı mı: altyazı ya da görev değil, ekrandaki küçük bir göstergenin ya da solan satırın yazı
    /// tanımadan kalan parçası ("one ready.", "ar.", "kulak"). En çok üç sözcüklü ve küçük harfle (ya da harf dışı bir
    /// imle) başlayan, ya da hiç gerçek sözcük (en az iki harfli, ünlü taşıyan) taşımayan, ya da çöp gibi okunan satır.
    /// Büyük harfle başlayan kısa konuşma ("Go!", "Okay.") kırıntı değildir. Kırıntı yanındaki uzun konuşmayı "eski"
    /// gösterip altyazıdan attırmaz, görev satırı da sayılmaz (<see cref="StickyRows"/>, <see cref="MissionLine"/>; GitHub
    /// #854, #882). Mac/iPhone (OcrNoise.isCrumb) ve Android (OcrNoise.isCrumb) aynı kuralı uygular.
    /// </summary>
    public static bool IsCrumb(string text)
    {
        var trimmed = text.Trim();
        if (trimmed.Length == 0) return true;
        if (LooksGarbled(trimmed)) return true;
        var words = trimmed.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Where(w => w.Any(char.IsLetter)).ToList();
        if (words.Count > 3) return false;
        var first = trimmed.FirstOrDefault(c => char.IsLetter(c) || char.IsNumber(c));
        if (first != '\0' && !(char.IsLetter(first) && char.IsUpper(first))) return true;
        return !words.Any(word =>
        {
            var letters = new string(word.Where(char.IsLetter).ToArray()).ToLowerInvariant();
            return letters.Length >= 2 && letters.IndexOfAny("aeiouyäöüıàáâèéêìíîòóôùúû".ToCharArray()) >= 0;
        });
    }

    /// <summary>
    /// Sözcük (harfleri) İngilizcede bir sözcük olamaz: ünlüsüz (<see cref="Vowelless"/>), İngilizcede hiç yan yana
    /// gelmeyen iki harf taşıyor ("ijz": "jz") ya da harf-rakam/simge karışık. Yalnız aynı satırın iki okumasından
    /// hangisinin bozuk olduğuna karar verirken kullanılır (<see cref="SubtitleStabilizer"/>); tek başına satır atmaz.
    /// </summary>
    public static bool IsNonWord(string word)
    {
        var core = Split(word).Core;
        var letters = new string(core.Where(char.IsLetter).ToArray());
        if (letters.Length < 2) return false;
        if (CleanCore(core) != core || Vowelless(letters)) return true;
        var lower = letters.ToLowerInvariant();
        for (var i = 0; i + 1 < lower.Length; i++)
            if (ImpossiblePairs.Contains(lower.Substring(i, 2))) return true;
        return false;
    }

    /// <summary>İngilizce sözcüklerde yan yana gelmeyen harf çiftleri (yazı tanımanın "lives" → "Ijz" gibi uydurmalarında çıkar).</summary>
    private static readonly HashSet<string> ImpossiblePairs =
    [
        "bx", "cj", "cv", "cx", "dx", "fq", "fx", "gq", "gx", "hx", "jc", "jf", "jg", "jq", "js", "jv", "jw", "jx", "jz",
        "kq", "kx", "mx", "px", "pz", "qb", "qc", "qd", "qf", "qg", "qh", "qj", "qk", "ql", "qm", "qn", "qp", "qr", "qs",
        "qt", "qv", "qw", "qx", "qy", "qz", "sx", "vb", "vf", "vh", "vj", "vm", "vp", "vq", "vw", "vx", "wx", "xj", "xx",
        "zj", "zq", "zx",
    ];

    /// <summary>Üç ve daha çok harfli, ünlüsüz ve kısaltma olmayan (tümü büyük harf değil) sözcük: İngilizcede olmaz ("Gtt", "rnnk").</summary>
    private static bool Vowelless(string letters) =>
        letters.Length >= 3 && !letters.All(char.IsUpper) && letters.ToLowerInvariant().IndexOfAny("aeiouyäöüıàáâèéêìíîòóôùúû".ToCharArray()) < 0
        && !Interjections.Contains(Collapsed(letters.ToLowerInvariant()));

    /// <summary>Ünlüsüz ama gerçek ünlemler ("Hmm", "Shh", "Brr", "Grr", "Psst", "Pfft", "Mmm", "Zzz", "Tsk"); art arda tekrarlar tek harf sayılır.</summary>
    private static readonly HashSet<string> Interjections = ["hm", "m", "sh", "br", "gr", "pst", "pft", "tsk", "hrm", "z", "pht"];

    private static string Collapsed(string text)
    {
        var result = new System.Text.StringBuilder();
        foreach (var character in text)
            if (result.Length == 0 || result[^1] != character) result.Append(character);
        return result.ToString();
    }

    /// <summary>"word", "WORD", "Word", "McDonald", "don't": büyük harf yalnız başta ya da baştan bir dizi.</summary>
    private static bool NormalCase(string core)
    {
        var letters = core.Where(char.IsLetter).ToArray();
        if (letters.All(char.IsUpper) || letters.Skip(1).All(char.IsLower)) return true;
        // Tek iç büyük harf ("McDonald", "iPhone") olağan; daha fazlası OCR karışıklığıdır.
        return letters.Skip(1).Count(char.IsUpper) == 1 && letters.Count(char.IsLower) >= 2;
    }

    /// <summary>
    /// Kesmeyle başlayan iki ya da üç dik çizgi ("'II", "'ll", "'Il", "’lI", "'III"; #1576 beta.121):
    /// yazı tanıma "I'll"ın baştaki "I"sını kaçırıp kesmeden
    /// sonraki "ll"yi "II" okuyor ("Stranger: 'II bet you did.", GitHub #1443, beta.113 Windows günlüğü). Yalnız konuşmanın
    /// başında (satır başı, konuşan adından ya da cümle sonundan sonra), ardında küçük harfle başlayan sözcük varsa "I'll"
    /// yazılır; kesmesiz "II"/"Il" ("Il est", "Mafia II") ve büyük harfle süren satır (konuşma işareti,
    /// <see cref="WithoutLeadingMark"/>) dokunulmaz. Mac/iPhone (OcrNoise.isMisreadIll) ve Android aynı.
    /// </summary>
    private static bool IsMisreadIll(string lead, string core) =>
        lead.Length > 0 && lead[^1] is '\'' or '’' && core.Length is 2 or 3 && core.All(c => c is 'I' or 'l' or '|');

    /// <summary>"l", "|", "l'm", "|'ll" → "I", "I'm", "I'll" (null: böyle bir okuma değil).</summary>
    private static string? MisreadI(string core)
    {
        if (core.Length == 0 || core[0] is not ('l' or '|')) return null;
        if (core.Length == 1) return "I";
        if (core[1] is not ('\'' or '’') || core[2..] is not ("m" or "ll" or "ve" or "d")) return null;
        return "I" + core[1..];
    }

    /// <summary>Yalnız ? ! . , ; : işaretlerinden oluşan parça; üç nokta ("...") gerçek noktalamadır.</summary>
    private static bool IsStrayPunctuation(string token) =>
        token.Length > 0 && token.All(c => "?!.,;:".Contains(c)) && !(token.Length >= 2 && token.All(c => c == '.'));

    /// <summary>Sözcüğün kendisi; null ise tamamen çöptür.</summary>
    private static string? CleanCore(string core)
    {
        var letters = core.Count(char.IsLetter);
        var digits = core.Count(char.IsNumber);
        var hasSymbol = core.Any(c => Symbols.Contains(c));
        if (letters == 0) return core;  // "24", "$500", "…"
        if (!hasSymbol && digits == 0) return core;
        if (!hasSymbol && IsUsualMix(core)) return core;
        // Gerçek sözcüğe yapışmış çöp: baştaki en az 3 harf korunur ("waters2aljd" → "waters").
        var prefix = new string(core.TakeWhile(c => char.IsLetter(c) || c is '\'' or '’' or '-').ToArray());
        return prefix.Count(char.IsLetter) >= 3 ? prefix : null;
    }

    /// <summary>"PS5", "R2", "MK2", "2nd", "100m", "4K", "60fps", "x2", "1980s", "R2-D2": olağan harf-rakam karışımları.</summary>
    private static bool IsUsualMix(string core) =>
        core.Split('-').All(part => !part.Any(char.IsNumber) || Usual().IsMatch(part));

    [GeneratedRegex(@"^(?:[A-Za-z]{1,4}\d{1,4}|\d+(?:st|nd|rd|th|s|k|K|m|km|kg|cm|mm|p|x|fps|hp|HP|XP|xp|v|V|D|d)|[xX]\d{1,3}|\d+[.,]\d+[A-Za-z]{0,3}|\d{1,2}[:.]\d{2}(?:am|pm|AM|PM)?)$")]
    private static partial Regex Usual();

    private static bool IsEdge(char c) =>
        !Symbols.Contains(c) && (char.IsPunctuation(c) || char.IsSymbol(c) || "\"'“”‘’«»()[]".Contains(c));

    private static (string Lead, string Core, string Trail) Split(string token)
    {
        int start = 0, end = token.Length;
        while (start < end && IsEdge(token[start])) start++;
        while (end > start && IsEdge(token[end - 1])) end--;
        return (token[..start], token[start..end], token[end..]);
    }
}
