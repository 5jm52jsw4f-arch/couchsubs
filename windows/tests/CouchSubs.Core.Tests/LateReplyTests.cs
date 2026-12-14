// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;

namespace CouchSubs.Core.Tests;

/// <summary>
/// Ekrandaki altyazının altına sonradan gelen başka konuşanın satırı üstteki cümleye eklenmez (GitHub #1735 g1250/g1317).
/// Kurallar ortak deneme dosyasından (core/Tests/CouchSubsCoreTests/Fixtures/late-reply.json; Mac LateReplyTests.swift ve
/// Android LateReplyTest.kt aynı dosyayı okur).
/// </summary>
public class LateReplyTests
{
    private static JsonElement Vectors(string name)
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("late-reply.json")));
        return fixture.RootElement.GetProperty(name).Clone();
    }

    [Fact]
    public void HeadLines()
    {
        foreach (var vector in Vectors("cases").EnumerateArray())
        {
            var head = vector.GetProperty("head");
            int? expected = head.ValueKind == JsonValueKind.Null ? null : head.GetInt32();
            var source = vector.GetProperty("source").GetString()!;
            Assert.True(expected == LateReply.HeadLines(source, vector.GetProperty("shown").GetString()!), source);
        }
    }

    [Fact]
    public void Parts()
    {
        foreach (var vector in Vectors("parts").EnumerateArray())
        {
            var parts = LateReply.Parts(vector.GetProperty("input").GetString()!, vector.GetProperty("head").GetInt32());
            Assert.Equal(vector.GetProperty("upper").GetString(), parts?.Head);
            Assert.Equal(vector.GetProperty("lower").GetString(), parts?.Tail);
        }
    }

    [Fact]
    public async Task TranslatesTheTwoSpeakersApart()
    {
        var asked = new List<string>();
        const string text = "Possible suspects spotted leaving Peacock Bay,\nNo. But it's not like she has a lot of options.";
        var result = await LateReply.TranslateAsync(text, 1, sentence =>
        {
            asked.Add(sentence);
            return Task.FromResult($"<{sentence}>");
        });
        Assert.Equal(["Possible suspects spotted leaving Peacock Bay,", "No. But it's not like she has a lot of options."], asked);
        Assert.Equal("<Possible suspects spotted leaving Peacock Bay,>\n<No. But it's not like she has a lot of options.>", result);
        Assert.Equal($"<{text}>", await LateReply.TranslateAsync(text, null, sentence => Task.FromResult($"<{sentence}>")));
    }
}
