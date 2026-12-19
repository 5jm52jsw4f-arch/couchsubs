// SPDX-License-Identifier: AGPL-3.0-only

using System.Diagnostics;
using CouchSubs.Core;
using Xunit.Abstractions;

namespace CouchSubs.Core.Tests;

/// <summary>Mac ScreenTextDetectorTests ve Android ScreenTextDetectorTest ile aynı sentetik kareler.</summary>
public class ScreenTextDetectorTests(ITestOutputHelper output)
{
    private const int Width = 640;
    private const int Height = 360;
    private static readonly IReadOnlyList<CropRegion> None = [];

    /// <summary>Her karede değişen gürültülü sahne; istenirse üstünde koyu kutu ve beyaz "yazı" çizgileri.</summary>
    private static Frame Scene(int seed, (int X, int Y, int W, int H)? box = null, int width = Width, int height = Height)
    {
        var frame = Frame.Blank(width, height);
        var random = new Random(seed);
        random.NextBytes(frame.Pixels);
        if (box is { } b)
            for (var y = b.Y; y < b.Y + b.H; y++)
                for (var x = b.X; x < b.X + b.W; x++)
                {
                    var p = y * frame.Stride + x * 4;
                    var ink = (y - b.Y) % 9 is 3 or 4 && (x - b.X) % 7 < 4;
                    var value = (byte)(ink ? 240 : 24);
                    frame.Pixels[p] = frame.Pixels[p + 1] = frame.Pixels[p + 2] = value;
                }
        return frame;
    }

    // Sol üstte, 32x18 ızgarada yaklaşık 8x3 karo (karo 20x20 piksel).
    private static readonly (int, int, int, int) TopLeft = (20, 20, 160, 60);

    private static void Run(ScreenTextDetector detector, long from, long to, Func<int, Frame> frame, IReadOnlyList<CropRegion>? excluded = null)
    {
        for (var time = from; time <= to; time += ScreenTextDetector.SampleIntervalMs)
            detector.Sample(frame((int)time), time, excluded ?? None);
    }

    [Fact]
    public void BoxThatStaysStillIsProposedAfterItSettles()
    {
        var detector = new ScreenTextDetector();
        // Arayüz kanıtı: düz panel zemini ve en az 600 ms yerinde sabitlik.
        Run(detector, 0, 500, seed => Scene(seed, TopLeft));
        Assert.Empty(detector.Areas);
        Run(detector, 600, 700, seed => Scene(seed, TopLeft));
        var area = Assert.Single(detector.Areas);
        Assert.True(area.Auto);
        Assert.StartsWith("auto-", area.Id);
        Assert.Equal(ScreenTextDetector.AreaName, area.Name);
        // Kutu (0.031..0.281 x 0.056..0.222) bölgenin içinde; bölge kutudan çok büyük değil.
        Assert.True(area.Region.Left <= 0.04 && area.Region.Right >= 0.27 && area.Region.Top <= 0.06 && area.Region.Bottom >= 0.22);
        Assert.True(area.Region.Right <= 0.36 && area.Region.Bottom <= 0.32);
    }

    [Fact]
    public void NoisySceneAloneProposesNothing()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 2000, seed => Scene(seed));
        Assert.Empty(detector.Areas);
    }

    [Fact]
    public void BoxThatMovesEverySampleIsNotProposed()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 1500, time => Scene(time, (20 + time / 100 * 20, 20, 160, 60)));
        Assert.Empty(detector.Areas);
    }

    [Fact]
    public void BoxInsideTheSubtitleAreaIsNotProposed()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 1000, seed => Scene(seed, (200, 260, 240, 60)), [new CropRegion()]);
        Assert.Empty(detector.Areas);
        // Aynı kutu altyazı alanı dışında sayılırsa önerilir.
        Run(detector, 1100, 1600, seed => Scene(seed, (200, 260, 240, 60)));
        Assert.Single(detector.Areas);
    }

    [Fact]
    public void RejectedAreaIsNotProposedAgainUntilItChanges()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 700, seed => Scene(seed, TopLeft));
        var id = Assert.Single(detector.Areas).Id;
        detector.Reject(id);
        Assert.Empty(detector.Areas);
        Run(detector, 800, 2300, seed => Scene(seed, TopLeft));
        Assert.Empty(detector.Areas);
        // Kutunun içeriği değişti (yeni yazı): yeniden önerilir, yeni kimlikle.
        Run(detector, 2400, 3200, seed => Scene(seed, (20, 25, 160, 60)));
        Assert.NotEqual(id, Assert.Single(detector.Areas).Id);
    }

    [Fact]
    public void AreaLeavesSevenHundredMillisecondsAfterTheBoxIsGone()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 700, seed => Scene(seed, TopLeft));
        var id = Assert.Single(detector.Areas).Id;
        Run(detector, 800, 1300, seed => Scene(seed));
        Assert.Equal(id, Assert.Single(detector.Areas).Id);
        Run(detector, 1400, 1400, seed => Scene(seed));
        Assert.Empty(detector.Areas);
    }

    [Fact]
    public void AreaKeepsItsIdWhileTheBoxGrows()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 700, seed => Scene(seed, TopLeft));
        var first = Assert.Single(detector.Areas);
        Run(detector, 800, 1700, seed => Scene(seed, (20, 20, 160, 100)));
        var grown = Assert.Single(detector.Areas);
        Assert.Equal(first.Id, grown.Id);
        Assert.True(grown.Region.Bottom > first.Region.Bottom);
    }

    [Fact]
    public void LargeComponentIsSceneTextureNotATextBox()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 1000, seed => Scene(seed, (0, 0, 560, 300)));
        Assert.Empty(detector.Areas);
    }

    [Fact]
    public void ResetForgetsAreas()
    {
        var detector = new ScreenTextDetector();
        Run(detector, 0, 700, seed => Scene(seed, TopLeft));
        Assert.Single(detector.Areas);
        detector.Reset();
        Assert.Empty(detector.Areas);
    }

    [Fact]
    public void SamplesAtMostTenTimesASecond()
    {
        var detector = new ScreenTextDetector();
        Assert.True(detector.Due(0));
        detector.Sample(Scene(0), 0, None);
        Assert.False(detector.Due(50));
        Assert.True(detector.Due(100));
    }

    /// <summary>#1803: çözücü kareleri reddederken örnek aralığı üç katına çıkar.</summary>
    [Fact]
    public void StrainedDecoderSlowsTheSampleGate()
    {
        var detector = new ScreenTextDetector { Pace = ScreenTextDetector.StrainedPace };
        detector.Sample(Scene(0), 0, None);
        Assert.False(detector.Due(299));
        Assert.False(detector.Sample(Scene(1), 299, None));
        Assert.True(detector.Due(300));
        detector.Pace = 1;
        Assert.True(detector.Due(100));
        Assert.Equal("otomatik ekran yazısı seyrekleşti: çözücü kareleri reddediyor (örnek aralığı 300 ms)", ScreenTextDetector.PaceLine(true));
        Assert.Equal("otomatik ekran yazısı normale döndü (örnek aralığı 100 ms)", ScreenTextDetector.PaceLine(false));
    }

    /// <summary>
    /// 1080p ve 4K karede bir örnek kare boyundan bağımsız, sabit sayıda nokta okur (karo başına Samples²). Süre yalnız
    /// günlüğe yazılır: duvar saati CI koşucusu yavaşken düşüyordu; tam çözünürlükte okumaya dönüş piksel sayısıyla yakalanır.
    /// </summary>
    [Fact]
    public void SampleOfA1080pFrameIsCheap()
    {
        const int expected = ScreenTextDetector.Columns * ScreenTextDetector.Rows * ScreenTextDetector.Samples * ScreenTextDetector.Samples;
        foreach (var (width, height) in new[] { (1920, 1080), (3840, 2160) })
        {
            var detector = new ScreenTextDetector();
            var frames = Enumerable.Range(0, 2).Select(seed => Scene(seed, (40, 40, 600, 160), width, height)).ToArray();
            var watch = Stopwatch.StartNew();
            for (var i = 0; i < 20; i++)
            {
                Assert.True(detector.Due(i * 100L));
                detector.Sample(frames[i % 2], i * 100L, None);
                Assert.Equal(expected, detector.LastPixelsRead);
            }
            output.WriteLine($"{width}x{height} örnek: {detector.LastPixelsRead} piksel, ortalama {watch.Elapsed.TotalMilliseconds / 20:0.000} ms (20 tekrar, yalnız bilgi)");
            Assert.True(expected * 6 < width * height);
        }
    }

    [Theory]
    [InlineData("$1,250", true)]
    [InlineData("12:45", true)]
    [InlineData("PAUSE", true)]
    [InlineData("HONOR", true)]
    [InlineData("LIQUOR STORE", true)]
    [InlineData("x3 Ammo", true)]
    [InlineData("Go to the Saloon.", false)]
    [InlineData("Follow Paulie to the car.", false)]
    [InlineData("Lamar has sent you a message.", false)]
    [InlineData("Press ✕ to open the map.", false)]
    public void NoiseRules(string text, bool noise) => Assert.Equal(noise, ScreenTextNoise.IsNoise(text));

    /// <summary>
    /// Menüde aynı sütundaki alt alta bileşenler arada bir boş karo satırı olsa da tek alandır (#1339: GTA 6 duraklatma
    /// menüsünün "Settings" satırı ayrı alana düşüp kendi başına altına yazılıyordu); iki boş satır ya da başka sütun ayrı
    /// kalır (Mac ve Android aynı).
    /// </summary>
    [Fact]
    public void MenuColumnMergesAcrossOneEmptyRow()
    {
        var column = ScreenTextDetector.MenuColumns([(new ScreenTextDetector.Cells(3, 5, 7, 11), [5 * 32 + 3]),
                                                     (new ScreenTextDetector.Cells(3, 13, 6, 13), [13 * 32 + 3])]);
        Assert.Equal(new ScreenTextDetector.Cells(3, 5, 7, 13), Assert.Single(column).Cells);
        var far = ScreenTextDetector.MenuColumns([(new ScreenTextDetector.Cells(3, 5, 7, 11), [5 * 32 + 3]),
                                                  (new ScreenTextDetector.Cells(3, 14, 6, 14), [14 * 32 + 3])]);
        Assert.Equal(2, far.Count);
        var other = ScreenTextDetector.MenuColumns([(new ScreenTextDetector.Cells(3, 5, 7, 11), [5 * 32 + 3]),
                                                    (new ScreenTextDetector.Cells(12, 13, 16, 13), [13 * 32 + 12])]);
        Assert.Equal(2, other.Count);
        // Ortalı başlık ve alt başlığı (tek satırlık iki bileşen, sol kenarları bir karo farklı) ayrı kalır.
        var titles = ScreenTextDetector.MenuColumns([(new ScreenTextDetector.Cells(13, 8, 18, 8), [8 * 32 + 13]),
                                                     (new ScreenTextDetector.Cells(14, 10, 17, 10), [10 * 32 + 14])]);
        Assert.Equal(2, titles.Count);
    }

    /// <summary>
    /// Menü şeridinin sekmeleri arasındaki seçili (renkli, aday olmayan) sekme alanı ortadan bölmez: aynı karo satırında
    /// iki boş karoya kadar aralıklı bileşenler birleşir (#859); başka satırdaki bileşen ayrı kalır.
    /// </summary>
    [Fact]
    public void TabsOnOneRowMergeAcrossTheSelectedTab()
    {
        var (row, _) = ScreenTextDetector.Merge([(new ScreenTextDetector.Cells(14, 1, 20, 1), [32 + 14]),
                                                  (new ScreenTextDetector.Cells(23, 1, 29, 1), [32 + 23])]);
        Assert.Equal(new ScreenTextDetector.Cells(14, 1, 29, 1), Assert.Single(row).Cells);
        var (apart, _) = ScreenTextDetector.Merge([(new ScreenTextDetector.Cells(14, 1, 20, 1), [32 + 14]),
                                                    (new ScreenTextDetector.Cells(24, 2, 29, 2), [64 + 24])]);
        Assert.Equal(2, apart.Count);
        // İki yanı da geniş sekmeler üç boş karoya kadar birleşir; tek karoluk etiketler (tekerlek menü) ayrı kalır.
        var (wide, _) = ScreenTextDetector.Merge([(new ScreenTextDetector.Cells(16, 1, 22, 1), [32 + 16]),
                                                   (new ScreenTextDetector.Cells(26, 1, 29, 1), [32 + 26])]);
        Assert.Equal(new ScreenTextDetector.Cells(16, 1, 29, 1), Assert.Single(wide).Cells);
        var (narrow, _) = ScreenTextDetector.Merge([(new ScreenTextDetector.Cells(4, 1, 4, 1), [32 + 4]),
                                                     (new ScreenTextDetector.Cells(8, 1, 8, 1), [32 + 8])]);
        Assert.Equal(2, narrow.Count);
    }

    /// <summary>
    /// #1268: menüde kontur yazı karosu (açık harf + koyu kontur, geri kalanı orta ton; GTA 6 haritasının tuş listesi) aday
    /// olur. Gerçek kare denemesi Mac'te (gta6-harita-kart.jpg) ve Android'de.
    /// </summary>
    [Fact]
    public void KonturYaziKarosu()
    {
        Assert.True(ScreenTextDetector.Outlined(48, 74));
        Assert.False(ScreenTextDetector.Outlined(8, 71));
        Assert.False(ScreenTextDetector.Outlined(0, 576));
        Assert.False(ScreenTextDetector.Outlined(400, 100));
    }

    /// <summary>
    /// X, beta.104 (üç kullanıcı): telefon açıkken sağ alttaki tuş çubuğu ("SCROLL / SEND / EXIT") çevrilmiyordu. Telefona
    /// değen alan atılır, telefonun dışındaki tuş çubuğu kalır (Mac/iPhone ve Android aynı).
    /// </summary>
    [Fact]
    public void TelefonAcikkenDisindakiIpuclariKalir()
    {
        var phone = new CropRegion(0.25, 0.85, 0.55, 0.75);
        WatchedArea Area(string id, double top, double bottom, double left, double right) =>
            new(id, ScreenTextDetector.AreaName, new CropRegion(top, bottom, left, right)) { Auto = true };
        IReadOnlyList<WatchedArea> areas =
        [
            Area("auto-1", 0.4, 0.5, 0.58, 0.72), Area("auto-2", 0.86, 0.9, 0.6, 0.7),
            Area("auto-3", 0.9, 0.96, 0.8, 0.97), Area("auto-4", 0.6, 0.75, 0.86, 0.97),
        ];
        Assert.Equal(["auto-3", "auto-4"], ScreenTextDetector.OutsidePhone(areas, phone).Select(area => area.Id));
        Assert.Equal(areas, ScreenTextDetector.OutsidePhone(areas, null));
        var padded = ScreenTextDetector.PaddedPhone(new CropRegion(0.01, 0.99, 0.5, 0.7));
        Assert.Equal(0, padded.Top);
        Assert.Equal(1, padded.Bottom);
        Assert.Equal(0.48, padded.Left, 9);
    }
}
