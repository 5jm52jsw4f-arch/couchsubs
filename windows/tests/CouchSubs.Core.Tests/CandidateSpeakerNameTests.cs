// SPDX-License-Identifier: AGPL-3.0-only

using CouchSubs.Core;

namespace CouchSubs.Core.Tests;

/// <summary>
/// GitHub #1887: Windows'un yazı tanımasında beyaz yazı süzgeci renkli konuşan adını siliyor, sözlük puanı adı saymadığı
/// için adsız okuma seçiliyordu; ad başka hazırlığın okumasından geri alınır.
/// </summary>
public class CandidateSpeakerNameTests
{
    private static readonly TextBox Body = new(0.20, 0.80, 0.80, 0.86);
    private static readonly TextBox WithName = new(0.14, 0.80, 0.80, 0.86);

    [Fact]
    public void NameIsTakenFromTheReadingThatKeptTheColoredName()
    {
        // GitHub #1887 ekran görüntüsündeki satır: "Andrea:" pembe, cümle beyaz.
        var white = new Reading([new TextLine("Across the street, there is a La Polilla Negra hold up.", Body)]);
        var raw = new Reading([new TextLine("Andrea: Across the street, there is a La Polilla Negra hold up.", WithName,
            Words: [new TextWord("Andrea:", new TextBox(0.14, 0.80, 0.19, 0.86)), new TextWord("Across", new TextBox(0.20, 0.80, 0.25, 0.86))])]);

        var restored = CandidateSpeakerName.Restore(white, [white, raw]);

        var line = Assert.Single(restored.Lines);
        Assert.Equal("Andrea: Across the street, there is a La Polilla Negra hold up.", line.Text);
        Assert.Equal(WithName, line.Box);
        Assert.Equal("Andrea", SpeakerPrefix.Parse(line.Text)?.Name);
    }

    [Fact]
    public void SmallMisreadInTheOtherPreparationStillMatches()
    {
        var white = new Reading([new TextLine("We need to get moving before the cops show up.", Body)]);
        var raw = new Reading([new TextLine("Jason: We need to get rnoving before the cops show up.", WithName)]);

        Assert.Equal("Jason: We need to get moving before the cops show up.", CandidateSpeakerName.Restore(white, [raw]).Text);
    }

    [Fact]
    public void NameReadAsASeparateLineOnTheSameRow()
    {
        var white = new Reading([new TextLine("Let's go, Lu.", Body)]);
        var raw = new Reading([
            new TextLine("Jason:", new TextBox(0.12, 0.80, 0.19, 0.86)),
            new TextLine("Let's go, Lu.", Body),
        ]);

        var line = Assert.Single(CandidateSpeakerName.Restore(white, [raw]).Lines);
        Assert.Equal("Jason: Let's go, Lu.", line.Text);
        Assert.Equal(0.12, line.Box!.Value.Left, 3);
    }

    [Fact]
    public void DifferentSentenceOrAnotherRowGetsNoName()
    {
        var white = new Reading([new TextLine("Across the street, there is a hold up.", Body)]);
        var otherSentence = new Reading([new TextLine("Andrea: I told you to wait in the car.", WithName)]);
        var otherRow = new Reading([new TextLine("Andrea: Across the street, there is a hold up.", new TextBox(0.14, 0.60, 0.80, 0.66))]);

        Assert.Same(white, CandidateSpeakerName.Restore(white, [otherSentence, otherRow]));
    }

    [Fact]
    public void LinesThatAlreadyHaveANameOrAreTooShortStayAsTheyAre()
    {
        var named = new Reading([new TextLine("Lucia: Hey, babe.", WithName)]);
        Assert.Same(named, CandidateSpeakerName.Restore(named, [new Reading([new TextLine("Jason: Hey, babe.", WithName)])]));

        var single = new Reading([new TextLine("Hey!", Body)]);
        Assert.Same(single, CandidateSpeakerName.Restore(single, [new Reading([new TextLine("Lucia: Hey!", WithName)])]));
    }

    [Fact]
    public void TitlesThatLookLikeNamesAreNotAdded()
    {
        var white = new Reading([new TextLine("Go to the marked location.", Body)]);
        var raw = new Reading([new TextLine("Objective: Go to the marked location.", WithName)]);

        Assert.Same(white, CandidateSpeakerName.Restore(white, [raw]));
    }

    /// <summary>
    /// #1735 g1211-1220 (Windows beta.131, GTA 6): "Jason: What's up?" gösterildikten sonra başka hazırlık adı "JIA:" okudu,
    /// satır başka konuşanın repliği sayılıp yeniden çevrildi; "I-I: How about Los Santos?", "Li Itia: Hoo, wow." da TV'ye gitti.
    /// </summary>
    [Theory]
    [InlineData("JIA: What's up?")]
    [InlineData("I-I: How about Los Santos?")]
    [InlineData("Li Itia: Hoo, wow, look at this.")]
    [InlineData("They: Keep your hands up.")]
    public void GarbledNamesAreNotRestored(string other)
    {
        var body = other[(other.IndexOf(':') + 2)..];
        var white = new Reading([new TextLine(body, Body)]);
        Assert.Same(white, CandidateSpeakerName.Restore(white, [new Reading([new TextLine(other, WithName)])]));
    }

    [Theory]
    [InlineData("Jason")]
    [InlineData("JASON")]
    [InlineData("Dre'Quan")]
    [InlineData("Cop")]
    [InlineData("Andrés")]
    [InlineData("Uncle Bob")]
    public void CleanNamesAreRestored(string name)
    {
        Assert.True(CandidateSpeakerName.IsPlausibleName(name));
        var white = new Reading([new TextLine("Keep your hands where I can see them.", Body)]);
        var raw = new Reading([new TextLine($"{name}: Keep your hands where I can see them.", WithName)]);
        Assert.Equal($"{name}: Keep your hands where I can see them.", CandidateSpeakerName.Restore(white, [raw]).Text);
    }

    [Fact]
    public void GarbledNameInOnePreparationDoesNotHideTheCleanOne()
    {
        var white = new Reading([new TextLine("What's up?", Body)]);
        var shadow = new Reading([new TextLine("JIA: What's up?", WithName)]);
        var raw = new Reading([new TextLine("Jason: What's up?", WithName)]);

        Assert.Equal("Jason: What's up?", CandidateSpeakerName.Restore(white, [shadow, raw]).Text);
    }

    [Fact]
    public void PreparationsThatDisagreeKeepTheMostReadName()
    {
        var white = new Reading([new TextLine("We need to go now.", Body)]);
        var a = new Reading([new TextLine("Lucas: We need to go now.", WithName)]);
        var b = new Reading([new TextLine("Lucia: We need to go now.", WithName)]);
        var c = new Reading([new TextLine("Lucia: We need to go now.", WithName)]);

        Assert.Equal("Lucia: We need to go now.", CandidateSpeakerName.Restore(white, [a, b, c]).Text);
    }

    /// <summary>
    /// #1717 (Xbox, GTA 6): oyun iki konuşanın satırını tek kutuda gösteriyor ("You look beautiful!" / "Thanks, sweetheart.
    /// He'll call you."). Ad yalnız kendi satırına eklenir; ikinci satır ancak kendi adı okunursa adlanır, ilk konuşanın adı
    /// ona geçmez.
    /// </summary>
    [Fact]
    public void EachRowOfATwoSpeakerBlockKeepsItsOwnName()
    {
        var top = new TextBox(0.20, 0.80, 0.70, 0.84);
        var bottom = new TextBox(0.22, 0.85, 0.78, 0.89);
        var white = new Reading([
            new TextLine("You look beautiful!", top),
            new TextLine("Thanks, sweetheart. He'll call you.", bottom),
        ]);
        var onlyFirst = new Reading([
            new TextLine("Valentina: You look beautiful!", new TextBox(0.12, 0.80, 0.70, 0.84)),
            new TextLine("Thanks, sweetheart. He'll call you.", bottom),
        ]);

        var restored = CandidateSpeakerName.Restore(white, [onlyFirst]);
        Assert.Equal(["Valentina: You look beautiful!", "Thanks, sweetheart. He'll call you."], restored.Lines.Select(line => line.Text));

        var both = new Reading([
            new TextLine("Valentina: You look beautiful!", new TextBox(0.12, 0.80, 0.70, 0.84)),
            new TextLine("Lucia: Thanks, sweetheart. He'll call you.", new TextBox(0.15, 0.85, 0.78, 0.89)),
        ]);
        restored = CandidateSpeakerName.Restore(white, [both]);
        Assert.Equal(["Valentina: You look beautiful!", "Lucia: Thanks, sweetheart. He'll call you."], restored.Lines.Select(line => line.Text));
    }

    [Fact]
    public void FirstSpeakersNameDoesNotMoveToTheSecondRow()
    {
        // Başka hazırlık ikinci satırın cümlesini birinci satırın hizasında okusa da ad ancak aynı hizadaki satıra geçer.
        var top = new TextBox(0.20, 0.80, 0.70, 0.84);
        var bottom = new TextBox(0.22, 0.85, 0.78, 0.89);
        var white = new Reading([
            new TextLine("You look beautiful!", top),
            new TextLine("Thanks, sweetheart. He'll call you.", bottom),
        ]);
        var shifted = new Reading([new TextLine("Valentina: Thanks, sweetheart. He'll call you.", new TextBox(0.12, 0.80, 0.78, 0.84))]);

        Assert.Same(white, CandidateSpeakerName.Restore(white, [shifted]));
    }

    [Fact]
    public void RowWithoutItsGarbledNameIsTheSameLineAsTheNamedOneJustShown()
    {
        // Geri alınmayan bozuk addan sonra satır adsız kalır; hat onu az önce gösterilen adlı repliğin okunuşu sayar.
        Assert.True(SubtitlePipeline.IsShortenedReread("What's up?", "Jason: What's up?"));
    }
}
