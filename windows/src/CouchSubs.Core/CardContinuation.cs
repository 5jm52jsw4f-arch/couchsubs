// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// İki altyazı kartına bölünen cümle. GTA 6 uzun cümleyi art arda iki karta bölüyor: "He was a pathetic pussy that
/// couldn't take a bump" / "without shitting his pants.", "Niko: I haven't killed anybody" / "Niko: since 2012." Her kart
/// ayrı çevriliyor, TV'de cümle yarım ("Kimseyi öldürmedim" / "2012'den beri.") görünüyordu (GitHub #1735 g1126, Windows
/// beta.127). Önceki kart cümleyi bitirmeden (nokta, ünlem, soru, üç nokta, tire olmadan) kalktıysa ve hemen ardından gelen
/// kart küçük harfle, bilinen bir İngilizce sözcükle başlıyorsa ikincisi öncekinin devamıdır: iki kart birlikte çevrilir,
/// ikinci kartta cümlenin tamamının Türkçesi görünür. Başka konuşanın kartı (farklı ad) birleşmez. Mac/iPhone
/// (CardContinuation.swift) ve Android (CardContinuation.kt) aynı kuralı uygular; ortak deneme dosyası card-continuation.json.
/// Tek başına anlamlı cümle ("and I met that bachelorette party", "but I know you didn't plan on seeing me.") birleşmez ve
/// zincir büyümez (yalnız hemen önceki kart eklenir): telefon görüşmesinde üç kartın her birinde önceki kartların Türkçesi
/// yeniden gösteriliyordu (GitHub #1735 g1035-1217, Windows beta.129).
/// </summary>
public static class CardContinuation
{
    /// <summary>Önceki kartın ilk gönderilmesinden sonra en çok bu kadar süre içinde gelen kart devam sayılır.</summary>
    public const int WithinMs = 4000;
    /// <summary>Birleşen cümlenin en çok uzunluğu.</summary>
    internal const int MaxChars = 300;

    private static readonly HashSet<string> Connectives = ["and", "but", "so", "or", "then", "because", "cause", "plus", "yet"];
    private static readonly HashSet<string> Openers = ["now", "then", "maybe", "really", "if", "when", "yeah"];
    private static readonly HashSet<string> Subjects = ["i", "you", "he", "she", "it", "we", "they", "there"];
    /// <summary>Yalnız kısaltmayla ("that's", "what's") özne sayılanlar; "that you..." yan cümledir.</summary>
    private static readonly HashSet<string> ContractedSubjects = ["that", "this", "what", "who", "everybody", "everyone", "nobody", "somebody", "someone"];
    private static readonly HashSet<string> Contractions = ["m", "re", "s", "ve", "ll", "d"];

    /// <summary>
    /// <paramref name="source"/> kartı <paramref name="shown"/> kartının süren cümlesiyse önüne eklenecek metin (öncekinin
    /// adsız, tek satır cümlesi); değilse null. <paramref name="shownLead"/>: önceki kartın kendi önüne eklenmiş metin;
    /// <paramref name="source"/> aynı kartın uzamış ya da yeniden okunuşuysa o kullanılır.
    /// </summary>
    public static string? LeadIn(string source, string shown, string? shownLead = null)
    {
        var before = SpeakerPrefix.Parse(shown);
        var after = SpeakerPrefix.Parse(source);
        if (before is not null && after is not null && !string.Equals(before.Name, after.Name, StringComparison.OrdinalIgnoreCase))
            return null;
        var head = Flat(before?.Body ?? shown);
        var tail = Flat(after?.Body ?? source);
        if (head.Length == 0 || tail.Length == 0 || head.Length + tail.Length + 1 > MaxChars) return null;
        var end = head.TrimEnd('"', '\'', '”', '’');
        if (end.Length == 0 || !(char.IsLetterOrDigit(end[^1]) || end[^1] == ',')) return null;
        if (head.EndsWith(",,")) return null;
        if (!char.IsLetter(tail[0]) || !char.IsLower(tail[0])) return null;
        var word = new string(tail.TakeWhile(c => char.IsLetter(c) || c is '\'' or '’').ToArray()).ToLowerInvariant();
        if (word.Length < 2 || !(OcrLetters.KnownWords.Contains(word)
            || OcrLetters.KnownWords.Contains(new string(word.Where(char.IsLetter).ToArray())))) return null;
        // Önceki kartın sonunun yeniden okunuşu devam değildir.
        var a = TextMatch.Normalize(head);
        var b = TextMatch.Normalize(tail);
        if (b.Length == 0) return null;
        // Aynı kart uzadı ya da harf farkıyla yeniden okundu: kendi önüne eklenmez.
        if (b.Contains(a, StringComparison.Ordinal) || TextMatch.IsSimilar(a, b)) return shownLead;
        if (a.Contains(b, StringComparison.Ordinal) || StandsAlone(tail, head) || LooksGarbled(tail)) return null;
        return head;
    }

    /// <summary>
    /// Kart bozuk okunmuş mu: ilk üç parçasından biri tek küçük harf kırıntısı ("a", "i" değil) ya da en az iki tümü büyük
    /// harfli sözcük taşıyor. GitHub #1735 g1211-1220 (Windows beta.131 GTA 6): görev yazısının yarım okunuşu "Go to the"
    /// ardından Lucia'nın "Hoo, wow." repliğinin bozuk okunuşu "in r HOO, WOW" birleşip tek cümle çevriliyordu.
    /// </summary>
    internal static bool LooksGarbled(string tail)
    {
        var parts = tail.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(part => part.Trim(',', '.', '!', '?', ';', ':', '…', '"', '\'')).ToList();
        if (parts.Take(3).Any(part => part.Length == 1 && char.IsLower(part[0]) && part[0] is not ('a' or 'i'))) return true;
        return parts.Count(part => part.Length >= 2 && part.All(char.IsLetter) && part.All(char.IsUpper) && part != "OK") >= 2;
    }

    /// <summary>
    /// Kart kendi öznesiyle başlayan tam cümle mi: bağlaç + özne ("and I met", "but now you've gotta") ya da virgülle biten
    /// karttan sonra özne ("we're gonna have to").
    /// </summary>
    internal static bool StandsAlone(string tail, string head)
    {
        var words = tail.ToLowerInvariant().Replace('’', '\'').Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var index = 0;
        if (Connectives.Contains(words[0]))
        {
            index = 1;
            if (words.Length > 1 && Openers.Contains(words[1].EndsWith(',') ? words[1][..^1] : words[1])) index = 2;
        }
        else if (!head.EndsWith(',')) return false;
        if (words.Length <= index + 1 || !words[index + 1].Any(char.IsLetterOrDigit)) return false;
        if (words[index] == "y'all") return true;
        var parts = words[index].Split('\'', 2);
        if (parts.Length == 1) return Subjects.Contains(parts[0]);
        return (Contractions.Contains(parts[1]) && Subjects.Contains(parts[0]))
            || (parts[1] == "s" && ContractedSubjects.Contains(parts[0]));
    }

    /// <summary>Satırları tek satıra indirilmiş metin.</summary>
    public static string Flat(string text) =>
        string.Join(' ', text.Split('\n', '\r').Select(line => line.Trim()).Where(line => line.Length > 0));
}
