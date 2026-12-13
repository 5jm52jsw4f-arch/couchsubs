// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// Altyazı satırlarının nereden geldiğinin <see cref="WindowMs"/>'lik özeti (CS-UPX35S: "hazır paket varken çeviri bozuk"
/// bildirimi günlükte tek bakışta görülsün). Pencere dolunca tek satır yazılır:
/// <c>çeviri kaynakları (30 sn): 12 satır; paket 8, önbellek 1, sözlük 0, aslı 1, motor 2 (marian 2); motora giden: "…", "…"</c>.
/// Motora giden ilk <see cref="Samples"/> satırın ilk <see cref="ExcerptLength"/> karakteri yazılır (oyunun metni; kişisel
/// veri yok). İş parçacığı güvenli. Mac/iPhone (TranslationSources.swift) ve Android (TranslationSources.kt) aynı biçim.
/// </summary>
public sealed class TranslationSources(long windowMs = TranslationSources.WindowMs)
{
    public const long WindowMs = 30_000;
    public const int Samples = 3;
    public const int ExcerptLength = 40;
    public const string Pack = "paket";
    public const string Cache = "önbellek";
    public const string Glossary = "sözlük";
    public const string Original = "aslı";
    public const string Engine = "motor";

    /// <summary>Özetteki sıra; motor en sonda, adları ardından ayraç içinde.</summary>
    private static readonly string[] Origins = [Pack, Cache, Glossary, Original, Engine];

    private readonly object gate = new();
    private readonly Dictionary<string, int> counts = [];
    private readonly List<(string Name, int Count)> engines = [];
    private readonly List<string> sent = [];
    private long? start;
    private string? unused;
    private bool unusedNoted;

    /// <summary>
    /// Paketlerin neden kullanılmadığı (<see cref="PackLogSummary"/>); verilirse paket 0 olan ilk özetin sonuna bir kez
    /// eklenir: <c>…; paketler kullanılmıyor: oyun dili Japonca (paketler yalnız İngilizce oyunda)</c> (CS-23K2TN).
    /// </summary>
    public string? PacksUnused
    {
        get { lock (gate) return unused; }
        set
        {
            lock (gate)
            {
                if (value == unused) return;
                unused = value;
                unusedNoted = false;
            }
        }
    }

    /// <summary>Gösterilen bir satır; pencere dolduysa yazılacak özet satırı döner (içinde bu satır da vardır).</summary>
    public string? Record(string origin, string? engine, string source, long now)
    {
        lock (gate)
        {
            var begun = start ??= now;
            counts[origin] = counts.GetValueOrDefault(origin) + 1;
            if (origin == Engine)
            {
                if (engine is not null)
                {
                    var index = engines.FindIndex(item => item.Name == engine);
                    if (index >= 0) engines[index] = (engine, engines[index].Count + 1);
                    else engines.Add((engine, 1));
                }
                if (sent.Count < Samples) sent.Add(Excerpt(source));
            }
            if (now - begun < windowMs) return null;
            var line = Summary((now - begun) / 1000);
            if (counts.GetValueOrDefault(Pack) == 0 && unused is not null && !unusedNoted)
            {
                unusedNoted = true;
                line += "; " + unused;
            }
            counts.Clear();
            engines.Clear();
            sent.Clear();
            start = null;
            return line;
        }
    }

    private string Summary(long seconds)
    {
        var total = counts.Values.Sum();
        var parts = string.Join(", ", Origins.Select(origin => $"{origin} {counts.GetValueOrDefault(origin)}"));
        var named = engines.Count == 0 ? "" : " (" + string.Join(", ", engines.Select(item => $"{item.Name} {item.Count}")) + ")";
        var samples = sent.Count == 0 ? "" : "; motora giden: " + string.Join(", ", sent.Select(text => $"\"{text}\""));
        return $"çeviri kaynakları ({seconds} sn): {total} satır; {parts}{named}{samples}";
    }

    /// <summary>Satırın ilk <see cref="ExcerptLength"/> karakteri (satır sonları boşluk, tırnak kesmeye döner).</summary>
    public static string Excerpt(string source)
    {
        var flat = source.Replace('\n', ' ').Replace('"', '\'').Trim();
        return flat.Length > ExcerptLength ? flat[..ExcerptLength] + "…" : flat;
    }
}
