// SPDX-License-Identifier: AGPL-3.0-only

using CouchSubs.Core;

namespace CouchSubs.Shell.Tests;

/// <summary>
/// CS-JVARMM: altyazı çıkışı OBS iken uygulamanın kendi akışı (anahtar, /obs sayfası, /events?viewer=obs) uçtan uca:
/// TV yokken çeviri hattının altyazısı ve "TV'de dene" altyazısı OBS izleyicisine gider.
/// </summary>
public class ObsDeliveryTests
{
    [Fact]
    public async Task ObsViewerGetsPipelineAndTestSubtitlesWithoutATv()
    {
        var line = DemoScript.Lines[4];
        var services = new FakeServices { ReaderLines = Reading.FromText(line.English), PreferredServerPort = ViewerServerTests.FreePort() };
        services.Translation.Installed = false;
        var store = new MemoryStore();
        var settings = new MemorySettings();
        settings.Save(new UserSettings { Output = SubtitleOutput.Obs });
        var controller = AppControllerTests.Make(services, store, settings);
        await controller.StartServerForViewersAsync();
        var key = store.Load<string>(StoreKeys.SubtitleAccessKey);
        Assert.False(string.IsNullOrEmpty(key));
        Assert.Contains($"k={key}", controller.ObsAddress);

        using var http = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        var root = $"http://localhost:{controller.ServerPort}";
        Assert.Equal(System.Net.HttpStatusCode.OK, (await http.GetAsync($"{root}/obs?k={key}")).StatusCode);
        using var events = await http.GetAsync($"{root}/events?viewer=obs&k={key}", HttpCompletionOption.ResponseHeadersRead);
        Assert.Equal(System.Net.HttpStatusCode.OK, events.StatusCode);
        using var reader = new StreamReader(await events.Content.ReadAsStreamAsync());
        var lines = new System.Collections.Concurrent.ConcurrentQueue<string>();
        _ = Task.Run(async () =>
        {
            try { while (await reader.ReadLineAsync() is { } read) lines.Enqueue(read); } catch (Exception) { }
        });

        await controller.StartDemoAsync();
        await WaitUntil(() => Texts(lines).Contains(line.Turkish));
        controller.SendTestSubtitle();
        await WaitUntil(() => Texts(lines).Any(t => t.Contains("test subtitle")));
        Assert.Contains(lines, l => l == "event: subtitle");
        controller.ExitDemo();
        controller.Dispose();
    }

    /// <summary>Akıştaki "subtitle" olaylarının metinleri.</summary>
    private static List<string> Texts(IEnumerable<string> stream)
    {
        var texts = new List<string>();
        string? last = null;
        foreach (var read in stream.ToList())
        {
            if (last == "event: subtitle" && read.StartsWith("data: "))
                using (var json = System.Text.Json.JsonDocument.Parse(read[6..]))
                    if (json.RootElement.TryGetProperty("text", out var text)) texts.Add(text.GetString() ?? "");
            last = read;
        }
        return texts;
    }

    private static async Task WaitUntil(Func<bool> condition)
    {
        for (var i = 0; i < 500 && !condition(); i++) await Task.Delay(20);
        Assert.True(condition());
    }
}
