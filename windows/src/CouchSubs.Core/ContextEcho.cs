// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.RegularExpressions;

namespace CouchSubs.Core;

/// <summary>
/// DeepL'e bağlamla giden çok kısa satırın yanıtı bağlamdaki öteki satırın çevirisi mi (GitHub #1735 g1605: oyun
/// başında "Giorgio!" yalnız ad; bağlamda "Yeah, if we're training we should probably try and find the gym." /
/// "He said it was on the other side of the building." / "Meet Giorgio" vardı. DeepL bu kısa satır için bağlamdaki
/// konuşmayı çevirip döndürdü; yanıt önbelleğe yazıldı ve sonraki "Lucia: Giorgio!" ekranda başka bir konuşma olarak
/// göründü). Kaynak en çok 3 sözcükse ve yanıt bundan belirgin uzunsa (en az <c>max(s+3, 2s+1)</c> sözcük ve kaynağın
/// iki katından 8 harf fazla) ya da yalnız addan oluşan kaynağın adı aynen taşıyıp en az iki sözcük ekleyen yanıtı
/// (<see cref="NameEcho"/>) şüphelidir: cümle bağlamsız yeniden istenir, önbellekteki böyle kayıt yok sayılır.
/// Satır başındaki konuşan etiketi ("Lucia: …") ikisinde de sayılmaz. Kurallar ortak deneme dosyasından
/// (core/Tests/CouchSubsCoreTests/Fixtures/context-echo.json); Mac/iPhone (ContextEcho.isSuspect) ve Android aynı.
/// </summary>
public static partial class ContextEcho
{
    /// <summary>Bu kadar sözcükten uzun kaynak denetlenmez: uzun cümlede DeepL bağlamı çevirmiyor.</summary>
    internal const int MaxSourceWords = 3;

    public static bool IsSuspect(string source, string translation)
    {
        var body = LeadingLabel().Replace(source, "", 1);
        var output = LeadingLabel().Replace(translation, "", 1);
        var sourceWords = Words(body);
        if (sourceWords == 0 || sourceWords > MaxSourceWords) return false;
        if (NameEcho(body, output)) return true;
        if (Words(output) < Math.Max(sourceWords + 3, 2 * sourceWords + 1)) return false;
        return Letters(output) >= 2 * Letters(body) + 8;
    }

    /// <summary>
    /// Yalnız addan oluşan satırın ("Giorgio!") yanıtı adı aynen taşıyıp en az iki sözcük ekliyorsa ("Giorgio ile
    /// tanışın"): DeepL bağlamdaki görev yazısını ("Meet Giorgio") çevirip döndürmüştür (GitHub #1735 g1217-1220, Windows
    /// beta.131 GTA 6: 14 Ara'daki bu yanıt önbellekte kalmış, her "Lucia: Giorgio!" satırında "Giorgio ile tanışın"
    /// görünüyordu). Uzunluk eşiği (en az dört sözcük) üç sözcüklük yankıyı yakalamıyordu. Tek sözcüklük, büyük harfle
    /// başlayan kaynak; ad yanıtta ayrı sözcük olarak aynen geçmeli ("Lucia?" → "Lucia mı?" bir sözcük ekler, kalır).
    /// </summary>
    private static bool NameEcho(string body, string output)
    {
        var parts = body.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length != 1) return false;
        var name = parts[0].Trim(EdgeMarks);
        if (name.Length < 2 || !char.IsUpper(name[0]) || !name.All(char.IsLetter)) return false;
        var words = output.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Select(word => word.Trim(EdgeMarks))
            .Where(word => word.Any(char.IsLetterOrDigit)).ToList();
        return words.Count >= 3 && words.Contains(name, StringComparer.Ordinal);
    }

    private static readonly char[] EdgeMarks = ['!', '?', '.', ',', ';', ':', '…', '"', '\'', '“', '”', '‘', '’', '¡', '¿', '-', '(', ')'];

    /// <summary>Harf ya da rakam taşıyan, boşlukla ayrılmış parça sayısı.</summary>
    private static int Words(string text) =>
        text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Count(part => part.Any(char.IsLetterOrDigit));

    private static int Letters(string text) => text.Count(char.IsLetter);

    [GeneratedRegex(@"^\s*\p{L}+[:：]")]
    private static partial Regex LeadingLabel();
}
