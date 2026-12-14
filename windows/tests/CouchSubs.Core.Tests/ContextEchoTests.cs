// SPDX-License-Identifier: AGPL-3.0-only

using System.Text.Json;

namespace CouchSubs.Core.Tests;

/// <summary>
/// DeepL'in çok kısa satıra bağlamdaki öteki konuşmanın çevirisini döndürdüğü yanıt tanınır (GitHub #1735 g1605,
/// "Giorgio!"). Kurallar ortak deneme dosyasından (core/Tests/CouchSubsCoreTests/Fixtures/context-echo.json; Mac
/// ContextEchoTests.swift ve Android ContextEchoTest.kt aynı dosyayı okur).
/// </summary>
public class ContextEchoTests
{
    [Fact]
    public void Fixture()
    {
        using var fixture = JsonDocument.Parse(File.ReadAllText(PackFixtures.Path("context-echo.json")));
        foreach (var vector in fixture.RootElement.GetProperty("cases").EnumerateArray())
        {
            var source = vector.GetProperty("source").GetString()!;
            var translation = vector.GetProperty("translation").GetString()!;
            Assert.True(vector.GetProperty("suspect").GetBoolean() == ContextEcho.IsSuspect(source, translation),
                $"{source} → {translation}");
        }
    }
}
