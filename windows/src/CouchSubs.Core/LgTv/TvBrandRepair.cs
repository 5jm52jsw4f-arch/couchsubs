// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core.LgTv;

/// <summary>
/// TV uygulamasının çalıştığı TV sistemi; altyazı akışına (<c>/events</c>) bağlanan isteğin <c>User-Agent</c> başlığından
/// okunur (Mac/iPhone <c>TVAppPlatform</c>, Android <c>TvAppPlatform</c> ile aynı kural). Her TV uygulaması sürümü bu başlığı
/// gönderir: Tizen "(SMART-TV; Linux; Tizen 4.0)", webOS "(Web0S; Linux/SmartTV)", Android TV WebView "(Linux; Android 11; …)".
/// </summary>
public enum TvAppPlatform { Tizen, WebOs, Android }

public static class TvAppPlatforms
{
    private static readonly Dictionary<string, TvAppPlatform?> platforms = [];
    private static readonly object gate = new();

    /// <summary>Başlıktan TV sistemi; tanınmazsa null.</summary>
    public static TvAppPlatform? Of(string? userAgent)
    {
        if (string.IsNullOrEmpty(userAgent)) return null;
        var agent = userAgent.ToLowerInvariant();
        if (agent.Contains("tizen")) return TvAppPlatform.Tizen;
        if (agent.Contains("web0s") || agent.Contains("webos") || agent.Contains("netcast")) return TvAppPlatform.WebOs;
        if (agent.Contains("android")) return TvAppPlatform.Android;
        return null;
    }

    /// <summary>Günlükte görünen ad.</summary>
    public static string Label(TvAppPlatform? platform) => platform switch
    {
        TvAppPlatform.Tizen => "Samsung/Tizen",
        TvAppPlatform.WebOs => "LG/webOS",
        TvAppPlatform.Android => "Android TV",
        _ => "bilinmiyor",
    };

    /// <summary>Ortak deneme dosyasındaki ad ("tizen", "webos", "android").</summary>
    public static string? Code(TvAppPlatform? platform) => platform switch
    {
        TvAppPlatform.Tizen => "tizen",
        TvAppPlatform.WebOs => "webos",
        TvAppPlatform.Android => "android",
        _ => null,
    };

    /// <summary>Bu adresten altyazı akışına bağlanan TV uygulamasının başlığı (sunucu yazar). Tanınmayan başlık eski bilgiyi siler.</summary>
    public static void Record(string host, string? userAgent)
    {
        host = host.Trim();
        if (host.Length == 0) return;
        lock (gate) platforms[host] = Of(userAgent);
    }

    public static TvAppPlatform? PlatformOf(string host)
    {
        lock (gate) return platforms.TryGetValue(host.Trim(), out var platform) ? platform : null;
    }
}

/// <summary>
/// Samsung TV'nin yanlışlıkla Android TV olarak kaydedilmiş kaydını onarma (#1862, CS-3C4DQ9; Mac/iPhone <c>TVBrandRepair</c>,
/// Android <c>TvBrandRepair</c> ile aynı kural).
/// </summary>
/// <remarks>
/// #1868'den önce Android'deki ağ araması Samsung Tizen TV'nin DIAL yanıtını Android TV sayıyordu; eski yanlış kayıtlar kaldı ve
/// <see cref="SamsungTvFollow"/> hiç çalışmadı. Kural: kayıtlı TV Android TV iken başka adresten TV uygulaması bağlanırsa kayıt
/// Samsung'a çevrilir, şunların hepsi tutarsa: bağlanan adres 8001'de Samsung TV; bağlanan TV uygulaması kendini Tizen olarak
/// bildiriyor (<c>User-Agent</c>); son dakikalarda kayıtsız başka adresten TV uygulaması bağlanmamış; kayıtlı adreste Android TV
/// yok (ADB 5555 kapalı ve adres Android TV olarak tanınmıyor); ağda (bağlanan adres dışında) ADB'si açık Android TV yok. Çevrilen kayıt
/// kayıtlı adreste kalır, kimliği silinir; ardından <see cref="SamsungTvFollow"/> kaydı bağlanan adrese taşır.
/// </remarks>
public static class TvBrandRepair
{
    /// <summary>"TV kaydı düzeltildi: Android TV → Samsung (adres X)".</summary>
    public static string RepairedLine(string host) => $"TV kaydı düzeltildi: Android TV → Samsung (adres {host})";

    /// <summary>"TV kaydı düzeltilmedi: &lt;neden&gt; (kayıt X, bağlanan Y)".</summary>
    public static string RefusedLine(TvBrandRepairRefusal refusal, string saved, string reporter) =>
        $"TV kaydı düzeltilmedi: {refusal.Text} (kayıt {(saved.Length == 0 ? "-" : saved)}, bağlanan {reporter})";

    /// <summary>Ağa çıkmadan önce: kayıtlı TV Android TV ve bağlanan adres kayıtlı adres değil.</summary>
    public static bool WorthChecking(LgTv? saved, string reporter)
    {
        reporter = reporter.Trim();
        if (saved is null || saved.Brand != TvBrand.AndroidTv || saved.Host.Length == 0 || reporter.Length == 0) return false;
        return !SubtitleServer.IsFromSavedTv(reporter, saved.Host);
    }

    /// <summary>Samsung'a çevrilmiş kayıt: kayıtlı adreste, ad korunur (varsayılan "Android TV" adı Samsung'un adıyla değişir), kimlik yok.</summary>
    public static LgTv Repaired(LgTv saved, LgTv reporterTv)
    {
        var name = saved.Name is "Android TV" or "" ? (reporterTv.Name.Length == 0 ? "Samsung TV" : reporterTv.Name) : saved.Name;
        return new LgTv(name, saved.Host, TvBrand.Samsung);
    }

    /// <summary>Ağ adımları. <paramref name="recentOthers"/>: son dakikalarda kayıtsız adreslerden bağlananlar.</summary>
    public static async Task<TvBrandRepairOutcome> ExamineAsync(LgTv saved, string reporter, TvAppPlatform? platform,
        IReadOnlySet<string> recentOthers, Func<string, Task<bool>> adbOpen, Func<string, Task<LgTv?>> identify,
        Func<Task<IReadOnlyList<LgTv>>> search)
    {
        reporter = reporter.Trim();
        if (await identify(reporter) is not { Brand: TvBrand.Samsung } reporterTv)
            return TvBrandRepairOutcome.Refused(TvBrandRepairRefusal.ReporterNotSamsung);
        if (platform != TvAppPlatform.Tizen) return TvBrandRepairOutcome.Refused(TvBrandRepairRefusal.NotTizen(platform));
        var others = recentOthers.Where(host => host != reporter).Order(StringComparer.Ordinal).ToList();
        if (others.Count > 0) return TvBrandRepairOutcome.Refused(TvBrandRepairRefusal.OtherAddresses(others));
        if (await adbOpen(saved.Host)) return TvBrandRepairOutcome.Refused(TvBrandRepairRefusal.AndroidTvAtSaved);
        if (await identify(saved.Host) is { Brand: TvBrand.AndroidTv }) return TvBrandRepairOutcome.Refused(TvBrandRepairRefusal.AndroidTvAtSaved);
        // Yalnız ADB'si açık Android TV sayılır: ağdaki Chromecast ve DIAL yanıtı veren başka cihazlar Android TV görünebilir.
        foreach (var other in await search())
            if (other.Brand == TvBrand.AndroidTv && other.Host != reporter && await adbOpen(other.Host))
                return TvBrandRepairOutcome.Refused(TvBrandRepairRefusal.AndroidTvOnNetwork(other.Host));
        return TvBrandRepairOutcome.RepairedTo(Repaired(saved, reporterTv));
    }

    /// <summary>Gerçek ağ adımlarıyla <c>ExamineAsync</c>.</summary>
    public static Task<TvBrandRepairOutcome> ExamineAsync(LgTv saved, string reporter, IReadOnlySet<string> recentOthers) =>
        ExamineAsync(saved, reporter, TvAppPlatforms.PlatformOf(reporter), recentOthers,
            host => DevModeInstaller.IsPortOpenAsync(host, AndroidTvFollow.AdbPort, TimeSpan.FromMilliseconds(1500)),
            async host => await SamsungDiscovery.TvAtAsync(host) ?? await AndroidTvDiscovery.IdentifyAsync(host),
            () => AndroidTvDiscovery.SearchAsync());

    /// <summary>Onarılmama satırlarının seyreltilmesi: aynı adres ve aynı neden oturumda bir kez.</summary>
    public sealed class RefusalLog
    {
        private readonly HashSet<string> written = [];
        private readonly object gate = new();

        public bool ShouldWrite(string reporter, TvBrandRepairRefusal refusal)
        {
            lock (gate) return written.Add($"{reporter.Trim()}|{refusal.Code}");
        }
    }
}

public enum TvBrandRepairRefusalKind
{
    ReporterNotSamsung,
    NotTizen,
    OtherAddresses,
    AndroidTvAtSaved,
    AndroidTvOnNetwork,
    RecordChanged,
}

/// <summary>Onarılmama nedeni (Mac/iPhone <c>TVBrandRepair.Refusal</c>, Android ile aynı kodlar ve metinler).</summary>
public sealed record TvBrandRepairRefusal(TvBrandRepairRefusalKind Kind, TvAppPlatform? Platform = null, string Detail = "")
{
    public static readonly TvBrandRepairRefusal ReporterNotSamsung = new(TvBrandRepairRefusalKind.ReporterNotSamsung);
    public static TvBrandRepairRefusal NotTizen(TvAppPlatform? platform) => new(TvBrandRepairRefusalKind.NotTizen, platform);
    public static TvBrandRepairRefusal OtherAddresses(IEnumerable<string> hosts) => new(TvBrandRepairRefusalKind.OtherAddresses, Detail: string.Join(", ", hosts));
    public static readonly TvBrandRepairRefusal AndroidTvAtSaved = new(TvBrandRepairRefusalKind.AndroidTvAtSaved);
    public static TvBrandRepairRefusal AndroidTvOnNetwork(string host) => new(TvBrandRepairRefusalKind.AndroidTvOnNetwork, Detail: host);
    public static readonly TvBrandRepairRefusal RecordChanged = new(TvBrandRepairRefusalKind.RecordChanged);

    public string Code => Kind switch
    {
        TvBrandRepairRefusalKind.ReporterNotSamsung => "reporterNotSamsung",
        TvBrandRepairRefusalKind.NotTizen => "notTizen",
        TvBrandRepairRefusalKind.OtherAddresses => "otherAddresses",
        TvBrandRepairRefusalKind.AndroidTvAtSaved => "androidTVAtSaved",
        TvBrandRepairRefusalKind.AndroidTvOnNetwork => "androidTVOnNetwork",
        _ => "recordChanged",
    };

    public string Text => Kind switch
    {
        TvBrandRepairRefusalKind.ReporterNotSamsung => "bağlanan adres 8001'de Samsung TV olarak yanıt vermedi",
        TvBrandRepairRefusalKind.NotTizen => $"bağlanan TV uygulaması kendini Samsung/Tizen olarak bildirmedi ({TvAppPlatforms.Label(Platform)})",
        TvBrandRepairRefusalKind.OtherAddresses => $"son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı ({Detail})",
        TvBrandRepairRefusalKind.AndroidTvAtSaved => "kayıtlı adreste Android TV yanıt veriyor",
        TvBrandRepairRefusalKind.AndroidTvOnNetwork => $"ağda Android TV var ({Detail})",
        _ => "denetim sürerken kayıtlı TV değişti",
    };
}

/// <summary>Onarım sonucu: kayıt Samsung'a çevrilecek (<see cref="Repaired"/>) ya da çevrilmeyecek (<see cref="Refusal"/>).</summary>
public sealed record TvBrandRepairOutcome(LgTv? Repaired, TvBrandRepairRefusal? Refusal)
{
    public static TvBrandRepairOutcome RepairedTo(LgTv tv) => new(tv, null);
    public static TvBrandRepairOutcome Refused(TvBrandRepairRefusal refusal) => new(null, refusal);
}
