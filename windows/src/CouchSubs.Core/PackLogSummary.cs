// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>
/// Günlüğün paket özeti (CS-23K2TN: oyun dili Japonca seçiliydi, paketler bu yüzden hiç kullanılmıyordu ama günlükte ne oyun
/// dili ne paketlerin durumu yazıyordu; "oturum başladı" satırı da günlük kırpılınca gitmişti). Paylaşılan günlüğün başlığına
/// (her zaman en üstte) ve "oturum başladı" satırına eklenir:
/// <c>oyun dili: Japonca (ja), paketler: kapalı: oyun dili İngilizce değil, yüklü paket: 36 (gta-6 v19), seçili oyun: yok, paket sınırı: yok</c>.
/// Yüklü paket sayısı, paket sürümleri ve seçili oyun uygulamanın o anki durumundan (<see cref="NoteInstalled"/>,
/// <see cref="NoteVersions"/>, <see cref="NoteGame"/>) okunur. Mac/iPhone (PackLogSummary.swift) ve Android
/// (PackLogSummary.kt) aynı biçim; ortak deneme dosyası pack-log-summary.json.
/// </summary>
public static class PackLogSummary
{
    public enum PackState { On, OffSetting, OffLanguage }

    /// <summary>Sürümü yazılan paket (en çok sorulan).</summary>
    public const string VersionedPack = "gta-6";

    private static readonly Dictionary<string, string> Languages = new()
    {
        ["en"] = "İngilizce", ["ja"] = "Japonca", ["de"] = "Almanca", ["fr"] = "Fransızca", ["es"] = "İspanyolca",
    };

    public static PackState State(bool packsEnabled, string sourceLanguage) =>
        !packsEnabled ? PackState.OffSetting : sourceLanguage == "en" ? PackState.On : PackState.OffLanguage;

    /// <summary>Oyun dilinin Türkçe adı (Ayarlar'daki seçenekler); bilinmeyen dilde null.</summary>
    public static string? LanguageName(string code) => Languages.GetValueOrDefault(code);

    /// <summary>
    /// Oyun dili değişince günlüğe giden satır; aynıysa null (CS-23K2TN: kullanıcı "o ayara dokunmadım" diyordu, günlükte dilin
    /// ne zaman değiştiği görünmüyordu). Mac/iPhone ve Android aynı: <c>ayar: oyun dili İngilizce (en) → Japonca (ja)</c>.
    /// </summary>
    public static string? LanguageChange(string old, string @new)
    {
        if (old == @new) return null;
        static string Named(string code) => LanguageName(code) is { } name ? $"{name} ({code})" : code;
        return $"ayar: oyun dili {Named(old)} → {Named(@new)}";
    }

    /// <summary>Özet satırı. <paramref name="installed"/> null: paketler henüz okunmadı.</summary>
    public static string Line(string sourceLanguage, bool packsEnabled, int? installed, long? gta6Version, string? game, string? limit)
    {
        var language = LanguageName(sourceLanguage) is { } name ? $"{name} ({sourceLanguage})" : sourceLanguage;
        var packs = State(packsEnabled, sourceLanguage) switch
        {
            PackState.On => "açık",
            PackState.OffSetting => "kapalı: ayar",
            _ => "kapalı: oyun dili İngilizce değil",
        };
        var count = installed?.ToString(System.Globalization.CultureInfo.InvariantCulture) ?? "bilinmiyor";
        var version = gta6Version is { } number ? $"{VersionedPack} v{number}" : $"{VersionedPack} sürümü yok";
        return $"oyun dili: {language}, paketler: {packs}, yüklü paket: {count} ({version}), "
            + $"seçili oyun: {NonEmpty(game) ?? "yok"}, paket sınırı: {NonEmpty(limit) ?? "yok"}";
    }

    /// <summary>Paketlerin neden hiç kullanılmadığı ("çeviri kaynakları" özetinde paket 0 iken bir kez yazılır); kullanılıyorsa null.</summary>
    public static string? UnusedReason(string sourceLanguage, bool packsEnabled, int? installed) => State(packsEnabled, sourceLanguage) switch
    {
        PackState.OffSetting => "paketler kullanılmıyor: ayarda kapalı",
        PackState.OffLanguage =>
            $"paketler kullanılmıyor: oyun dili {LanguageName(sourceLanguage) ?? sourceLanguage} (paketler yalnız İngilizce oyunda)",
        _ => installed == 0 ? "paketler kullanılmıyor: yüklü paket yok" : null,
    };

    private static string? NonEmpty(string? text) => string.IsNullOrWhiteSpace(text) ? null : text.Trim();

    // Uygulamanın o anki durumu

    private static readonly object Gate = new();
    private static int? installedCount;
    private static IReadOnlyDictionary<string, long> versions = new Dictionary<string, long>();
    private static string? currentGame;
    private static string? currentLimit;

    /// <summary>Paketler (yeniden) okundu (<see cref="GamePackLibrary"/>).</summary>
    public static void NoteInstalled(int count) { lock (Gate) installedCount = count; }

    /// <summary>Sunucudan inen paketlerin sürümleri (paket kimliği → sürüm; <see cref="PackUpdater"/>).</summary>
    public static void NoteVersions(IReadOnlyDictionary<string, long> installed) { lock (Gate) versions = installed; }

    /// <summary>Oynanan oyun ve elle seçilen oyunun paket sınırı.</summary>
    public static void NoteGame(string? game, string? limit)
    {
        lock (Gate) (currentGame, currentLimit) = (game, limit);
    }

    /// <summary>Ayarlar ve uygulamanın o anki durumuyla özet satırı.</summary>
    public static string Line(string sourceLanguage, bool packsEnabled)
    {
        lock (Gate)
            return Line(sourceLanguage, packsEnabled, installedCount,
                versions.TryGetValue(VersionedPack, out var version) ? version : null, currentGame, currentLimit);
    }

    /// <summary>Ayarlar ve uygulamanın o anki durumuyla <see cref="UnusedReason(string, bool, int?)"/>.</summary>
    public static string? UnusedReason(string sourceLanguage, bool packsEnabled)
    {
        lock (Gate) return UnusedReason(sourceLanguage, packsEnabled, installedCount);
    }
}
