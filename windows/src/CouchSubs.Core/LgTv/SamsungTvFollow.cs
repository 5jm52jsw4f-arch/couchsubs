// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core.LgTv;

/// <summary>
/// Samsung TV'nin adresi değişince altyazı akışına bağlanan TV uygulamasından yeni adresi öğrenme (#1862; Mac/iPhone
/// <c>SamsungTVFollow</c>, Android <c>SamsungTvFollow</c> ile aynı kural; Android TV karşılığı <see cref="AndroidTvFollow"/>).
/// </summary>
/// <remarks>
/// CS-KR3ECF (Android, Samsung Tizen 4.0): modem TV'ye her gün yeni adres veriyordu (.194 → .143 → .157 → … → .172). TV
/// uygulaması her gün yeni adresten bağlandı, "kayıtlı TV'den değil, başka TV'den bağlandı; güncelleme önerilmiyor" yazıldı;
/// ağ aramasıyla yeniden bulma (#1540) bu TV'yi bulamadığı için kayıt eski adreste kaldı, TV uygulaması 3 hafta eski
/// sürümde kaldı. Kural: kayıtlı TV Samsung iken başka adresten TV uygulaması bağlanırsa, kayıtlı adreste kayıtlı TV artık
/// yoksa (8001'de Samsung yanıtı yok ya da başka bir Samsung'un kimliği var) ve bağlanan adres 8001'de Samsung TV olarak
/// tanınırsa kayıt o adrese taşınır. Kimlik (Samsung <c>id</c> ya da <c>wifiMac</c>) iki tarafta da biliniyorsa eşleşmesi
/// gerekir; bilinmiyorsa ağda (kayıtlı adres dışında) başka Samsung TV olmamalıdır. Son dakikalarda kayıtsız iki farklı
/// adresten TV uygulaması bağlandıysa değiştirilmez. TV'deki Host PC IP (#1686) bilgisayarın adresidir, dokunulmaz.
/// </remarks>
public static class SamsungTvFollow
{
    /// <summary>"Samsung TV yeni adreste: eski → yeni (UUID ile)".</summary>
    public static string MovedLine(string oldHost, string newHost, TvMatch how) =>
        $"Samsung TV yeni adreste: {oldHost} → {newHost} ({TvIdentity.Describe(how)})";

    /// <summary>"Samsung TV yeni adreste değil: &lt;neden&gt; (kayıt X, bağlanan Y)" (CS-WPZ6CY: taşıma olmayınca iz yoktu).</summary>
    public static string RefusedLine(SamsungTvRefusal refusal, string saved, string reporter) =>
        $"Samsung TV yeni adreste değil: {refusal.Text} (kayıt {(saved.Length == 0 ? "-" : saved)}, bağlanan {reporter})";

    /// <summary>
    /// Ağa çıkmadan önceki karar. Kayıtlı TV Samsung değilse <see cref="SamsungTvRefusalKind.SavedNotSamsung"/> döner: bu
    /// neden yalnız bağlanan adres 8001'de Samsung olarak yanıt verirse yazılır (LG ya da Android TV'nin uygulaması sessiz).
    /// </summary>
    public static SamsungTvPrecheck Precheck(LgTv? saved, string reporter, IReadOnlySet<string> recentOthers)
    {
        reporter = reporter.Trim();
        if (saved is null || saved.Host.Length == 0 || reporter.Length == 0) return SamsungTvPrecheck.Skip;
        if (SubtitleServer.IsFromSavedTv(reporter, saved.Host)) return SamsungTvPrecheck.Skip;
        if (saved.Brand != TvBrand.Samsung) return SamsungTvPrecheck.Refuse(SamsungTvRefusal.SavedNotSamsung(saved.Brand));
        var others = recentOthers.Where(host => host != reporter).Order(StringComparer.Ordinal).ToList();
        return others.Count == 0 ? SamsungTvPrecheck.Check : SamsungTvPrecheck.Refuse(SamsungTvRefusal.OtherAddresses(others));
    }

    /// <summary>
    /// Ağa çıkmadan önceki ön koşul: kayıtlı TV Samsung, bağlanan adres kayıtlı adres değil ve son dakikalarda kayıtsız başka
    /// bir adresten TV uygulaması bağlanmamış.
    /// </summary>
    public static bool WorthChecking(LgTv? saved, string reporter, IReadOnlySet<string> recentOthers) =>
        Precheck(saved, reporter, recentOthers).Kind == SamsungTvPrecheckKind.Check;

    /// <summary>
    /// Bağlanan adresteki cihaz kayıtlı Samsung TV mi. <paramref name="reporterTv"/>: o adresin 8001 tanıması;
    /// <paramref name="found"/>: ağdaki TV'ler (kimlikle karar verilemezse gerekir; null: aranmadı). Taşınacak kayıt (kayıttaki
    /// ad korunur, kimlik tamamlanır) ve nasıl tanındığı; emin olunamazsa null.
    /// </summary>
    public static (LgTv Tv, TvMatch How)? Verdict(LgTv saved, string reporter, LgTv? reporterTv, IReadOnlyList<LgTv>? found) =>
        Decide(saved, reporter, reporterTv, found).Moved;

    /// <summary><see cref="Verdict"/> ile aynı karar; taşınmazsa nedeniyle.</summary>
    public static SamsungTvOutcome Decide(LgTv saved, string reporter, LgTv? reporterTv, IReadOnlyList<LgTv>? found)
    {
        if (reporterTv is null || reporterTv.Brand != TvBrand.Samsung || reporterTv.Host != reporter)
            return SamsungTvOutcome.Refused(SamsungTvRefusal.ReporterNotSamsung);
        var moved = TvIdentity.Identified(saved with { Host = reporter }, reporterTv);
        if (TvIdentity.SameDevice(saved, reporterTv) is { } same)
        {
            if (!same) return SamsungTvOutcome.Refused(SamsungTvRefusal.IdentityMismatch);
            var byUuid = TvIdentity.NormalizedUuid(saved.Uuid) is not null && TvIdentity.NormalizedUuid(reporterTv.Uuid) is not null;
            return SamsungTvOutcome.MovedTo(moved, byUuid ? TvMatch.Uuid : TvMatch.Mac);
        }
        // Kimlikle karar verilemiyor: ağda başka Samsung TV varsa hangisi olduğu bilinemez. Kayıtlı adres sayılmaz: orada kayıtlı
        // TV'nin olmadığı FindAsync içinde denetlendi.
        if (found is null) return SamsungTvOutcome.Refused(SamsungTvRefusal.OtherSamsung("-"));
        if (found.FirstOrDefault(tv => tv.Brand == TvBrand.Samsung && tv.Host != reporter && tv.Host != saved.Host) is { } other)
            return SamsungTvOutcome.Refused(SamsungTvRefusal.OtherSamsung(other.Host));
        return SamsungTvOutcome.MovedTo(moved, TvMatch.OnlyOne);
    }

    /// <summary>Kayıtlı adreste kayıtlı TV hâlâ var mı: orada Samsung yanıt veriyor ve kimliği aynı ya da bilinmiyor.</summary>
    public static bool StillAtSavedAddress(LgTv saved, LgTv? here) =>
        here is not null && here.Brand == TvBrand.Samsung && here.Host == saved.Host && (TvIdentity.SameDevice(saved, here) ?? true);

    /// <summary>
    /// Ağ adımları: kayıtlı adreste kayıtlı TV hâlâ yanıt veriyorsa bir şey yapılmaz; bağlanan adres 8001'de tanınır, kimlik
    /// yetmezse ağ aranır.
    /// </summary>
    public static async Task<(LgTv Tv, TvMatch How)?> FindAsync(LgTv saved, string reporter, Func<string, Task<LgTv?>> identify,
        Func<Task<IReadOnlyList<LgTv>>> search) =>
        (await ExamineAsync(saved, reporter, identify, search)).Moved;

    /// <summary><see cref="FindAsync(LgTv, string, Func{string, Task{LgTv?}}, Func{Task{IReadOnlyList{LgTv}}})"/> ile aynı ağ adımları; taşınmazsa nedeniyle.</summary>
    public static async Task<SamsungTvOutcome> ExamineAsync(LgTv saved, string reporter, Func<string, Task<LgTv?>> identify,
        Func<Task<IReadOnlyList<LgTv>>> search)
    {
        if (StillAtSavedAddress(saved, await identify(saved.Host))) return SamsungTvOutcome.Refused(SamsungTvRefusal.StillAtSaved);
        if (await identify(reporter) is not { Brand: TvBrand.Samsung } reporterTv) return SamsungTvOutcome.Refused(SamsungTvRefusal.ReporterNotSamsung);
        if (TvIdentity.HasIdentity(saved) && TvIdentity.HasIdentity(reporterTv)) return Decide(saved, reporter, reporterTv, null);
        return Decide(saved, reporter, reporterTv, await search());
    }

    /// <summary>Gerçek ağ adımlarıyla <see cref="FindAsync(LgTv, string, Func{string, Task{LgTv?}}, Func{Task{IReadOnlyList{LgTv}}})"/>.</summary>
    public static async Task<(LgTv Tv, TvMatch How)?> FindAsync(LgTv saved, string reporter) => (await ExamineAsync(saved, reporter)).Moved;

    /// <summary>Gerçek ağ adımlarıyla <see cref="ExamineAsync(LgTv, string, Func{string, Task{LgTv?}}, Func{Task{IReadOnlyList{LgTv}}})"/>.</summary>
    public static Task<SamsungTvOutcome> ExamineAsync(LgTv saved, string reporter) =>
        ExamineAsync(saved, reporter, host => SamsungDiscovery.TvAtAsync(host), () => SamsungDiscovery.SearchAsync());

    /// <summary>Kayıtlı TV Samsung değilken bağlanan adres 8001'de Samsung mu (yalnız günlük satırı için).</summary>
    public static async Task<bool> ReporterIsSamsungAsync(string reporter) =>
        await SamsungDiscovery.TvAtAsync(reporter) is { Brand: TvBrand.Samsung };

    /// <summary>Taşınmama satırlarının seyreltilmesi: aynı adres ve aynı neden oturumda (süreç boyunca) bir kez yazılır.</summary>
    public sealed class RefusalLog
    {
        private readonly HashSet<string> written = [];
        private readonly object gate = new();

        /// <summary>Bu adres ve neden için satır daha önce yazılmadıysa true (ve yazılmış sayılır).</summary>
        public bool ShouldWrite(string reporter, SamsungTvRefusal refusal)
        {
            lock (gate) return written.Add($"{reporter.Trim()}|{refusal.Code}");
        }
    }
}

/// <summary>Samsung TV kaydının taşınmama nedeni (Mac/iPhone <c>SamsungTVFollow.Refusal</c>, Android ile aynı kodlar ve metinler).</summary>
public enum SamsungTvRefusalKind
{
    SavedNotSamsung,
    OtherAddresses,
    StillAtSaved,
    ReporterNotSamsung,
    IdentityMismatch,
    OtherSamsung,
    RecordChanged,
}

/// <summary>Taşınmama nedeni ve ayrıntısı (kayıtlı TV'nin markası, öbür adresler, öbür Samsung TV).</summary>
public sealed record SamsungTvRefusal(SamsungTvRefusalKind Kind, TvBrand? Brand = null, string Detail = "")
{
    public static SamsungTvRefusal SavedNotSamsung(TvBrand brand) => new(SamsungTvRefusalKind.SavedNotSamsung, brand);
    public static SamsungTvRefusal OtherAddresses(IEnumerable<string> hosts) => new(SamsungTvRefusalKind.OtherAddresses, Detail: string.Join(", ", hosts));
    public static readonly SamsungTvRefusal StillAtSaved = new(SamsungTvRefusalKind.StillAtSaved);
    public static readonly SamsungTvRefusal ReporterNotSamsung = new(SamsungTvRefusalKind.ReporterNotSamsung);
    public static readonly SamsungTvRefusal IdentityMismatch = new(SamsungTvRefusalKind.IdentityMismatch);
    public static SamsungTvRefusal OtherSamsung(string host) => new(SamsungTvRefusalKind.OtherSamsung, Detail: host);
    public static readonly SamsungTvRefusal RecordChanged = new(SamsungTvRefusalKind.RecordChanged);

    /// <summary>Seyreltme anahtarı ve ortak deneme dosyasındaki kod.</summary>
    public string Code => Kind switch
    {
        SamsungTvRefusalKind.SavedNotSamsung => "savedNotSamsung",
        SamsungTvRefusalKind.OtherAddresses => "otherAddresses",
        SamsungTvRefusalKind.StillAtSaved => "stillAtSaved",
        SamsungTvRefusalKind.ReporterNotSamsung => "reporterNotSamsung",
        SamsungTvRefusalKind.IdentityMismatch => "identityMismatch",
        SamsungTvRefusalKind.OtherSamsung => "otherSamsung",
        _ => "recordChanged",
    };

    public string Text => Kind switch
    {
        SamsungTvRefusalKind.SavedNotSamsung => $"kayıtlı TV Samsung değil ({BrandName(Brand)})",
        SamsungTvRefusalKind.OtherAddresses => $"son dakikalarda başka kayıtsız adresten de TV uygulaması bağlandı ({Detail})",
        SamsungTvRefusalKind.StillAtSaved => "kayıtlı adreste Samsung TV hâlâ yanıt veriyor",
        SamsungTvRefusalKind.ReporterNotSamsung => "bağlanan adres 8001'de Samsung TV olarak yanıt vermedi",
        SamsungTvRefusalKind.IdentityMismatch => "kimlik eşleşmedi (UUID/MAC farklı)",
        SamsungTvRefusalKind.OtherSamsung => $"kimlik yok ve ağda başka Samsung TV var ({Detail})",
        _ => "denetim sürerken kayıtlı TV değişti",
    };

    private static string BrandName(TvBrand? brand) => brand switch
    {
        TvBrand.Lg => "LG",
        TvBrand.AndroidTv => "Android TV",
        _ => "Samsung",
    };
}

/// <summary>Denetimin sonucu: kayıt taşınacak (<see cref="Moved"/>) ya da taşınmayacak (<see cref="Refusal"/>).</summary>
public sealed record SamsungTvOutcome((LgTv Tv, TvMatch How)? Moved, SamsungTvRefusal? Refusal)
{
    public static SamsungTvOutcome MovedTo(LgTv tv, TvMatch how) => new((tv, how), null);
    public static SamsungTvOutcome Refused(SamsungTvRefusal refusal) => new(null, refusal);
}

public enum SamsungTvPrecheckKind { Skip, Check, Refuse }

/// <summary>Ağa çıkmadan önceki karar: bakılmaz, bakılır ya da nedeniyle taşınmaz.</summary>
public sealed record SamsungTvPrecheck(SamsungTvPrecheckKind Kind, SamsungTvRefusal? Refusal = null)
{
    public static readonly SamsungTvPrecheck Skip = new(SamsungTvPrecheckKind.Skip);
    public static readonly SamsungTvPrecheck Check = new(SamsungTvPrecheckKind.Check);
    public static SamsungTvPrecheck Refuse(SamsungTvRefusal refusal) => new(SamsungTvPrecheckKind.Refuse, refusal);
}
