// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.RegularExpressions;

namespace CouchSubs.Core;

/// <summary>
/// DeepL'e bağlamla giden çok kısa satırın yanıtı bağlamdaki öteki satırın çevirisi mi (GitHub #1735 g1605: oyun
/// başında "Giorgio!" yalnız ad; bağlamda "Yeah, if we're training we should probably try and find the gym." /
/// "He said it was on the other side of the building." / "Meet Giorgio" vardı. DeepL bu kısa satır için bağlamdaki
/// konuşmayı çevirip döndürdü; yanıt önbelleğe yazıldı ve sonraki "Lucia: Giorgio!" ekranda başka bir konuşma olarak
/// göründü). Kaynak en çok 3 sözcükse ve yanıt bundan belirgin uzunsa (en az <c>max(s+3, 2s+1)</c> sözcük ve kaynağın
/// iki katından 8 harf fazla) yanıt şüphelidir: cümle bağlamsız yeniden istenir, önbellekteki böyle kayıt yok sayılır.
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
        if (Words(output) < Math.Max(sourceWords + 3, 2 * sourceWords + 1)) return false;
        return Letters(output) >= 2 * Letters(body) + 8;
    }

    /// <summary>Harf ya da rakam taşıyan, boşlukla ayrılmış parça sayısı.</summary>
    private static int Words(string text) =>
        text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Count(part => part.Any(char.IsLetterOrDigit));

    private static int Letters(string text) => text.Count(char.IsLetter);

    [GeneratedRegex(@"^\s*\p{L}+[:：]")]
    private static partial Regex LeadingLabel();
}
