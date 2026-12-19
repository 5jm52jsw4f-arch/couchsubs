// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// Az önce gösterilen satırın cümle sınırından kesilmiş önü ya da sonu. GTA 6 çatışmalarında altyazı kalabalık ve hareketli
/// sahnenin üstünde durur; yazı tanıma bir iki karede satırın yalnız bir cümlesini okur. Kullanıcı bildirimi (GitHub #1735
/// g1406-1217, Windows beta.129): "Really? We gotta go!" ardından "We gotta go!" ve "Really?", "Don't! Just don't! Why would
/// you kill me! I'm nice!" ardından (araya "They went in there!" girmişken) aynısı ve "Don't!" yeni satır sayılıp TV'de ayrı
/// ayrı yeniden gösteriliyordu; tam satır hemen geri geliyordu. Okuma tek satırdır, konuşan adı taşımaz ve önceki satırın
/// (adı atılmış) cümlelerinin baştan ya da sondan bir kısmıdır ya da cümlelerin aynısıdır; tam satırdaki yerinde durur: önü
/// tam satırın sol kenarında, sonu sağ kenarında (ekranın ortasına göre simetrik kutuda tam satırı kaplar; oyunun ayrı
/// söylediği kısa replik ortalanır, dar kalır). Cümle ortasından kesilen parça ("I swear to God, you kill me!" / "You kill
/// me!"), başa sözcük eklenmiş okuma ve yeri bilinmeyen okuma yenidir. Süre ve bölgenin temizlenmediği şartını hat koyar.
/// Mac/iPhone (SentencePart.isPartReread) ve Android (SentencePart.isPartReread) aynı; örnekler
/// core/Tests/CouchSubsCoreTests/Fixtures/sentence-part.json.
/// </summary>
public static class SentencePart
{
    /// <summary>
    /// Önü ya da sonu, ortalanmış kutuda tam satırın kenarından en çok bu kadar (önceki satırın genişliğine oranla) uzakta
    /// olabilir.
    /// </summary>
    internal const double EdgeShare = 0.1;

    public static bool IsPartReread(string source, TextBox? box, string previous, TextBox? previousBox)
    {
        if (box is not { } own || previousBox is not { } before || source.Contains('\n') || previous.Contains('\n')
            || SpeakerPrefix.Parse(source) is not null || !(own.Top < before.Bottom && before.Top < own.Bottom)) return false;
        var part = TextMatch.Normalize(source);
        if (!part.Any(char.IsLetter)) return false;
        var named = SpeakerPrefix.Parse(previous);
        var sentences = Sentences(named?.Body ?? previous);
        if (sentences.Count == 0) return false;
        var whole = TextMatch.Normalize(string.Join(' ', sentences));
        // Hat kutuyu ekranın ortasına göre simetrik yapar (CenteredOnScreen): ortalanmış satırın yarım okunuşu da tam satırın
        // kutusuna döner, oyunun ayrı söylediği kısa replik dar kalır.
        var mine = own.CenteredOnScreen();
        var full = before.CenteredOnScreen();
        var tol = Math.Max(0.005, (full.Right - full.Left) * EdgeShare);
        var atLeft = Math.Abs(mine.Left - full.Left) <= tol && mine.Right <= full.Right + tol;
        var atRight = Math.Abs(mine.Right - full.Right) <= tol && mine.Left >= full.Left - tol;
        if (part == whole) return named is null || atRight;
        for (var count = 1; count < sentences.Count; count++)
        {
            if (named is null && atLeft && part == TextMatch.Normalize(string.Join(' ', sentences.Take(count)))) return true;
            if (atRight && part == TextMatch.Normalize(string.Join(' ', sentences.Skip(sentences.Count - count)))) return true;
        }
        return false;
    }

    /// <summary>Cümle sonu imiyle (. ! ? …) biten ve ardından boşluk gelen yerlerden bölünmüş cümleler.</summary>
    internal static List<string> Sentences(string text)
    {
        var result = new List<string>();
        var current = new System.Text.StringBuilder();
        for (var i = 0; i < text.Length; i++)
        {
            current.Append(text[i]);
            var next = i + 1 < text.Length ? text[i + 1] : ' ';
            if (".!?…".Contains(text[i]) && char.IsWhiteSpace(next))
            {
                var piece = current.ToString().Trim();
                if (piece.Length > 0) result.Add(piece);
                current.Clear();
            }
        }
        var rest = current.ToString().Trim();
        if (rest.Length > 0) result.Add(rest);
        return result;
    }
}
