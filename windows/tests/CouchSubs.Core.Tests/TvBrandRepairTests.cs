// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;
using CouchSubs.Core.LgTv;
using Xunit;
using Tv = CouchSubs.Core.LgTv.LgTv;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Android TV olarak kaydedilmiş Samsung TV'nin kaydını onarma (#1862, CS-3C4DQ9). Ortak deneme dosyası tv-brand-repair.json
/// (Mac/iPhone <c>TVBrandRepairTests</c>, Android <c>TvBrandRepairTest</c> aynı dosyayı okur).
/// </summary>
public class TvBrandRepairTests
{
    private static string? Text(JsonElement item, string name) =>
        item.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    private static TvBrand Brand(string? text, TvBrand fallback) => text switch
    {
        "samsung" => TvBrand.Samsung,
        "androidTV" => TvBrand.AndroidTv,
        "lg" => TvBrand.Lg,
        _ => fallback,
    };

    private static Tv Read(JsonElement item, TvBrand brand, string? host = null) =>
        new(Text(item, "name") ?? "", host ?? Text(item, "host") ?? "", Brand(Text(item, "brand"), brand), Text(item, "uuid"));

    private static TvAppPlatform? Platform(string? code) => code switch
    {
        "tizen" => TvAppPlatform.Tizen,
        "webos" => TvAppPlatform.WebOs,
        "android" => TvAppPlatform.Android,
        _ => null,
    };

    private static JsonDocument Fixture() => JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("tv-brand-repair.json")));

    [Fact]
    public void PlatformFromUserAgent()
    {
        using var fixture = Fixture();
        var items = fixture.RootElement.GetProperty("platforms").EnumerateArray().ToList();
        Assert.True(items.Count > 4);
        foreach (var item in items)
            Assert.Equal(Text(item, "platform"), TvAppPlatforms.Code(TvAppPlatforms.Of(item.GetProperty("ua").GetString())));
        Assert.Null(TvAppPlatforms.Of(null));
    }

    [Fact]
    public async Task FixtureCases()
    {
        using var fixture = Fixture();
        var cases = fixture.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.True(cases.Count > 8);
        foreach (var item in cases)
        {
            var name = item.GetProperty("name").GetString()!;
            var saved = Read(item.GetProperty("saved"), TvBrand.AndroidTv);
            var known = item.GetProperty("identify").EnumerateObject().ToDictionary(p => p.Name, p => Read(p.Value, TvBrand.Samsung, p.Name));
            var open = item.GetProperty("adbOpen").EnumerateArray().Select(h => h.GetString()!).ToHashSet();
            var others = item.GetProperty("others").EnumerateArray().Select(h => h.GetString()!).ToHashSet();
            IReadOnlyList<Tv>? network = item.GetProperty("network").ValueKind == JsonValueKind.Null
                ? null : item.GetProperty("network").EnumerateArray().Select(tv => Read(tv, TvBrand.Samsung)).ToList();
            var outcome = await TvBrandRepair.ExamineAsync(saved, item.GetProperty("reporter").GetString()!, Platform(Text(item, "platform")), others,
                host => Task.FromResult(open.Contains(host)),
                host => Task.FromResult(known.TryGetValue(host, out var tv) ? tv : null),
                () => network is null ? throw new InvalidOperationException($"{name}: ağ aranmamalıydı") : Task.FromResult(network));
            var expect = item.GetProperty("expect");
            if (expect.ValueKind == JsonValueKind.Null)
            {
                Assert.True(outcome.Repaired is null, name);
                Assert.Equal(Text(item, "reason"), outcome.Refusal?.Code);
                continue;
            }
            Assert.Equal(new Tv(expect.GetProperty("name").GetString()!, expect.GetProperty("host").GetString()!, TvBrand.Samsung), outcome.Repaired);
        }
    }

    [Fact]
    public void LinesMatchTheSharedFixture()
    {
        using var fixture = Fixture();
        var repaired = fixture.RootElement.GetProperty("repaired");
        Assert.Equal(repaired.GetProperty("line").GetString(), TvBrandRepair.RepairedLine(repaired.GetProperty("host").GetString()!));
        var lines = fixture.RootElement.GetProperty("lines").EnumerateArray().ToList();
        Assert.Equal(6, lines.Count);
        foreach (var item in lines)
        {
            var reason = Text(item, "reason");
            var refusal = reason switch
            {
                "notTizen" => TvBrandRepairRefusal.NotTizen(Platform(Text(item, "platform"))),
                "otherAddresses" => TvBrandRepairRefusal.OtherAddresses(item.GetProperty("others").EnumerateArray().Select(h => h.GetString()!)),
                "androidTVAtSaved" => TvBrandRepairRefusal.AndroidTvAtSaved,
                "androidTVOnNetwork" => TvBrandRepairRefusal.AndroidTvOnNetwork(Text(item, "other")!),
                "reporterNotSamsung" => TvBrandRepairRefusal.ReporterNotSamsung,
                _ => TvBrandRepairRefusal.RecordChanged,
            };
            Assert.Equal(reason, refusal.Code);
            Assert.Equal(Text(item, "line"), TvBrandRepair.RefusedLine(refusal, Text(item, "saved")!, Text(item, "reporter")!));
        }
    }

    [Fact]
    public void WorthCheckingOnlyForAnAndroidTvRecordAndAnotherAddress()
    {
        var saved = new Tv("Android TV", "192.168.1.172", TvBrand.AndroidTv);
        Assert.True(TvBrandRepair.WorthChecking(saved, "192.168.1.103"));
        Assert.False(TvBrandRepair.WorthChecking(saved, "192.168.1.172"));
        Assert.False(TvBrandRepair.WorthChecking(new Tv("Samsung TV", "192.168.1.172", TvBrand.Samsung), "192.168.1.103"));
        Assert.False(TvBrandRepair.WorthChecking(null, "192.168.1.103"));
    }

    [Fact]
    public void ServerRequestCarriesTheUserAgent()
    {
        var request = SubtitleAccess.Parse("GET /events?v=0.9.144 HTTP/1.1\r\nHost: 192.168.1.157:8787\r\nUser-Agent: Mozilla/5.0 (SMART-TV; LINUX; Tizen 4.0) AppleWebKit/538.1\r\n\r\n");
        Assert.Equal(TvAppPlatform.Tizen, TvAppPlatforms.Of(request?.UserAgent));
        TvAppPlatforms.Record("192.168.250.103", request?.UserAgent);
        Assert.Equal(TvAppPlatform.Tizen, TvAppPlatforms.PlatformOf("192.168.250.103"));
        TvAppPlatforms.Record("192.168.250.103", null);
        Assert.Null(TvAppPlatforms.PlatformOf("192.168.250.103"));
    }

    [Fact]
    public void RefusalLogWritesEachReasonOncePerAddress()
    {
        var log = new TvBrandRepair.RefusalLog();
        Assert.True(log.ShouldWrite("192.168.1.103", TvBrandRepairRefusal.AndroidTvAtSaved));
        Assert.False(log.ShouldWrite("192.168.1.103", TvBrandRepairRefusal.AndroidTvAtSaved));
        Assert.True(log.ShouldWrite("192.168.1.103", TvBrandRepairRefusal.NotTizen(null)));
    }
}
