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
}
