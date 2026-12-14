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

    /// <summary>
    /// Ağa çıkmadan önceki ön koşul: kayıtlı TV Samsung, bağlanan adres kayıtlı adres değil ve son dakikalarda kayıtsız başka
    /// bir adresten TV uygulaması bağlanmamış.
    /// </summary>
    public static bool WorthChecking(LgTv? saved, string reporter, IReadOnlySet<string> recentOthers)
    {
        reporter = reporter.Trim();
        if (saved is null || saved.Brand != TvBrand.Samsung || saved.Host.Length == 0 || reporter.Length == 0) return false;
        if (SubtitleServer.IsFromSavedTv(reporter, saved.Host)) return false;
        return recentOthers.All(host => host == reporter);
    }

    /// <summary>
    /// Bağlanan adresteki cihaz kayıtlı Samsung TV mi. <paramref name="reporterTv"/>: o adresin 8001 tanıması;
    /// <paramref name="found"/>: ağdaki TV'ler (kimlikle karar verilemezse gerekir; null: aranmadı). Taşınacak kayıt (kayıttaki
    /// ad korunur, kimlik tamamlanır) ve nasıl tanındığı; emin olunamazsa null.
    /// </summary>
    public static (LgTv Tv, TvMatch How)? Verdict(LgTv saved, string reporter, LgTv? reporterTv, IReadOnlyList<LgTv>? found)
    {
        if (reporterTv is null || reporterTv.Brand != TvBrand.Samsung || reporterTv.Host != reporter) return null;
        var moved = TvIdentity.Identified(saved with { Host = reporter }, reporterTv);
        if (TvIdentity.SameDevice(saved, reporterTv) is { } same)
        {
            if (!same) return null;
            var byUuid = TvIdentity.NormalizedUuid(saved.Uuid) is not null && TvIdentity.NormalizedUuid(reporterTv.Uuid) is not null;
            return (moved, byUuid ? TvMatch.Uuid : TvMatch.Mac);
        }
        // Kimlikle karar verilemiyor: ağda başka Samsung TV varsa hangisi olduğu bilinemez. Kayıtlı adres sayılmaz: orada kayıtlı
        // TV'nin olmadığı FindAsync içinde denetlendi.
        if (found is null) return null;
        if (found.Any(tv => tv.Brand == TvBrand.Samsung && tv.Host != reporter && tv.Host != saved.Host)) return null;
        return (moved, TvMatch.OnlyOne);
    }

    /// <summary>Kayıtlı adreste kayıtlı TV hâlâ var mı: orada Samsung yanıt veriyor ve kimliği aynı ya da bilinmiyor.</summary>
    public static bool StillAtSavedAddress(LgTv saved, LgTv? here) =>
        here is not null && here.Brand == TvBrand.Samsung && here.Host == saved.Host && (TvIdentity.SameDevice(saved, here) ?? true);

    /// <summary>
    /// Ağ adımları: kayıtlı adreste kayıtlı TV hâlâ yanıt veriyorsa bir şey yapılmaz; bağlanan adres 8001'de tanınır, kimlik
    /// yetmezse ağ aranır.
    /// </summary>
    public static async Task<(LgTv Tv, TvMatch How)?> FindAsync(LgTv saved, string reporter, Func<string, Task<LgTv?>> identify,
        Func<Task<IReadOnlyList<LgTv>>> search)
    {
        if (StillAtSavedAddress(saved, await identify(saved.Host))) return null;
        if (await identify(reporter) is not { Brand: TvBrand.Samsung } reporterTv) return null;
        if (TvIdentity.HasIdentity(saved) && TvIdentity.HasIdentity(reporterTv)) return Verdict(saved, reporter, reporterTv, null);
        return Verdict(saved, reporter, reporterTv, await search());
    }

    /// <summary>Gerçek ağ adımlarıyla <see cref="FindAsync(LgTv, string, Func{string, Task{LgTv?}}, Func{Task{IReadOnlyList{LgTv}}})"/>.</summary>
    public static Task<(LgTv Tv, TvMatch How)?> FindAsync(LgTv saved, string reporter) =>
        FindAsync(saved, reporter, host => SamsungDiscovery.TvAtAsync(host), () => SamsungDiscovery.SearchAsync());
}
