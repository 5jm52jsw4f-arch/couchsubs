// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// Ekrandaki altyazının altına sonradan gelen başka konuşanın satırı. GTA 6 aynı anda konuşan iki kişiyi (ya da konuşma ile
/// polis telsizini) alt alta gösterir; üstteki satır virgülle bitince ("Possible suspects spotted leaving Peacock Bay," /
/// "No. But it's not like she has a lot of options."; "Her and Abe were supposed to keep it all anonymous," / "I want every
/// road flooded…") alttaki satır sarma sayılıp üstteki cümleye ekleniyor, TV'de iki kişinin sözü tek cümle olarak
/// görünüyordu (GitHub #1735 g1250/g1317, Windows beta.127). Sarılan satırlar ekrana birlikte gelir; üstteki satır tek başına
/// okunup çevrildikten sonra altına büyük harfle başlayan satır geldiyse bu sarma değil yeni sözdür. Yalnız virgülle biten
/// üst satırda (cümle sonundan sonra SubtitleSegmenter.StartsReply zaten ayırıyor). İki parça ayrı çevrilir, arada satır
/// sonu kalır. Mac/iPhone (LateReply.swift) ve Android (LateReply.kt) aynı kuralı uygular; ortak deneme dosyası late-reply.json.
/// </summary>
public static class LateReply
{
    /// <summary>Üst satırın tek başına gösterilmesinden sonra en çok bu kadar süre içinde gelen satır yeni söz sayılır.</summary>
    public const int WithinMs = 3000;

    /// <summary>
    /// <paramref name="source"/> ekrandaki <paramref name="shown"/> satırlarıyla başlayıp altına büyük harfle başlayan yeni
    /// satır ekliyorsa üstteki satır sayısı; değilse null.
    /// </summary>
    public static int? HeadLines(string source, string shown)
    {
        var upper = Lines(shown);
        var all = Lines(source);
        if (upper.Length == 0 || all.Length <= upper.Length || !all.Take(upper.Length).SequenceEqual(upper)) return null;
        var end = upper[^1].TrimEnd('"', '\'', '”', '’', ')', ']');
        if (!end.EndsWith(',') || end.EndsWith(",,")) return null;
        var next = all[upper.Length].TrimStart('"', '\'', '“', '‘', '¿', '¡');
        if (next.Length == 0 || !char.IsLetter(next[0]) || !char.IsUpper(next[0])) return null;
        return upper.Length;
    }

    /// <summary>Çevrilecek metnin üstteki <paramref name="head"/> satırı ve alttaki yeni söz; satır sayısı yetmiyorsa null.</summary>
    public static (string Head, string Tail)? Parts(string input, int head)
    {
        var all = Lines(input);
        if (head <= 0 || all.Length <= head) return null;
        return (string.Join('\n', all.Take(head)), string.Join('\n', all.Skip(head)));
    }

    /// <summary><paramref name="head"/> verilmişse iki parça ayrı çevrilip satır sonuyla birleşir; değilse metin olduğu gibi çevrilir.</summary>
    public static async Task<string> TranslateAsync(string input, int? head, Func<string, Task<string>> translate)
    {
        if (head is not { } count || Parts(input, count) is not { } parts) return await translate(input);
        var first = await translate(parts.Head);
        var second = await translate(parts.Tail);
        return first + "\n" + second;
    }

    private static string[] Lines(string text) =>
        text.Split('\n').Select(line => line.Trim(' ', '\t', '\r')).Where(line => line.Length > 0).ToArray();
}
