// SPDX-License-Identifier: AGPL-3.0-only

using System.Runtime.CompilerServices;
using System.Text.Json;
using CouchSubs.Core;

namespace CouchSubs.Translation.Tests;

/// <summary>
/// Dil notu ("In Italian:") konuşan adı değildir, cümleyle çevrilir ve ad olarak korunmaz (#1735). Ortak deneme dosyası
/// core/Tests/CouchSubsCoreTests/Fixtures/language-note.json; Mac/iPhone LanguageNoteTests.swift, Android LanguageNoteTest.kt.
/// </summary>
public class LanguageNoteTests
{
    private static string Fixture([CallerFilePath] string source = "") =>
        Path.GetFullPath(Path.Combine(Path.GetDirectoryName(source)!, "..", "..", "..", "core", "Tests", "CouchSubsCoreTests", "Fixtures", "language-note.json"));

    [Fact]
    public void LanguageNoteIsNotASpeakerLabel()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(Fixture()));
        foreach (var item in fixture.RootElement.GetProperty("split").EnumerateArray())
        {
            var line = item.GetProperty("line").GetString()!;
            var rendered = string.Concat(SubtitleSegmenter.Split(line).Select(p => p.Translate ? $"[{p.Text}]" : p.Text));
            Assert.Equal(item.GetProperty("out").GetString(), rendered);
        }
        foreach (var item in fixture.RootElement.GetProperty("protectable").EnumerateArray())
        {
            var words = item.GetProperty("words").EnumerateArray().Select(w => w.GetString()!).ToList();
            Assert.Equal(words, SpeakerNameGuard.Protectable(item.GetProperty("name").GetString()!));
        }
    }
}
