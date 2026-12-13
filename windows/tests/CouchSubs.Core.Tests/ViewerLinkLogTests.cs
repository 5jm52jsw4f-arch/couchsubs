// SPDX-License-Identifier: AGPL-3.0-only

using System.Net;
using CouchSubs.Core;

namespace CouchSubs.Core.Tests;

/// <summary>İzleyici (OBS, ikinci ekran) bağlantı satırları (CS-JVARMM). Mac/iPhone ve Android ile aynı metin ve kural.</summary>
public class ViewerLinkLogTests
{
    private static readonly HttpClient Http = new() { Timeout = Timeout.InfiniteTimeSpan };

    [Fact]
    public void LinesNameKindPlaceAndDuration()
    {
        Assert.Equal("İzleyici bağlandı (obs, yerel)", ViewerLinkLog.OpenedLine("obs", true, 0));
        Assert.Equal("İzleyici bağlandı (viewer, uzak); arada 3 yeniden bağlanma yazılmadı", ViewerLinkLog.OpenedLine("viewer", false, 3));
        Assert.Equal("İzleyici koptu (obs, yerel, izleyici kapattı): 125 sn açıktı", ViewerLinkLog.ClosedLine("obs", true, "izleyici kapattı", 125));
        Assert.Equal("obs", ViewerLinkLog.Kind("obs"));
        Assert.Equal("viewer", ViewerLinkLog.Kind(SecondScreen.Viewer));
        Assert.True(ViewerLinkLog.IsLocal(IPAddress.Loopback));
        Assert.True(ViewerLinkLog.IsLocal(IPAddress.IPv6Loopback));
        Assert.True(ViewerLinkLog.IsLocal(IPAddress.Loopback.MapToIPv6()));
        Assert.False(ViewerLinkLog.IsLocal(IPAddress.Parse("192.168.1.20")));
        Assert.False(ViewerLinkLog.IsLocal(null));
    }

    [Fact]
    public void QuickReconnectsAreThinnedAndCountedPerViewer()
    {
        var log = new ViewerLinkLog();
        Assert.Equal("İzleyici bağlandı (obs, yerel)", log.Opened("obs", true, 1_000));
        // Aynı izleyici bir dakika içinde yeniden bağlandı: yazılmaz.
        Assert.Null(log.Opened("obs", true, 5_000));
        Assert.Null(log.Opened("obs", true, 60_999));
        // Başka tür ya da başka yer ayrı sayılır.
        Assert.Equal("İzleyici bağlandı (viewer, yerel)", log.Opened("viewer", true, 6_000));
        Assert.Equal("İzleyici bağlandı (obs, uzak)", log.Opened("obs", false, 7_000));
        // Bir dakika geçti: yazılır, atlananların sayısıyla.
        Assert.Equal("İzleyici bağlandı (obs, yerel); arada 2 yeniden bağlanma yazılmadı", log.Opened("obs", true, 61_000));
        Assert.Equal("İzleyici bağlandı (obs, yerel)", log.Opened("obs", true, 200_000));
        // Seyreltilen kısa bağlantının kopması yazılmaz; uzun sürenin ya da yazılanın yazılır.
        Assert.False(ViewerLinkLog.LogsClose(false, 10));
        Assert.True(ViewerLinkLog.LogsClose(false, 60));
        Assert.True(ViewerLinkLog.LogsClose(true, 0));
    }

    [Fact]
    public void ServerStartsAtLaunchOnlyForObsOrASeenViewer()
    {
        Assert.False(ViewerLinkLog.StartsServerAtLaunch(false, false));
        Assert.True(ViewerLinkLog.StartsServerAtLaunch(true, false));
        Assert.True(ViewerLinkLog.StartsServerAtLaunch(false, true));
    }

    /// <summary>OBS bağlanınca olay türüyle gelir (uygulama "izleyici kullanıldı" diye kaydeder); TV akışı olayı tetiklemez.</summary>
    [Fact]
    public async Task ViewerConnectedFiresForObsAndSecondScreenNotForTv()
    {
        using var server = new SubtitleServer(0, key: "k1", allowLegacy: true);
        var seen = new System.Collections.Concurrent.ConcurrentQueue<string>();
        server.ViewerConnected += seen.Enqueue;
        var port = await server.StartAsync();
        using var tv = await Http.GetAsync($"http://127.0.0.1:{port}/events?k=k1", HttpCompletionOption.ResponseHeadersRead);
        using var obs = await Http.GetAsync($"http://127.0.0.1:{port}/events?viewer=obs&k=k1", HttpCompletionOption.ResponseHeadersRead);
        using var second = await Http.GetAsync($"http://127.0.0.1:{port}/events?viewer=second&k=k1", HttpCompletionOption.ResponseHeadersRead);
        for (var i = 0; i < 200 && seen.Count < 2; i++) await Task.Delay(10);
        Assert.Equal(["obs", "viewer"], seen.Order());
        Assert.Equal(1, server.ConnectedClients);
    }
}
