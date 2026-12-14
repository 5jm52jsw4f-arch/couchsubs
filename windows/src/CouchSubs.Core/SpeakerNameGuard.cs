// SPDX-License-Identifier: AGPL-3.0-only

using System.Collections.Concurrent;

namespace CouchSubs.Core;

/// <summary>
/// Konuşan etiketlerinden ("PRICE: …") öğrenilip cümle içinde çeviriden korunan adlar (#287: "Price, get down!" →
/// "Fiyat, yere yat!" olmasın). Mac/iPhone: SpeakerNames (SubtitleSegmenter.swift), Android: SpeakerNameGuard.kt;
/// kurallar ve hariç tutulan sözcükler aynı. Ad, cümlede büyük harfle başlayıp tam sözcük olarak geçince korunur.
/// </summary>
public sealed partial class SpeakerNameGuard
{
    private readonly ConcurrentDictionary<string, byte> _kept = new(StringComparer.Ordinal);

    /// <summary>
    /// Görev ve tür sözcükleri: etikette geçse de ad sayılmaz, cümle içinde korunmaz ("SOLDIER:", "OLD MAN:"). Zamir, ünlem
    /// ve sık sözcükler (<see cref="SpeakerLabels.PlainWords"/>; "It: Oh, fuck." #1677) de ad değildir.
    /// </summary>
    public static readonly IReadOnlySet<string> NotNames = new HashSet<string>(new[]
    {
        "soldier", "soldiers", "guard", "guards", "man", "men", "woman", "women", "boy", "girl", "kid", "child",
        "radio", "pilot", "copilot", "officer", "enemy", "enemies", "narrator", "voice", "announcer", "intercom",
        "speaker", "operator", "driver", "gunner", "sniper", "medic", "civilian", "hostage", "prisoner", "militia",
        "mercenary", "merc", "terrorist", "agent", "commander", "captain", "sergeant", "sgt", "lieutenant", "lt",
        "general", "colonel", "major", "corporal", "private", "admiral", "chief", "doctor", "dr", "mr", "mrs", "ms",
        "sir", "old", "young", "little", "big", "unknown", "stranger", "someone", "everyone", "all", "both", "team",
        "squad", "leader", "hq", "command", "control", "player", "you", "the", "a", "an", "of", "and", "friendly",
        "hostile", "female", "male", "tv", "news", "reporter", "crowd", "villager", "worker", "scientist", "nurse",
        "cop", "police",
    }.Concat(SpeakerLabels.PlainWords), StringComparer.Ordinal);

    /// <summary>Çeviriden korunacak adlar, cümlede beklenen yazılışla ("PRICE" etiketi → "Price").</summary>
    public IReadOnlySet<string> Protected => _kept.Keys.ToHashSet(StringComparer.Ordinal);

    /// <summary>Etiketteki adı öğrenir ("CAPTAIN PRICE" → "Price").</summary>
    public void Learn(string name)
    {
        foreach (var word in Protectable(name)) _kept[word] = 0;
    }

    /// <summary>
    /// Etiketteki addan korunacak sözcükler: en az iki harf, yalnız harf/kesme/tire, görev sözcüğü değil. Tümü büyük
    /// harfli sözcük cümle düzeninde beklenir ("PRICE" → "Price"); küçük harfle başlayan sözcük alınmaz.
    /// </summary>
    public static IReadOnlyList<string> Protectable(string name)
    {
        var result = new List<string>();
        if (IsLanguageNote(name)) return result;
        foreach (var word in name.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            if (word.Count(char.IsLetter) < 2 || !word.All(c => char.IsLetter(c) || c is '\'' or '’' or '-')
                || !char.IsUpper(word[0]) || NotNames.Contains(word.ToLowerInvariant())) continue;
            result.Add(word.Any(char.IsLower) ? word : word[..1] + word[1..].ToLowerInvariant());
        }
        return result;
    }

    /// <summary>
    /// <paramref name="names"/> içinden metinde tam sözcük olarak geçenler, sıralı. <paramref name="exact"/>: yalnız aynı
    /// büyük/küçük harfle.
    /// </summary>
    public static IReadOnlyList<string> Occurring(IEnumerable<string> names, string text, bool exact)
    {
        static bool Boundary(string text, int index) => index < 0 || index >= text.Length || !char.IsLetterOrDigit(text[index]);
        var comparison = exact ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase;
        return names.Where(name =>
        {
            var start = 0;
            while (start <= text.Length - name.Length)
            {
                var index = text.IndexOf(name, start, comparison);
                if (index < 0) return false;
                if (Boundary(text, index - 1) && Boundary(text, index + name.Length)) return true;
                start = index + 1;
            }
            return false;
        }).Order(StringComparer.Ordinal).ToList();
    }

    /// <summary>
    /// beta.122'de bozuk okunan etiketten ("It:") öğrenilip çeviride korunan zamirler; önbellekte o çeviriler kaldı
    /// (<see cref="LeaksKeptWord"/>). "Her" yok: Türkçede "her" sözcüktür.
    /// </summary>
    private static readonly string[] Leakable =
        ["It", "Its", "He", "She", "We", "They", "Him", "His", "Us", "Them", "Me", "My", "Our", "Your", "This", "That", "What", "Who"];

    /// <summary>
    /// Önbellekteki çeviri, beta.122'nin ad sanıp çevirmeden bıraktığı zamiri taşıyor mu: kaynakta ve çeviride aynı
    /// yazılışla tam sözcük olarak geçiyor ("It's fine, flesh wound." → "It iyi, sıyrık."; #1677). Önbellek bu kaydı
    /// yok sayar, satır yeniden çevrilir. Satır başındaki konuşan etiketi ("It: …") sayılmaz; kaynağın öteki sözcüklerinin
    /// yarısı ya da fazlası da çeviride duruyorsa satır çevrilmemiştir (aslıyla kalan ya da yarım çeviri), zamir sızıntısı
    /// değildir. Önbellek anahtarı sözlük izini taşıyabilir; cümle son ayraçtan sonrasıdır. Mac/iPhone
    /// (SpeakerNames.leaksKeptWord) ve Android (SpeakerNameGuard.leaksKeptWord) aynı kuralı uygular.
    /// </summary>
    public static bool LeaksKeptWord(string key, string translation)
    {
        var source = key[(key.LastIndexOf('\u001F') + 1)..];
        static string Unlabeled(string text) => LeadingLabel().Replace(text, "", 1);
        var body = Unlabeled(source);
        var output = Unlabeled(translation);
        if (!Leakable.Any(word => Occurring([word], body, exact: true).Count > 0 && Occurring([word], output, exact: true).Count > 0))
            return false;
        var others = Words().Matches(body).Select(m => m.Value).Where(w => w.Length >= 3)
            .Where(w => !Leakable.Contains(w, StringComparer.OrdinalIgnoreCase)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        var kept = others.Count(w => Occurring([w], output, exact: false).Count > 0);
        return kept * 2 < others.Count || others.Count == 0 && body.Trim() != output.Trim();
    }

    /// <summary>
    /// Dil notu ("In Italian", "In Spanish"; GTA 6'da "Giorgio: In Italian: Wait."): konuşan adı değildir. Adı okunmayan
    /// satırda ("In Italian: Hey guys…") etiket sayılınca not İngilizce kalıyor, "Italian" ad sanılıp sonraki her
    /// "Giorgio: In Italian: …" satırında DeepL'e çevrilmeden gidiyordu (#1735). Mac/iPhone (SpeakerNames.isLanguageNote) ve
    /// Android (SubtitleSegmenter.isLanguageNote) aynı; ortak deneme language-note.json.
    /// </summary>
    public static bool IsLanguageNote(string name) => LanguageNote().IsMatch(name);

    [System.Text.RegularExpressions.GeneratedRegex(@"^\s*[Ii][Nn]\s+\p{L}{3,}\s*$")]
    private static partial System.Text.RegularExpressions.Regex LanguageNote();

    [System.Text.RegularExpressions.GeneratedRegex(@"^\s*\p{L}+[:：]")]
    private static partial System.Text.RegularExpressions.Regex LeadingLabel();

    [System.Text.RegularExpressions.GeneratedRegex(@"\p{L}+")]
    private static partial System.Text.RegularExpressions.Regex Words();
}
