// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;
using CouchSubs.Core.LgTv;
using Xunit;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Samsung TV kendi konsol girişine geçip CouchSubs TV uygulamasını arka plana atıyor (Anynet+, CS-NP2RR2). Ortak deneme
/// dosyası source-switch-loop.json (Mac/iPhone <c>SamsungSourceSwitchTests</c>, Android <c>SamsungSourceSwitchTest</c> aynı
/// dosyayı okur).
/// </summary>
public class SamsungSourceSwitchTests
{
    private static JsonDocument Fixture() => JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("source-switch-loop.json")));

    private static string? Text(JsonElement item, string name) =>
        item.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    [Fact]
    public void Parse()
    {
        using var fixture = Fixture();
        var items = fixture.RootElement.GetProperty("parse").EnumerateArray().ToList();
        Assert.True(items.Count > 5);
        foreach (var item in items)
        {
            var open = item.GetProperty("open");
            int? expected = open.ValueKind == JsonValueKind.Null ? null : open.GetInt32();
            Assert.Equal(expected, SamsungSourceSwitch.HiddenAfter(item.GetProperty("event").GetString()));
        }
    }

    [Fact]
    public void FixtureCases()
    {
        using var fixture = Fixture();
        var cases = fixture.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.True(cases.Count > 5);
        foreach (var item in cases)
        {
            var name = item.GetProperty("name").GetString()!;
            var loop = new SamsungSourceSwitch();
            var index = 0;
            foreach (var step in item.GetProperty("steps").EnumerateArray())
            {
                var label = $"{name} #{index++}";
                var now = 1_800_000_000 + step.GetProperty("at").GetDouble();
                if (step.TryGetProperty("reset", out var reset) && reset.GetBoolean()) loop.Reset();
                if (Text(step, "event") is { } text)
                {
                    var detects = step.TryGetProperty("detects", out var d) && d.GetBoolean();
                    Assert.True(detects == loop.Note(text, Text(step, "age"), now), label);
                }
                if (step.TryGetProperty("holds", out var holds)) Assert.True(holds.GetBoolean() == loop.HoldsOpen(now), label);
                if (step.TryGetProperty("looping", out var looping)) Assert.True(looping.GetBoolean() == loop.IsLooping, label);
            }
        }
    }

    [Fact]
    public void LogLineAndWarning()
    {
        Assert.StartsWith("Samsung: TV uygulaması açıldıktan en çok 3 sn sonra arka plana düştü (2 dk'da 2 kez)", SamsungSourceSwitch.LogLine(2));
        Assert.Contains("Anynet+ (HDMI-CEC)", SamsungSourceSwitch.Warning);
        // Uyarı Mac ile ortak katalogda Türkçesiyle var.
        Assert.Contains("Anynet+", Localizer.ForLanguage("tr")[SamsungSourceSwitch.Warning]);
        Assert.NotEqual(SamsungSourceSwitch.Warning, Localizer.ForLanguage("tr")[SamsungSourceSwitch.Warning]);
    }
}
