// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Az önce gösterilen satırın cümle sınırından kesilmiş önü ya da sonu yeni satır sayılmaz (GitHub #1735 g1406-1217). Kurallar
/// ortak deneme dosyasından (core/Tests/CouchSubsCoreTests/Fixtures/sentence-part.json; Mac SentencePartTests.swift ve Android
/// SentencePartTest.kt aynı dosyayı okur).
/// </summary>
public class SentencePartTests
{
    private static TextBox? Box(JsonElement value) =>
        value.ValueKind == JsonValueKind.Null ? null
            : new TextBox(value[0].GetDouble(), value[1].GetDouble(), value[2].GetDouble(), value[3].GetDouble());

    [Fact]
    public void SharedVectors()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("sentence-part.json")));
        var cases = fixture.RootElement.GetProperty("cases");
        Assert.True(cases.GetArrayLength() > 0);
        foreach (var vector in cases.EnumerateArray())
        {
            var actual = SentencePart.IsPartReread(vector.GetProperty("source").GetString()!, Box(vector.GetProperty("box")),
                vector.GetProperty("previous").GetString()!, Box(vector.GetProperty("previousBox")));
            Assert.True(vector.GetProperty("reread").GetBoolean() == actual, vector.GetProperty("name").GetString());
        }
    }

    /// <summary>Günlükteki sıra hatta: tam satır, sonu, tam satır, önü → yalnız tam satır çevrilir; ortalanmış ayrı "Really?" çevrilir.</summary>
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task PipelineDoesNotRetranslateHalfReads(bool hold)
    {
        var full = ("Really? We gotta go!", new TextBox(0.35, 0.85, 0.65, 0.90));
        var tail = ("We gotta go!", new TextBox(0.465, 0.85, 0.65, 0.90));
        var head = ("Really?", new TextBox(0.35, 0.85, 0.46, 0.90));
        var centered = ("Really?", new TextBox(0.445, 0.85, 0.555, 0.90));
        Assert.Equal(["Really? We gotta go!"], await Requested(hold, full, tail, full, head));
        Assert.Equal(["Really? We gotta go!", "Really?"], await Requested(hold, full, centered));
    }

    private static async Task<List<string>> Requested(bool hold, params (string Text, TextBox Box)[] reads)
    {
        long clock = 0;
        var frames = reads.SelectMany(read => Enumerable.Repeat(read, 4)).ToArray();
        var translator = new FakeTranslator();
        var pipeline = new SubtitlePipeline(new PartReader(frames), translator, new FakeSender(), clock: () => clock)
            { HoldWithoutPacks = hold };
        foreach (var _ in frames)
        {
            await pipeline.ProcessAsync(Frame.Blank(64, 64), new CropRegion());
            await pipeline.WaitForTranslationsAsync();
            clock += 150;
        }
        return translator.Requested;
    }

    private sealed class PartReader((string Text, TextBox Box)[] reads) : ITextReader
    {
        private readonly Queue<(string Text, TextBox Box)> queue = new(reads);
        public string Read(Frame image) => queue.Count == 0 ? "" : queue.Peek().Text;
        public Reading ReadLines(Frame image, bool deep)
        {
            if (queue.Count == 0) return Reading.FromText("");
            var (text, box) = queue.Dequeue();
            return new Reading([new TextLine(text, box)]);
        }
    }
}
