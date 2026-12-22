// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.TvInstall.Android;

/// <summary>
/// CouchSubs TV Google Play'de herkese açıksa ve TV'de Play Store varsa uygulama APK yerine Play'den kurulur: TV'de Play
/// sayfası açılır, kullanıcı kumandayla Yükle'ye basar. Play'den kurulmuş kopyanın güncellemesi de Play'e bırakılır.
/// Süre dolarsa (kullanıcı basmadı ya da Play'de yeni sürüm henüz yok) APK ile kurulur. Telefondaki
/// couchsubs-android/.../tv/android/AndroidTvInstaller.kt installFromPlay ile aynıdır.
/// </summary>
public sealed partial class AndroidTvInstaller
{
    public const string PlayUrl = "https://play.google.com/store/apps/details?id=" + PackageName;
    private const string PlayStorePackage = "com.android.vending";

    /// <summary>Play yolu: Play sayfası herkese açık mı? Verilmezse (testler) Play yolu kapalıdır.</summary>
    public Func<CancellationToken, Task<bool>>? PlayListed { get; init; }

    /// <summary>TV'de Play sayfası açıldı: arayüz "TV'de Yükle'ye basın" der.</summary>
    public Action? OnPlayOpened { get; init; }

    public TimeSpan PlayWait { get; init; } = TimeSpan.FromMinutes(4);

    /// <summary>Play beklemesinde TV'ye sürüm sorma aralığı (testlerde kısaltılır).</summary>
    public TimeSpan PlayPoll { get; init; } = TimeSpan.FromSeconds(3);

    /// <summary>Play sayfası 200 dönüyor mu? Ağ yoksa false.</summary>
    public static async Task<bool> IsListedOnPlayAsync(CancellationToken cancellationToken = default)
    {
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
            using var response = await http.GetAsync(PlayUrl, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
            return (int)response.StatusCode == 200;
        }
        catch (Exception error) when (error is HttpRequestException or TaskCanceledException)
        {
            return false;
        }
    }

    internal static bool HasPlayStore(string output) =>
        output.Split('\n').Any(line => line.Trim() == "package:" + PlayStorePackage);

    internal static bool InstalledFromPlay(string dumpsys) => dumpsys.Contains("installerPackageName=" + PlayStorePackage);

    /// <summary>
    /// Play'den kurar ve açar; Play yolu yoksa ya da süre dolarsa null. <paramref name="force"/>: Play kopyasının güncellemesi
    /// (<see cref="PlayListed"/>'e bakılmaz; süre dolarsa kullanıcıdan TV'deki Play Store'dan güncellemesi istenir).
    /// </summary>
    private async Task<string?> InstallFromPlayAsync(AdbConnection adb, string? before, bool fromPlay, CancellationToken cancellationToken,
        bool force = false)
    {
        if (!force && (PlayListed is null || !await PlayListed(cancellationToken))) return null;
        if (!fromPlay)
        {
            var packages = await adb.RunAsync($"shell:pm list packages {PlayStorePackage}", cancellationToken: cancellationToken);
            if (!HasPlayStore(packages)) return null;
        }
        var opened = await adb.RunAsync($"shell:am start -a android.intent.action.VIEW -d market://details?id={PackageName}",
            cancellationToken: cancellationToken);
        Log?.Invoke($"Android TV: Play sayfası açılıyor: {opened.Trim()}");
        if (opened.Contains("Error", StringComparison.OrdinalIgnoreCase)) return null;
        // Kullanıcı TV'de Yükle'ye basacak: bu adımın süre sınırı Play beklemesidir, bekçi durur.
        Stall?.Enter("play");
        OnPlayOpened?.Invoke();
        var deadline = DateTime.UtcNow + PlayWait;
        while (DateTime.UtcNow < deadline)
        {
            await Task.Delay(PlayPoll, cancellationToken);
            var now = VersionFromDumpsys(await adb.RunAsync($"shell:dumpsys package {PackageName}", cancellationToken: cancellationToken));
            if (now is not null && now != before)
            {
                Log?.Invoke($"Android TV: Play'den kuruldu: {now}");
                await GrantOverlayAsync(adb, cancellationToken);
                await adb.RunAsync(StartCommand(LaunchParams), cancellationToken: cancellationToken);
                return now;
            }
        }
        Log?.Invoke(force ? $"Android TV: Play'den {PlayWait.TotalSeconds:0} sn içinde güncellenmedi; kullanıcıdan TV'deki Play Store'dan güncellemesi isteniyor."
            : $"Android TV: Play'den {PlayWait.TotalSeconds:0} sn içinde kurulmadı; APK ile kuruluyor.");
        return null;
    }
}
