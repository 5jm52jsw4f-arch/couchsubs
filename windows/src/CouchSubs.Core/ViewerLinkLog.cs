// SPDX-License-Identifier: AGPL-3.0-only

using System.Net;

namespace CouchSubs.Core;

/// <summary>
/// İzleyici (OBS katmanı <c>/obs</c>, ikinci ekran / tarayıcı <c>/view</c>) bağlantılarının günlük satırları (CS-JVARMM).
/// Eskiden yalnız TV bağlantısı günlüğe yazılıyordu; "altyazı OBS'e gitmiyor" bildiriminde OBS'in hiç bağlanıp
/// bağlanmadığı görünmüyordu. Satır türü (<c>obs</c> / <c>viewer</c>), adresin yalnız yerel/uzak olduğu ve bağlantının
/// ne kadar açık kaldığını yazar; adresin kendisi yazılmaz. Aynı türden ve aynı yerden gelen izleyici
/// <see cref="Window"/> içinde yeniden bağlanırsa satır yazılmaz, sayılır; sonraki yazılan bağlanma satırı kaç tanesinin
/// atlandığını söyler (OBS sahneler arasında gezerken kaynağı her seferinde yeniden yükler). Mac/iPhone ve Android ile aynı
/// metin ve kural.
/// </summary>
public sealed class ViewerLinkLog
{
    /// <summary>Aynı izleyicinin bağlanma satırları arasındaki en kısa süre.</summary>
    public static readonly TimeSpan Window = TimeSpan.FromSeconds(60);

    private readonly object gate = new();
    private readonly Dictionary<string, (long At, int Skipped)> last = [];

    /// <summary>Altyazı sunucusu uygulama açılınca açılsın mı: altyazı OBS'e gidiyor ya da bu kurulumda OBS / ikinci ekran daha
    /// önce bağlandı. Yoksa sunucu eskisi gibi ilk "Başlat"ta ya da bir TV işleminde açılır.</summary>
    public static bool StartsServerAtLaunch(bool outputIsObs, bool viewerSeen) => outputIsObs || viewerSeen;

    /// <summary>Sorgudaki <c>viewer</c> değerinden tür: <c>obs</c> ya da <c>viewer</c> (ikinci ekran, tarayıcı).</summary>
    public static string Kind(string? parameter) => parameter == "obs" ? "obs" : "viewer";

    /// <summary>Uzak adres bu cihaz mı (yerel) yoksa ağdaki başka bir cihaz mı (uzak).</summary>
    public static bool IsLocal(IPAddress? address) =>
        address is not null && IPAddress.IsLoopback(address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address);

    private static string Where(bool local) => local ? "yerel" : "uzak";

    /// <summary>
    /// İzleyici bağlandı: yazılacak satır ya da (aynı izleyici <see cref="Window"/> içinde yeniden bağlandıysa) null.
    /// <paramref name="nowMs"/>: tekdüze saat (ms).
    /// </summary>
    public string? Opened(string kind, bool local, long nowMs)
    {
        var key = kind + "|" + Where(local);
        int skipped;
        lock (gate)
        {
            if (last.TryGetValue(key, out var seen) && nowMs - seen.At < (long)Window.TotalMilliseconds)
            {
                last[key] = seen with { Skipped = seen.Skipped + 1 };
                return null;
            }
            skipped = last.TryGetValue(key, out var before) ? before.Skipped : 0;
            last[key] = (nowMs, 0);
        }
        return OpenedLine(kind, local, skipped);
    }

    public static string OpenedLine(string kind, bool local, int skipped) =>
        $"İzleyici bağlandı ({kind}, {Where(local)})"
        + (skipped > 0 ? $"; arada {skipped} yeniden bağlanma yazılmadı" : "");

    /// <summary>Kopma satırı yazılır mı: bağlanma satırı yazıldıysa ya da bağlantı <see cref="Window"/>'dan uzun açık kaldıysa
    /// (seyreltilen hızlı yeniden bağlanmalar sessiz kalır, uzun süren bağlantının kopması görünür).</summary>
    public static bool LogsClose(bool openedLogged, long openSeconds) => openedLogged || openSeconds >= (long)Window.TotalSeconds;

    /// <summary>İzleyici koptu ya da kapatıldı.</summary>
    public static string ClosedLine(string kind, bool local, string why, long openSeconds) =>
        $"İzleyici koptu ({kind}, {Where(local)}, {why}): {Math.Max(openSeconds, 0)} sn açıktı";
}
