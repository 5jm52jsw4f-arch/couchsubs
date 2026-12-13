// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Yazı tanımanın altyazıda yaptığı iki okuma hatası (GTA 6): Latin satırda tek tük Kiril/Yunan harf ve iki kez okunan
/// konuşan adı. Kurallar ortak deneme dosyasından (core/Tests/CouchSubsCoreTests/Fixtures/ocr-misreads.json; Mac
/// OcrMisreadTests.swift ve Android OcrMisreadTest.kt aynı dosyayı okur).
/// </summary>
public class OcrMisreadTests
{
    private static JsonElement Vectors(string name)
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("ocr-misreads.json")));
        return fixture.RootElement.GetProperty(name).Clone();
    }

    /// <summary>Adlardaki aksan ("César:", "But César, like…") bozuk okuma sayılmaz; gerçek çöp ("Yasmåfii?") bozuk (#1735 g1033).</summary>
    [Fact]
    public void AccentedNamesAreNotMisreads()
    {
        var pipeline = new SubtitlePipeline(new FakeReader([]), new FakeTranslator(), new FakeSender());
        var accents = Vectors("accents");
        foreach (var line in accents.GetProperty("clean").EnumerateArray())
            Assert.False(pipeline.LooksMisread(line.GetString()!), line.GetString());
        foreach (var line in accents.GetProperty("damaged").EnumerateArray())
            Assert.True(pipeline.LooksMisread(line.GetString()!), line.GetString());
    }

    /// <summary>
    /// Küçük harfli İspanyolca sözcükteki aksan ("espérate") OCR izi değil; "Cabrön" bekletilir ama okunur, çöp okunmaz
    /// (#1735 g1118).
    /// </summary>
    [Fact]
    public void ForeignWordsAreNotMisreads()
    {
        var pipeline = new SubtitlePipeline(new FakeReader([]), new FakeTranslator(), new FakeSender());
        var foreign = Vectors("foreign");
        foreach (var line in foreign.GetProperty("clean").EnumerateArray())
            Assert.False(pipeline.LooksMisread(line.GetString()!), line.GetString());
        Assert.True(PackFuzzy.Damaged("Cabrön! What's your deal?"));
        Assert.True(PackFuzzy.Readable("Cabrön! What's your deal?"));
        foreach (var line in foreign.GetProperty("dropped").EnumerateArray())
            Assert.False(PackFuzzy.Readable(line.GetString()!), line.GetString());
    }

    /// <summary>Küçük harfli sözcükteki aksan okunurlukta iz değil (#1816) ama bulanık paket aramasında izdir: OCR'ın aksanlı
    /// okuduğu İngilizce satır ("issüés") beta.126'daki gibi gevşek eşikle pakette bulunur (beta.127 gerilemesi).</summary>
    [Fact]
    public void AccentedMisreadsStayDamagedForPackSearch()
    {
        foreach (var line in Vectors("fuzzySearch").GetProperty("lines").EnumerateArray())
        {
            Assert.False(PackFuzzy.Damaged(line.GetString()!), line.GetString());
            Assert.True(PackFuzzy.SearchDamaged(line.GetString()!), line.GetString());
        }
        foreach (var line in Vectors("foreign").GetProperty("clean").EnumerateArray())
            Assert.True(PackFuzzy.SearchDamaged(line.GetString()!), line.GetString());
        foreach (var line in Vectors("accents").GetProperty("clean").EnumerateArray())
            Assert.False(PackFuzzy.SearchDamaged(line.GetString()!), line.GetString());
        foreach (var line in Vectors("accents").GetProperty("damaged").EnumerateArray())
            Assert.True(PackFuzzy.SearchDamaged(line.GetString()!), line.GetString());
    }

    [Fact]
    public void StrayLookalikeLettersBecomeLatin()
    {
        foreach (var vector in Vectors("latin").EnumerateArray())
            Assert.Equal(vector.GetProperty("out").GetString(), LatinLookalikes.Fold(vector.GetProperty("in").GetString()!));
    }

    /// <summary>Yazı tanımanın harf hataları (#1576 beta.121): sondaki ünlemin kesme okunuşu, "VV", "-r HE", bölünmüş "Y o".</summary>
    [Fact]
    public void LetterMisreadsAreRepaired()
    {
        foreach (var vector in Vectors("letters").EnumerateArray())
            Assert.Equal(vector.GetProperty("out").GetString(), OcrLetters.Repair(vector.GetProperty("in").GetString()!));
    }

    /// <summary>Ekran yazısında yalnız harf karışmaları düzelir (#1576 Mortal Shell II "NFW WEAPON ACQUIRED"); ünlem kuralı altyazıya özgü.</summary>
    [Fact]
    public void ScreenTextGetsOnlyLetterRepairs()
    {
        Assert.Equal("NEW WEAPON ACQUIRED", OcrLetters.RepairCaps("NFW WEAPON ACQUIRED"));
        Assert.Equal("YOU'RE NOT READY", OcrLetters.RepairCaps("YOU RE NOT READY"));
        Assert.Equal("Smash 'n' Grabs", OcrLetters.RepairCaps("Smash 'n' Grabs"));
        Assert.Equal("Watch your hands'", OcrLetters.RepairCaps("Watch your hands'"));
    }

    /// <summary>
    /// Eşya alma bildirimi altyazının başına yapışınca atılır (#1713 Dark Souls Remastered); tek başına bildirim, üç noktasız
    /// ya da küçük harfli sayı satırı dokunulmaz.
    /// </summary>
    [Fact]
    public void PickupNoticeIsCutFromSpeech()
    {
        Assert.Equal("...I would hate to harm you after death...So, go now...",
            OcrNoise.WithoutLeadingMark("5 Estus Flask...I would hate to harm you after death...So, go now..."));
        Assert.Equal("...Oh, and take this, too.", OcrNoise.WithoutLeadingMark("1 Undead Asylum F2 East Key ...Oh, and take this, too."));
        Assert.Equal("5 Estus Flask", OcrNoise.WithoutLeadingMark("5 Estus Flask"));
        Assert.Equal("3 men came...They took it all.", OcrNoise.WithoutLeadingMark("3 men came...They took it all."));
        Assert.Equal("2 Days Later. We found him.", OcrNoise.WithoutLeadingMark("2 Days Later. We found him."));
        Assert.Equal("5 Estus Flask...OK", OcrNoise.WithoutLeadingMark("5 Estus Flask...OK"));
    }

    [Fact]
    public void RepeatedSpeakerNameIsCollapsed()
    {
        foreach (var vector in Vectors("repeatedName").EnumerateArray())
            Assert.Equal(vector.GetProperty("out").GetString(),
                SpeakerPrefix.CollapsingRepeatedName(vector.GetProperty("in").GetString()!));
    }

    /// <summary>Altyazı hattı okumayı çevirmeden önce düzeltir: çevirmene adsız, Latin harfli cümle gider.</summary>
    [Fact]
    public async Task PipelineTranslatesTheCorrectedLine()
    {
        foreach (var vector in Vectors("pipeline").EnumerateArray())
        {
            long clock = 0;
            var frames = Enumerable.Repeat(vector.GetProperty("read").GetString()!, 6).ToArray();
            var translator = new FakeTranslator();
            var pipeline = new SubtitlePipeline(new FakeReader(frames), translator, new FakeSender(), clock: () => clock);
            foreach (var _ in frames)
            {
                await pipeline.ProcessAsync(Frame.Blank(64, 64), new CropRegion());
                await pipeline.WaitForTranslationsAsync();
                clock += 150;
            }
            Assert.Equal([vector.GetProperty("requested").GetString()!], translator.Requested);
        }
    }

    /// <summary>Aynı yerde art arda gelen bozuk okunuş az önce çevrilen satırın yerine yeniden çevrilmez (GTA 5, CS-5EVH2Y).</summary>
    [Fact]
    public async Task MisreadVariantIsNotTranslatedAgain()
    {
        foreach (var hold in new[] { false, true })
        foreach (var vector in Vectors("variants").EnumerateArray())
        {
            long clock = 0;
            var frames = vector.GetProperty("reads").EnumerateArray().SelectMany(read => Enumerable.Repeat(read.GetString()!, 4)).ToArray();
            var translator = new FakeTranslator();
            var pipeline = new SubtitlePipeline(new FakeReader(frames), translator, new FakeSender(), clock: () => clock)
                { HoldWithoutPacks = hold };
            foreach (var _ in frames)
            {
                await pipeline.ProcessAsync(Frame.Blank(64, 64), new CropRegion());
                await pipeline.WaitForTranslationsAsync();
                clock += 150;
            }
            Assert.Equal(vector.GetProperty("requested").EnumerateArray().Select(r => r.GetString()!).ToArray(), translator.Requested);
        }
    }
}
