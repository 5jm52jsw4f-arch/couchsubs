// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;

namespace CouchSubs.Core.Tests;

/// <summary>
/// İki altyazı kartına bölünen cümle birlikte çevrilir (GitHub #1735 g1126). Kurallar ortak deneme dosyasından
/// (core/Tests/CouchSubsCoreTests/Fixtures/card-continuation.json; Mac CardContinuationTests.swift ve Android
/// CardContinuationTest.kt aynı dosyayı okur).
/// </summary>
public class CardContinuationTests
{
    private static readonly Frame Image = Frame.Blank(64, 64);

    [Fact]
    public void LeadIn()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("card-continuation.json")));
        foreach (var vector in fixture.RootElement.GetProperty("cases").EnumerateArray())
        {
            var source = vector.GetProperty("source").GetString()!;
            Assert.True(vector.GetProperty("leadIn").GetString() == CardContinuation.LeadIn(source, vector.GetProperty("shown").GetString()!), source);
        }
    }

    [Fact]
    public void CardText()
    {
        Assert.Equal("Niko: I haven't killed anybody since 2012.", CardContinuation.CardText("Niko: since 2012.", "I haven't killed anybody"));
        Assert.Equal("since 2012.", CardContinuation.CardText("since 2012.", null));
    }

    /// <summary>Çeviriyi kaynaktan ayrı tutar (kaynağa benzeyen çeviri "zaten hedef dilde" sayılıp elenmesin).</summary>
    private sealed class NumberingTranslator : ITextTranslator
    {
        public List<string> Requested { get; } = [];
        public Task<string> TranslateAsync(string text, CancellationToken cancellationToken = default)
        {
            lock (Requested) Requested.Add(text);
            return Task.FromResult($"Çeviri {Requested.Count}.");
        }
    }

    private static async Task<(NumberingTranslator Translator, FakeSender Sender)> Replay(string[] cards, int gap = 150)
    {
        var frames = cards.SelectMany(card => new[] { card, card, card, "" }).ToArray();
        var translator = new NumberingTranslator();
        var sender = new FakeSender();
        long clock = 0;
        var pipeline = new SubtitlePipeline(new FakeReader(frames), translator, sender, clock: () => clock)
            { HoldWithoutPacks = false, LooksMisread = _ => false };
        foreach (var frame in frames)
        {
            await pipeline.ProcessAsync(Image, new CropRegion());
            await pipeline.WaitForTranslationsAsync();
            clock += frame.Length == 0 ? gap : 150;
        }
        return (translator, sender);
    }

    /// <summary>Niko sahnesi (g1126): ikinci kart cümlenin tamamıyla çevrilir; başka konuşanın kartı ve geç gelen kart birleşmez.</summary>
    [Fact]
    public async Task SecondCardIsTranslatedWithTheFirst()
    {
        var (translator, sender) = await Replay(["Niko: I haven't killed anybody", "Niko: since 2012."]);
        Assert.Equal(["I haven't killed anybody", "I haven't killed anybody since 2012."], translator.Requested);
        Assert.Equal(["Niko: Çeviri 1.", "Niko: Çeviri 2."], sender.Sent);

        var (other, _) = await Replay(["Niko: I haven't killed anybody", "Giorgio: since 2012."]);
        Assert.Equal(["I haven't killed anybody", "since 2012."], other.Requested);

        var (late, _) = await Replay(["I haven't killed anybody", "since 2012."], gap: 5000);
        Assert.Equal(["I haven't killed anybody", "since 2012."], late.Requested);
    }
}
