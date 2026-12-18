// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Shell.Tests;

/// <summary>Açık kalan Xbox oturumunun kimliği uygulama yeniden açılınca da bilinir (#1876; iPhone/Mac ve Android testleriyle aynı).</summary>
public class XboxOpenSessionTests
{
    private string? disk;
    private XboxOpenSession Make() => new(() => disk, id => disk = id);

    [Fact]
    public void SessionLeftOpenIsKnownAfterRestart()
    {
        Make().Opened("a");
        Assert.Equal("a", Make().Leftover);
    }

    [Fact]
    public void ClosedSessionIsForgotten()
    {
        var session = Make();
        session.Opened("a");
        session.Closed("a");
        Assert.Null(session.Leftover);
        Assert.Null(disk);
    }

    [Fact]
    public void LateCloseOfThePreviousSessionKeepsTheNewOne()
    {
        var session = Make();
        session.Opened("a");
        session.Opened("b");
        session.Closed("a");
        Assert.Equal("b", session.Leftover);
    }

    /// Xbox kapatılan oturumun kimliğini yeni oturuma yeniden verebilir (#1679 günlüğü).
    [Fact]
    public void SameIdCanBeOpenedAgain()
    {
        var session = Make();
        session.Opened("a");
        session.Closed("a");
        session.Opened("a");
        Assert.Equal("a", session.Leftover);
    }

    [Fact]
    public void LockedFileDoesNotStopTheStream()
    {
        var session = new XboxOpenSession(() => throw new IOException(), _ => throw new IOException());
        session.Opened("a");
        session.Closed("a");
        Assert.Null(session.Leftover);
    }
}
