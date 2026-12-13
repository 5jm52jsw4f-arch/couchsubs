// SPDX-License-Identifier: AGPL-3.0-only

using CouchSubs.Core;
using CouchSubs.Shell;

namespace CouchSubs.Shell.Tests;

/// <summary>
/// Altyazı OBS'e gidiyorsa ya da OBS / ikinci ekran daha önce bağlandıysa altyazı sunucusu uygulama açılınca açılır
/// (CS-JVARMM): OBS kaynağı çeviri başlamadan yüklenince de <c>/obs</c> sayfası gelir. Mac ile aynı.
/// </summary>
public class ViewerServerTests
{
    internal static int FreePort()
    {
        using var probe = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, 0);
        probe.Start();
        var port = ((System.Net.IPEndPoint)probe.LocalEndpoint).Port;
        probe.Stop();
        return port;
    }

    private static AppController Make(MemoryStore store, UserSettings? settings = null)
    {
        var saved = new MemorySettings();
        if (settings is not null) saved.Save(settings);
        return AppControllerTests.Make(new FakeServices { PreferredServerPort = FreePort() }, store, saved);
    }

    [Fact]
    public async Task ServerWaitsForStartWhenNoViewerIsUsed()
    {
        using var controller = Make(new MemoryStore());
        await controller.StartServerForViewersAsync();
        Assert.False(controller.ServerStarted);
    }

    [Fact]
    public async Task ObsOutputOpensTheServerAtLaunchOnTheSamePortAndKey()
    {
        var store = new MemoryStore();
        using var controller = Make(store, new UserSettings { Output = SubtitleOutput.Obs });
        var key = store.Load<string>(StoreKeys.SubtitleAccessKey);
        await controller.StartServerForViewersAsync();
        Assert.True(controller.ServerStarted);
        Assert.Equal($"http://localhost:{controller.ServerPort}/obs?k={key}", controller.ObsAddress);
        using var http = new HttpClient();
        using var page = await http.GetAsync($"http://127.0.0.1:{controller.ServerPort}/obs");
        Assert.Equal(200, (int)page.StatusCode);
        // Anahtar denetimi değişmedi: yanlış anahtarla akış açılmaz.
        using var denied = await http.GetAsync($"http://127.0.0.1:{controller.ServerPort}/events?viewer=obs&k=yanlis",
                                               HttpCompletionOption.ResponseHeadersRead);
        Assert.Equal(401, (int)denied.StatusCode);
    }

    [Fact]
    public async Task ChoosingObsOpensTheServer()
    {
        using var controller = Make(new MemoryStore());
        controller.Settings = controller.Settings with { Output = SubtitleOutput.Obs };
        for (var i = 0; i < 100 && !controller.ServerStarted; i++) await Task.Delay(10);
        Assert.True(controller.ServerStarted);
    }

    [Fact]
    public async Task ASeenViewerIsRememberedAndOpensTheServerNextLaunch()
    {
        var store = new MemoryStore();
        using (var first = Make(store, new UserSettings { Output = SubtitleOutput.Obs }))
        {
            await first.StartServerForViewersAsync();
            var key = store.Load<string>(StoreKeys.SubtitleAccessKey);
            using var http = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
            using var obs = await http.GetAsync($"http://127.0.0.1:{first.ServerPort}/events?viewer=obs&k={key}",
                                                HttpCompletionOption.ResponseHeadersRead);
            for (var i = 0; i < 200 && store.Load<bool?>(StoreKeys.ViewerSeen) != true; i++) await Task.Delay(10);
            Assert.True(store.Load<bool?>(StoreKeys.ViewerSeen));
        }
        // Altyazı artık TV'de, ama OBS daha önce bağlandı: sunucu yine açılışta açılır.
        using var next = Make(store, new UserSettings { Output = SubtitleOutput.Tv });
        await next.StartServerForViewersAsync();
        Assert.True(next.ServerStarted);
    }
}
