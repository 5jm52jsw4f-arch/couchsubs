// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;
using CouchSubs.Core.LgTv;
using Xunit;
using Tv = CouchSubs.Core.LgTv.LgTv;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Samsung TV'nin yeni adresini bağlanan TV uygulamasından öğrenme (#1862, CS-KR3ECF). Ortak deneme dosyası
/// samsung-follow.json (Mac/iPhone <c>SamsungTVFollowTests</c>, Android <c>SamsungTvFollowTest</c> aynı dosyayı okur).
/// </summary>
public class SamsungTvFollowTests
{
    private static readonly Tv Saved = new("Salon TV", "192.168.1.182", TvBrand.Samsung);

    private static string? Text(JsonElement item, string name) =>
        item.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    private static Tv Read(JsonElement item, string? host = null) =>
        new(Text(item, "name") ?? "Salon TV", host ?? Text(item, "host") ?? "",
            (Text(item, "brand") ?? "samsung") switch { "lg" => TvBrand.Lg, "androidTV" => TvBrand.AndroidTv, _ => TvBrand.Samsung },
            Text(item, "uuid"), Text(item, "mac"));

    [Fact]
    public async Task FixtureCases()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("samsung-follow.json")));
        var cases = fixture.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.True(cases.Count > 5);
        foreach (var item in cases)
        {
            var name = item.GetProperty("name").GetString()!;
            var saved = Read(item.GetProperty("saved"));
            var known = item.GetProperty("identify").EnumerateObject().ToDictionary(p => p.Name, p => Read(p.Value, p.Name));
            IReadOnlyList<Tv>? network = item.GetProperty("network").ValueKind == JsonValueKind.Null
                ? null : item.GetProperty("network").EnumerateArray().Select(tv => Read(tv)).ToList();
            var result = await SamsungTvFollow.FindAsync(saved, item.GetProperty("reporter").GetString()!,
                host => Task.FromResult(known.TryGetValue(host, out var tv) ? tv : null),
                () => network is null ? throw new InvalidOperationException($"{name}: ağ aranmamalıydı") : Task.FromResult(network));
            var expect = item.GetProperty("expect");
            if (expect.ValueKind == JsonValueKind.Null)
            {
                Assert.True(result is null, name);
                continue;
            }
            Assert.True(result is not null, name);
            Assert.Equal(expect.GetProperty("host").GetString(), result!.Value.Tv.Host);
            Assert.Equal("Salon TV", result.Value.Tv.Name);
            Assert.Equal(TvBrand.Samsung, result.Value.Tv.Brand);
            var match = expect.GetProperty("match").GetString() switch
            {
                "uuid" => TvMatch.Uuid,
                "mac" => TvMatch.Mac,
                _ => TvMatch.OnlyOne,
            };
            Assert.True(match == result.Value.How, name);
        }
    }

    /// <summary>Taşınan kayıt bağlanan TV'nin kimliğini öğrenir.</summary>
    [Fact]
    public async Task MovedRecordLearnsIdentity()
    {
        var result = await SamsungTvFollow.FindAsync(Saved, "192.168.1.172",
            host => Task.FromResult<Tv?>(host == "192.168.1.172" ? new Tv("Samsung", host, TvBrand.Samsung, "abc-1") : null),
            () => Task.FromResult<IReadOnlyList<Tv>>([new Tv("Samsung", "192.168.1.172", TvBrand.Samsung, "abc-1")]));
        Assert.Equal(new Tv("Salon TV", "192.168.1.172", TvBrand.Samsung, "abc-1"), result?.Tv);
    }

    [Fact]
    public void WorthCheckingOnlyForAnotherAddressOfASavedSamsung()
    {
        Assert.True(SamsungTvFollow.WorthChecking(Saved, "192.168.1.172", new HashSet<string> { "192.168.1.172" }));
        Assert.False(SamsungTvFollow.WorthChecking(Saved, "192.168.1.182", new HashSet<string>()));
        Assert.False(SamsungTvFollow.WorthChecking(Saved, "", new HashSet<string>()));
        Assert.False(SamsungTvFollow.WorthChecking(new Tv("Android TV", "192.168.1.182", TvBrand.AndroidTv), "192.168.1.172", new HashSet<string>()));
        Assert.False(SamsungTvFollow.WorthChecking(new Tv("LG", "192.168.1.182"), "192.168.1.172", new HashSet<string>()));
        Assert.False(SamsungTvFollow.WorthChecking(null, "192.168.1.172", new HashSet<string>()));
        // İki kayıtsız adresten TV uygulaması bağlandı: hangisi olduğu bilinemez.
        Assert.False(SamsungTvFollow.WorthChecking(Saved, "192.168.1.172", new HashSet<string> { "192.168.1.172", "192.168.1.150" }));
        // Android TV kuralı Samsung kaydında çalışmaz.
        Assert.False(AndroidTvFollow.WorthChecking(Saved, "192.168.1.172", new HashSet<string>()));
    }

    [Fact]
    public void MovedLine() =>
        Assert.Equal("Samsung TV yeni adreste: 192.168.1.182 → 192.168.1.172 (ağdaki tek TV)",
            SamsungTvFollow.MovedLine("192.168.1.182", "192.168.1.172", TvMatch.OnlyOne));
}
