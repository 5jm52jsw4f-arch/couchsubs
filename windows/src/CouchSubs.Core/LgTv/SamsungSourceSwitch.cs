// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core.LgTv;

/// <summary>
/// Samsung TV, CouchSubs TV uygulamasını açılır açılmaz kendi konsol girişine geçip arka plana atıyor mu (Anynet+ /
/// HDMI-CEC ya da Otomatik Kaynak Değiştirme).
/// <para>
/// CS-NP2RR2 (iPhone 1.0.29, Samsung Tizen 3.0 2017, TV 0.9.146): TV uygulaması PS5'in HDMI girişini açıyor, ~1,8 sn sonra
/// TV kendisi PS5 girişine geçiyor ve uygulama arka plana düşüyordu ("hdmi open 1 (start)" → "hdmi open 2 (input changed)"
/// → "link drop (app hidden; open 2s, …)"). Bekçi uygulamayı her seferinde yeniden açıyor, döngü dakikalarca sürüyordu.
/// </para>
/// <para>
/// Uygulama açıldıktan en çok <see cref="ShortOpen"/> sn sonra arka plana düşmesi <see cref="Window"/> içinde
/// <see cref="Needed"/> kez olursa döngü sayılır: ana ekran Anynet+'ı kapatmayı söyler, günlüğe bir satır düşer ve bekçi TV
/// uygulamasını son kısa düşüşten sonra <see cref="ReopenEvery"/> boyunca açmaz (<see cref="HoldsOpen"/>). Uzun açık kalıp
/// düşen uygulama döngüyü bitirir; "Otomatik açmayı dene" sıfırlar. Mac/iPhone ve Android'deki <c>SamsungSourceSwitch</c>
/// ile aynı; ortak deneme dosyası source-switch-loop.json.
/// </para>
/// </summary>
public sealed class SamsungSourceSwitch
{
    /// <summary>Uygulama en çok bu kadar saniye açık kalıp arka plana düştüyse kısa düşüş sayılır.</summary>
    public const int ShortOpen = 3;
    /// <summary>Kısa düşüşlerin sayıldığı pencere (saniye).</summary>
    public const double Window = 120;
    /// <summary>Pencerede bu kadar kısa düşüş döngü sayılır.</summary>
    public const int Needed = 2;
    /// <summary>TV aynı düşüşü yeniden bağlanınca bir daha bildirebilir ("(11 sn önce)"); bu kadar yakın iki düşüş tek sayılır.</summary>
    public const double Duplicate = 6;
    /// <summary>Son kısa düşüşten sonra bekçi TV uygulamasını bu kadar saniye açmaz.</summary>
    public const double ReopenEvery = 300;

    /// <summary>Ana ekrandaki uyarı (Localizable.xcstrings anahtarı; Mac, iPhone ve Android ile aynı).</summary>
    public const string Warning = "The TV switches to the PS5 input by itself and closes CouchSubs. On the TV, turn off Anynet+ (HDMI-CEC) in External Device Manager.";

    private const string Prefix = "link drop (app hidden; open ";
    private readonly object gate = new();
    private readonly List<double> drops = [];
    private double? lastShort;
    private bool looping;

    /// <summary>"link drop (app hidden; open Ns, …)" için N; başka olaylarda ve açılış anı bilinmiyorsa ("open -") null.</summary>
    public static int? HiddenAfter(string? text)
    {
        if (text is null || !text.StartsWith(Prefix, StringComparison.Ordinal)) return null;
        var rest = text[Prefix.Length..];
        var digits = 0;
        while (digits < rest.Length && rest[digits] is >= '0' and <= '9') digits++;
        if (digits == 0 || digits > 6 || digits >= rest.Length || rest[digits] != 's') return null;
        return int.Parse(rest[..digits], System.Globalization.CultureInfo.InvariantCulture);
    }

    /// <summary>TV'nin olay satırı (<c>GET /tvlog</c>, <c>m</c> ve <c>a</c> = kaç sn önce). Döngü bu satırla başladıysa true
    /// (bir kez). <paramref name="now"/>: saniye (duvar saati).</summary>
    public bool Note(string? text, string? age, double now)
    {
        if (HiddenAfter(text) is not { } open) return false;
        var at = now;
        if (!string.IsNullOrEmpty(age) && age.Length <= 6 && age.All(c => c is >= '0' and <= '9'))
            at = now - int.Parse(age, System.Globalization.CultureInfo.InvariantCulture);
        lock (gate)
        {
            if (open > ShortOpen)
            {
                // Uygulama uzun açık kaldı: TV kendiliğinden kaynağa geçmiyor (ya da kullanıcı çıktı).
                drops.Clear();
                lastShort = null;
                looping = false;
                return false;
            }
            drops.RemoveAll(t => at - t > Window || t - at > Window);
            if (drops.Any(t => Math.Abs(t - at) < Duplicate)) return false;
            drops.Add(at);
            lastShort = Math.Max(lastShort ?? at, at);
            if (looping || drops.Count < Needed) return false;
            looping = true;
            return true;
        }
    }

    /// <summary>Döngü tanındı ("Otomatik açmayı dene" ya da uzun açık kalan uygulama bitirene dek).</summary>
    public bool IsLooping { get { lock (gate) return looping; } }

    /// <summary>Kısa düşüş sayısı (pencere içinde; günlük satırı için).</summary>
    public int Count { get { lock (gate) return drops.Count; } }

    /// <summary>Bekçi TV uygulamasını şimdi açmasın mı: döngü tanındı ve son kısa düşüşün üstünden <see cref="ReopenEvery"/> geçmedi.</summary>
    public bool HoldsOpen(double now)
    {
        lock (gate) return looping && lastShort is { } last && now - last < ReopenEvery;
    }

    /// <summary>"Otomatik açmayı dene": döngü unutulur, bekçi hemen açar.</summary>
    public void Reset()
    {
        lock (gate)
        {
            drops.Clear();
            lastShort = null;
            looping = false;
        }
    }

    /// <summary>Duvar saati, saniye (Unix).</summary>
    public static double Now() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;

    /// <summary>subtitles.log satırı (döngü tanınınca bir kez).</summary>
    public static string LogLine(int count) =>
        $"Samsung: TV uygulaması açıldıktan en çok {ShortOpen} sn sonra arka plana düştü ({(int)(Window / 60)} dk'da {count} kez): " +
        "TV kendi konsol girişine geçiyor (Anynet+ / HDMI-CEC ya da Otomatik Kaynak Değiştirme); ana ekranda Anynet+ uyarısı, " +
        $"otomatik açma {(int)(ReopenEvery / 60)} dk'da bire indi";
}
