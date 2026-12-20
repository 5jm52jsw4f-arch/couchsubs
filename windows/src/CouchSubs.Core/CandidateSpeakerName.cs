// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// Windows'un yazı tanıması kareyi birkaç hazırlıkla okur (WindowsOcrReader: gölgeli beyaz, yalnız beyaz, ham…) ve pakete
/// ya da sözlüğe en uyan okumayı seçer. Beyaz yazı süzgeçleri renkli konuşan adını (GTA 6'da sarı, mavi, pembe) siler;
/// sözlük puanı adı saymadığı için (<c>WindowsSpellCheck.Score</c>) adlı ham okumayla adsız süzgeçli okuma eşit puan alır ve
/// sıradaki ilk hazırlık, yani adsız okuma kazanıyordu: Windows'un yazı tanımasında altyazıda konuşan adı hiç görünmüyordu
/// (GitHub #1887; gelişmiş yazı tanıma tek okumadır, adı okur). Seçilen okumanın adsız satırı, başka bir hazırlığın aynı
/// cümleyi adıyla okuduğu satırdan adını alır. Yalnız Windows'ta: Mac/iPhone (Vision) ve Android (ML Kit) kareyi tek
/// hazırlıkla okur, renkli adı da okur.
///
/// #1735 g1211-1220 (Windows beta.131): hazırlıklar renkli adı bozuk da okuyabiliyor ("JIA:", "I-I:", "Li Itia:"); ilk bulunan
/// ad alındığı için bozuk adlar TV'ye gidiyor, aynı replik başka adla yeniden çevriliyordu ("Jason: What's up?" ardından
/// "JIA: What's up?"). Artık bütün hazırlıkların okuduğu adlar toplanır, temiz olmayan ad (<see cref="IsPlausibleName"/>)
/// alınmaz, kalanlardan en çok okunan seçilir. Ad yalnız aynı hizadaki satıra eklenir: iki konuşanın tek kutudaki
/// satırlarında birinci konuşanın adı ikinci satıra geçmez.
/// </summary>
public static class CandidateSpeakerName
{
    /// <summary>Cümleler bu benzerlikte aynı sayılır (hazırlıklar bir iki harfi farklı okuyabilir).</summary>
    public const double SameSentence = 0.9;

    /// <summary>
    /// <paramref name="chosen"/>'ın konuşan adı olmayan her satırı için <paramref name="others"/>'ta aynı cümleyi adıyla
    /// okuyan satır aranır ("Andrea: Across the street…" ya da aynı hizada ayrı okunan "Andrea:"); bulunursa ad satıra
    /// eklenir, satırın kutusu adı da kapsar. Değişen satır yoksa <paramref name="chosen"/> aynen döner.
    /// </summary>
    public static Reading Restore(Reading chosen, IEnumerable<Reading> others)
    {
        var candidates = others.Where(other => !ReferenceEquals(other, chosen)).ToList();
        if (chosen.Lines.Count == 0 || candidates.Count == 0) return chosen;
        var changed = false;
        var lines = new List<TextLine>(chosen.Lines.Count);
        foreach (var line in chosen.Lines)
        {
            var named = SpeakerPrefix.Parse(line.Text) is null && SpeakerPrefix.NameOnly(line.Text) is null
                ? Named(line, candidates)
                : null;
            if (named is not null) changed = true;
            lines.Add(named ?? line);
        }
        return changed ? new Reading(lines) : chosen;
    }

    private static TextLine? Named(TextLine line, List<Reading> candidates)
    {
        var body = TextMatch.Normalize(line.Text);
        // Tek sözcüklük satırda ("Hey.") başka bir adlı satıra yanlış eşleşme olasılığı yüksek; en az iki sözcük.
        if (body.Split(' ').Length < 2) return null;
        // Her hazırlığın bu satır için okuduğu ad toplanır; ilk bulunanla yetinilmez (#1735 g1211-1220: bir karede bir
        // hazırlık "Jason:", sonraki karede başka hazırlık "JIA:" okuyunca aynı replik başka adla yeniden çevriliyordu).
        var found = new List<(string Name, TextLine Joined)>();
        foreach (var reading in candidates)
        {
            for (var index = 0; index < reading.Lines.Count; index++)
            {
                var other = reading.Lines[index];
                // 1) Aynı satırda "Ad: cümle".
                if (SpeakerPrefix.Parse(other.Text) is { } split && Same(TextMatch.Normalize(split.Body), body) && SameRow(line.Box, other.Box))
                {
                    found.Add((split.Name, Joined(line, split.Name, other.Box, NameWords(other, split.Name))));
                    break;
                }
                // 2) Ad ayrı satır okunmuş, cümlenin hemen solunda aynı hizada ("Andrea:" | "Across the street…").
                if (SpeakerPrefix.NameOnly(other.Text) is { } name && line.Box is { } box && other.Box is { } nameBox
                    && nameBox.Right <= box.Left + 0.02 && box.Left - nameBox.Right <= 0.05 && SameRow(box, nameBox)
                    && Same(TextMatch.Normalize(Following(reading, index)), body))
                {
                    found.Add((name, Joined(line, name, nameBox, other.Words)));
                    break;
                }
            }
        }
        // Bozuk okunan ad ("JIA", "I-I", "Li Itia" = renkli "Lucia"/"Jason") geri alınmaz: satır adsız kalır, hat onu az önceki
        // adlı repliğin okunuşu sayar. Hazırlıklar farklı ad okuduysa en çok okunan (eşitlikte ilk) seçilir.
        var plausible = found.Where(match => IsPlausibleName(match.Name)).ToList();
        if (plausible.Count == 0) return null;
        return plausible.GroupBy(match => match.Name, StringComparer.Ordinal)
                        .OrderByDescending(group => group.Count())
                        .First().First().Joined;
    }

    /// <summary>
    /// Başka hazırlıktan geri alınacak ad temiz okunmuş mu: en az üç harf; her sözcük büyük harfle başlıyor, harf, kesme ve
    /// tireden başka im yok, tireyle ayrılan parçalar en az iki harf ("I-I" değil); tümü büyük harfli sözcük en az dört
    /// harf ("JIA" değil, "JASON" olur); çok sözcüklü adda her sözcük en az üç harf ("Li Itia" değil); sık sözcük ("They",
    /// "Oh") değil. Seçilen okumanın kendi okuduğu ada dokunulmaz; bu denetim yalnız geri alınan ad için (#1735 g1211-1220,
    /// Windows beta.131: #1887 düzeltmesiyle bozuk adlar da satıra ekleniyordu).
    /// </summary>
    internal static bool IsPlausibleName(string name)
    {
        var words = name.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (words.Length == 0 || name.Count(char.IsLetter) < 3) return false;
        if (SpeakerLabels.PlainWords.Contains(name.ToLowerInvariant())) return false;
        foreach (var word in words)
        {
            if (!char.IsUpper(word[0]) || !word.All(c => char.IsLetter(c) || c is '\'' or '’' or '-')) return false;
            if (word.Split('-').Any(part => part.Count(char.IsLetter) < 2)) return false;
            var letters = word.Count(char.IsLetter);
            if (letters <= 3 && word.Where(char.IsLetter).All(char.IsUpper)) return false;
            if (words.Length > 1 && letters < 3) return false;
        }
        return true;
    }

    /// <summary>Ayrı okunan adın ardındaki cümle (aynı okumada adın sağındaki satır); yoksa boş.</summary>
    private static string Following(Reading reading, int nameIndex)
    {
        var name = reading.Lines[nameIndex];
        return reading.Lines.Where((other, i) => i != nameIndex && other.Box is { } box && name.Box is { } nameBox
                                                && box.Left >= nameBox.Right - 0.02 && SameRow(box, nameBox))
                            .Select(other => other.Text).FirstOrDefault() ?? "";
    }

    private static bool Same(string a, string b) => a == b || TextMatch.IsSimilar(a, b, SameSentence);

    /// <summary>İki kutu aynı satırda mı (dikeyde yarıdan çok örtüşüyor); kutu bilinmiyorsa evet.</summary>
    private static bool SameRow(TextBox? a, TextBox? b)
    {
        if (a is not { } x || b is not { } y) return true;
        var overlap = Math.Min(x.Bottom, y.Bottom) - Math.Max(x.Top, y.Top);
        var shorter = Math.Min(x.Bottom - x.Top, y.Bottom - y.Top);
        return shorter > 0 && overlap >= shorter / 2;
    }

    /// <summary>Adlı satırın sözcüklerinden adı oluşturanlar (ad kaç sözcükse baştan o kadar).</summary>
    private static IReadOnlyList<TextWord>? NameWords(TextLine line, string name)
    {
        var count = name.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;
        return line.Words is { } words && words.Count > count ? [.. words.Take(count)] : null;
    }

    private static TextLine Joined(TextLine line, string name, TextBox? nameBox, IReadOnlyList<TextWord>? nameWords)
    {
        TextBox? box = line.Box is { } own && nameBox is { } other ? own.Union(other) : line.Box ?? nameBox;
        var words = line.Words is { } lineWords && nameWords is { Count: > 0 } ? [.. nameWords, .. lineWords] : line.Words;
        return line with { Text = $"{name}: {line.Text}", Box = box, Words = words };
    }
}
