// SPDX-License-Identifier: AGPL-3.0-only

using System.Runtime.CompilerServices;
using System.Text.Json;
using CouchSubs.Core;

namespace CouchSubs.Core.Tests;

/// <summary>
/// #1774 (Lies of P, Windows beta.126): siyah düz panelde soluk gri ince serif yazı (silah özellikleri, eşya açıklaması,
/// tuş çubuğu) ve kâğıt zeminli eğitim kartı otomatik ekran yazısında hiç alan olmuyordu. Gerçek kareler ve beklenenler
/// testdata/frames/ocr/dim-paper-text.json; Mac/iPhone (DimPaperTextTests.swift) ve Android (DimPaperTextTest.kt) aynı dosyayı
/// okur.
/// </summary>
public class DimPaperTextTests
{
    private static string Directory([CallerFilePath] string source = "") =>
        Path.GetFullPath(Path.Combine(Path.GetDirectoryName(source)!, "..", "..", "..", "testdata", "frames"));

    private static JsonElement Fixture() =>
        JsonDocument.Parse(File.ReadAllText(Path.Combine(Directory(), "ocr", "dim-paper-text.json"))).RootElement;

    private static double[] Values(JsonElement array) => [.. array.EnumerateArray().Select(item => item.GetDouble())];

    private static ScreenTextDetector Detect(string file, double[] subtitle, int samples = 12)
    {
        var frame = Jpeg.Load(Path.Combine(Directory(), file));
        var detector = new ScreenTextDetector();
        var region = new CropRegion(subtitle[1], subtitle[3], subtitle[0], subtitle[2]);
        for (var step = 0; step < samples; step++) detector.Sample(frame, 1_000 + step * ScreenTextDetector.SampleIntervalMs, [], region);
        return detector;
    }

    [Fact]
    public void DimAndPaperTextGetAreas()
    {
        var fixture = Fixture();
        var subtitle = Values(fixture.GetProperty("subtitle"));
        var failures = new List<string>();
        foreach (var frame in fixture.GetProperty("covered").EnumerateArray())
        {
            var file = frame.GetProperty("file").GetString()!;
            var detector = Detect(file, subtitle);
            var areas = detector.Areas;
            if (frame.TryGetProperty("menu", out var menu) && menu.GetBoolean() != detector.InMenu)
                failures.Add($"{file}: menü {detector.InMenu}");
            if (frame.TryGetProperty("card", out var card) && card.GetBoolean() && !detector.PaperCardSeen) failures.Add($"{file}: kâğıt kartı yok");
            foreach (var box in frame.GetProperty("boxes").EnumerateObject())
            {
                var b = Values(box.Value);
                var inside = areas.Any(area => area.Region.Left <= b[0] + 0.005 && area.Region.Top <= b[1] + 0.005
                                               && area.Region.Right >= b[2] - 0.005 && area.Region.Bottom >= b[3] - 0.005);
                if (!inside)
                    failures.Add($"{file}: \"{box.Name}\" hiçbir alanda değil: " + string.Join(" ", areas.Select(area =>
                        FormattableString.Invariant($"[{area.Region.Left:0.000} {area.Region.Top:0.000} {area.Region.Right:0.000} {area.Region.Bottom:0.000}]"))));
            }
        }
        Assert.True(failures.Count == 0, string.Join("\n", failures));
    }

    /// <summary>
    /// #1774 g1035 (beta.127): kart okunurken hiçbir şey değişmiyor; menü MenuLifeMs sonunda bitip kartın yazısı alandan
    /// çıkıyordu. Kart göründükçe menü ve kartın alanları sürer.
    /// </summary>
    [Fact]
    public void PaperCardKeepsMenuWhileShown()
    {
        var fixture = Fixture();
        var subtitle = Values(fixture.GetProperty("subtitle"));
        var heldMs = fixture.GetProperty("heldMs").GetInt32();
        Assert.True(heldMs > ScreenTextDetector.MenuLifeMs);
        var covered = fixture.GetProperty("covered").EnumerateArray().ToList();
        var failures = new List<string>();
        foreach (var file in fixture.GetProperty("held").EnumerateArray().Select(item => item.GetString()!))
        {
            var frame = covered.Single(item => item.GetProperty("file").GetString() == file);
            var detector = Detect(file, subtitle, heldMs / ScreenTextDetector.SampleIntervalMs);
            if (!detector.InMenu) failures.Add($"{file}: menü sürmeli");
            var areas = detector.Areas;
            foreach (var box in frame.GetProperty("boxes").EnumerateObject())
            {
                var b = Values(box.Value);
                if (!areas.Any(area => area.Region.Left <= b[0] + 0.005 && area.Region.Top <= b[1] + 0.005
                                       && area.Region.Right >= b[2] - 0.005 && area.Region.Bottom >= b[3] - 0.005))
                    failures.Add($"{file}: \"{box.Name}\" {heldMs} ms sonra hiçbir alanda değil");
            }
        }
        Assert.True(failures.Count == 0, string.Join("\n", failures));
    }

    [Fact]
    public void WorldPaperAndDarkScenesAreNoPaperCard()
    {
        var fixture = Fixture();
        var subtitle = Values(fixture.GetProperty("subtitle"));
        foreach (var file in fixture.GetProperty("noCard").EnumerateArray().Select(item => item.GetString()!))
            Assert.False(Detect(file, subtitle).PaperCardSeen, file);
    }

    /// <summary>Kurallar: siyah panelde soluk yazı karosu; kâğıt zeminde koyu yazı karosu; dokulu zemin değil.</summary>
    [Fact]
    public void TileRules()
    {
        Assert.True(ScreenTextDetector.DimText(new(0, 560, 0, 560 * 22, 0, 20, 12, 0, 0, 0)));
        Assert.False(ScreenTextDetector.DimText(new(0, 560, 0, 560 * 60, 0, 60, 12, 0, 0, 0)));
        Assert.False(ScreenTextDetector.DimText(new(0, 560, 0, 560 * 22, 0, 20, 5, 0, 0, 0)));
        Assert.True(ScreenTextDetector.PaperText(new(0, 40, 0, 0, 0, 120, 0, 520, 5, 40)));
        Assert.False(ScreenTextDetector.PaperText(new(0, 40, 0, 0, 0, 120, 0, 520, 20, 40)));
    }
}
