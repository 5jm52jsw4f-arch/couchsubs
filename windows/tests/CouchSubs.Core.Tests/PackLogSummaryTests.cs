// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Günlüğün paket özeti ve paketlerin kullanılmama nedeni (CS-23K2TN). Ortak deneme dosyası core/Tests/CouchSubsCoreTests/
/// Fixtures/pack-log-summary.json (Mac PackLogSummaryTests.swift ve Android PackLogSummaryTest.kt aynı dosyayı okur).
/// </summary>
public class PackLogSummaryTests
{
    private static JsonElement Fixture() =>
        JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("pack-log-summary.json"))).RootElement;

    private static string? Text(JsonElement item, string name) =>
        item.GetProperty(name) is { ValueKind: JsonValueKind.Null } ? null : item.GetProperty(name).GetString();

    [Fact]
    public void Lines()
    {
        foreach (var item in Fixture().GetProperty("cases").EnumerateArray())
        {
            var source = item.GetProperty("sourceLanguage").GetString()!;
            var enabled = item.GetProperty("packsEnabled").GetBoolean();
            int? installed = item.GetProperty("installed") is { ValueKind: JsonValueKind.Number } count ? count.GetInt32() : null;
            long? version = item.GetProperty("gta6Version") is { ValueKind: JsonValueKind.Number } number ? number.GetInt64() : null;
            var line = PackLogSummary.Line(source, enabled, installed, version, Text(item, "game"), Text(item, "limit"));
            Assert.True(Text(item, "line") == line, $"{item}\n{line}");
            var unused = PackLogSummary.UnusedReason(source, enabled, installed);
            Assert.True(Text(item, "unused") == unused, $"{item}\n{unused}");
        }
    }

    /// <summary>Kaynak özeti paket 0 iken nedeni bir kez yazar.</summary>
    [Fact]
    public void SourcesNoteReasonOnce()
    {
        var root = Fixture().GetProperty("sources");
        var sources = new TranslationSources(root.GetProperty("windowMs").GetInt64()) { PacksUnused = Text(root, "reason") };
        foreach (var item in root.GetProperty("records").EnumerateArray())
        {
            var line = sources.Record(item.GetProperty("origin").GetString()!, Text(item, "engine"),
                item.GetProperty("source").GetString()!, item.GetProperty("at").GetInt64());
            Assert.True(Text(item, "line") == line, $"{item}\n{line}");
        }
    }

    /// <summary>Oyun dili değişince günlüğe satır gider (Mac/iPhone ve Android ile aynı metin).</summary>
    [Fact]
    public void LanguageChange()
    {
        Assert.Equal("ayar: oyun dili İngilizce (en) → Japonca (ja)", PackLogSummary.LanguageChange("en", "ja"));
        Assert.Equal("ayar: oyun dili Japonca (ja) → xx", PackLogSummary.LanguageChange("ja", "xx"));
        Assert.Null(PackLogSummary.LanguageChange("en", "en"));
    }
}
