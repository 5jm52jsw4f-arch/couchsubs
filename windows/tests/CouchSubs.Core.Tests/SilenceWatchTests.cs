// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;
using CouchSubs.Core;

namespace CouchSubs.Core.Tests;

/// <summary>Sessizlik bekçisi (Mac SilenceWatchTests ve Android SilenceWatchTest ile aynı örnekler).</summary>
public class SilenceWatchTests
{
    [Theory]
    [InlineData("We should reach the lighthouse before dark.", true)]
    [InlineData("JASON: Get in the car", true)]
    [InlineData("Hey, look, we don't wanna get caught out here, man.", true)]
    [InlineData("I need 5 more minutes, okay?", true)]
    [InlineData("SETTINGS", false)]
    [InlineData("Search the camp for Donnie", false)]
    [InlineData("RETRY CHECKPOINT RESTART MISSION", false)]
    [InlineData("Okay.", false)]
    [InlineData("$1,250 in 3 days.", false)]
    [InlineData("Collect the packages", false)]
    [InlineData("LUREPREDATOR / L35₽", false)]
    public void OnlySpeechLikeLinesCount(string text, bool speech) => Assert.Equal(speech, SilenceWatch.IsSpeech(text));

    [Fact]
    public void FiresAfterTenSilentSecondsOncePerLineAndAtMostEveryTenSeconds()
    {
        var watch = new SilenceWatch();
        const string line = "We should reach the lighthouse before dark.";
        Assert.Null(watch.Due([line], 0));
        Assert.Null(watch.Due([line], 9_900));
        Assert.Equal(line, watch.Due([line], 10_000));
        watch.Fired(line, 10_000);
        // Aynı satır bir daha gönderilmez.
        Assert.Null(watch.Due([line], 20_000));
        const string next = "Don't let him see you, stay low.";
        Assert.Null(watch.Due([next], 21_000));
        Assert.Null(watch.Due([next], 30_000));
        Assert.Equal(next, watch.Due([next], 31_000));
        watch.Fired(next, 31_000);
        // Bir çeviri gönderildi: sessizlik yeniden başlar.
        watch.Sent();
        const string third = "Where the hell is Donnie now?";
        Assert.Null(watch.Due([third], 32_000));
        Assert.Null(watch.Due([third], 41_000));
        Assert.Equal(third, watch.Due([third], 42_000));
        // Konuşma kesilirse süre baştan başlar.
        var gap = new SilenceWatch();
        Assert.Null(gap.Due([line], 0));
        Assert.Null(gap.Due(["SETTINGS"], 5_000));
        Assert.Null(gap.Due([line], 6_000));
        Assert.Null(gap.Due([line], 15_000));
        Assert.Equal(line, gap.Due([line], 16_000));
    }

    /// <summary>
    /// Kâğıt yazısı (yükleme ekranı ipucu) sayılıp atılan satır bekçiye aday olmaz; aynı ekrandaki konuşma gönderilir (#1913;
    /// ortak deneme silence-paper.json, Mac ve Android aynı).
    /// </summary>
    [Fact]
    public void PaperTextIsNotForcedAsSubtitle()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("silence-paper.json")));
        var root = fixture.RootElement;
        string[] Strings(string name) => [.. root.GetProperty(name).EnumerateArray().Select(item => item.GetString()!)];
        var paperReads = Strings("paperReads");
        var later = Strings("later");
        var speech = root.GetProperty("speech").GetString()!;
        Assert.Equal(SilenceWatch.PaperHoldMs, root.GetProperty("paperHoldMs").GetInt32());

        var watch = new SilenceWatch();
        for (var t = 0; t <= 9_000; t += 1_000)
        {
            watch.Paper(paperReads, t);
            Assert.Null(watch.Due(later, t));
        }
        for (var t = 10_000; t <= 38_000; t += 1_000) Assert.Null(watch.Due(later, t));
        // Son atılıştan PaperHoldMs sonra bekçi yeniden korur (diyalog kaybolmasın).
        Assert.Null(watch.Due(later, 9_000 + SilenceWatch.PaperHoldMs + 1));
        Assert.NotNull(watch.Due(later, 19_000 + SilenceWatch.PaperHoldMs + 1));

        var mixed = new SilenceWatch();
        for (var t = 0; t <= 9_000; t += 1_000)
        {
            mixed.Paper(paperReads, t);
            Assert.Null(mixed.Due([.. later, speech], t));
        }
        Assert.Equal(speech, mixed.Due([.. later, speech], 10_000));

        // Oyunun altyazısı koyu yazı sayılınca kâğıt yazısı unutulur.
        var dark = new SilenceWatch();
        dark.Paper(paperReads, 0);
        dark.ForgetPaper();
        Assert.Null(dark.Due(later, 0));
        Assert.NotNull(dark.Due(later, 10_000));
    }
}
