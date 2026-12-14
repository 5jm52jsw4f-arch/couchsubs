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
/// </summary>
public static class CardContinuation
{
    /// <summary>Önceki kartın ilk gönderilmesinden sonra en çok bu kadar süre içinde gelen kart devam sayılır.</summary>
    public const int WithinMs = 4000;
    /// <summary>Birleşen cümlenin en çok uzunluğu.</summary>
    internal const int MaxChars = 300;

    /// <summary>
    /// <paramref name="source"/> kartı <paramref name="shown"/> kartının süren cümlesiyse önüne eklenecek metin (öncekinin
    /// adsız, tek satır cümlesi); değilse null.
    /// </summary>
    public static string? LeadIn(string source, string shown)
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
        if (b.Length == 0 || a.Contains(b, StringComparison.Ordinal)) return null;
        return head;
    }

    /// <summary>Kartın birleşmiş cümlesi: önceki kartla birleştiyse adı (varsa) ve iki kartın tek satır cümlesi.</summary>
    public static string CardText(string source, string? leadIn)
    {
        if (leadIn is null) return source;
        var split = SpeakerPrefix.Parse(source);
        var sentence = $"{leadIn} {Flat(split?.Body ?? source)}";
        return split is null ? sentence : $"{split.Name}: {sentence}";
    }

    /// <summary>Satırları tek satıra indirilmiş metin.</summary>
    public static string Flat(string text) =>
        string.Join(' ', text.Split('\n', '\r').Select(line => line.Trim()).Where(line => line.Length > 0));
}
