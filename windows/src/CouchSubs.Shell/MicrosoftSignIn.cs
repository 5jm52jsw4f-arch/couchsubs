// SPDX-License-Identifier: AGPL-3.0-only

using CouchSubs.Core;

namespace CouchSubs.Shell;

/// <summary>
/// Microsoft yenileme jetonunun kesin reddi (#1910, CS-3URWP2): Xbox köprüsü jetonu yenilerken Microsoft "invalid_grant,
/// AADSTS70000: the grant is expired, the user must sign in again" diyor. Eskiden "Xbox yayını kapattı, yeniden
/// bağlanılıyor" deniyor, boşuna yeniden bağlanılıyor ve giriş istenmiyordu. Artık yeniden denenmez, kayıtlı jeton silinir,
/// ana ekranda yeniden giriş istenir. Geçici hatalar (zaman aşımı, 5xx, 429) bu sınıfa girmez. Mac/iPhone ve Android
/// <c>MicrosoftSignIn</c> ile aynı kural ve aynı günlük satırı.
/// </summary>
public static class MicrosoftSignIn
{
    /// <summary>Günlük satırı (dört platformda aynı).</summary>
    public const string LogLine = "Xbox: Microsoft girişinin süresi doldu (invalid_grant), yeniden giriş gerekli";

    /// <summary>Ekran metni (Mac kataloğunda Türkçesi var).</summary>
    public const string MessageKey = "Your Microsoft sign-in expired. Sign in again in Settings › Devices › Xbox and connection › Microsoft Account.";

    /// <summary>Microsoft'un "yeniden giriş yapın" dediği hata kodları ve metinleri (AADSTS70000 izin süresi doldu, 70008
    /// süresi dolmuş/iptal edilmiş jeton, 700082 kullanılmadan süresi dolan yenileme jetonu, 700084 tek sayfalık uygulama jetonu).</summary>
    private static readonly string[] Markers =
        ["invalid_grant", "aadsts70000", "aadsts70008", "aadsts700082", "aadsts700084", "must sign in again", "interaction_required"];

    /// <summary>Jeton yenileme yanıtı kesin "yeniden giriş" mi: yalnız 400/401 ve gövdede yukarıdaki işaretlerden biri.</summary>
    public static bool Expired(int status, string? body)
    {
        if (status is not (400 or 401) || string.IsNullOrEmpty(body)) return false;
        return Markers.Any(marker => body.Contains(marker, StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>
    /// Köprünün hata iletisi (xal-node: <c>Error fetching login.microsoftonline.com/…/token. Details:{ "statuscode": 400, …
    /// "body": "{\"error\":\"invalid_grant\",…}" }</c>) yenileme jetonunun kesin reddi mi. Durum kodu iletide yoksa
    /// (ayrıntısız hata) yalnız Microsoft giriş adresiyle birlikte işaretler aranır.
    /// </summary>
    public static bool Expired(string? message)
    {
        if (string.IsNullOrEmpty(message)) return false;
        var status = System.Text.RegularExpressions.Regex.Match(message, "\"?statuscode\"?\\s*:\\s*(\\d{3})", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (status.Success) return Expired(int.Parse(status.Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture), message);
        return (message.Contains("login.microsoftonline.com", StringComparison.OrdinalIgnoreCase)
                || message.Contains("login.live.com", StringComparison.OrdinalIgnoreCase))
            && Markers.Any(marker => message.Contains(marker, StringComparison.OrdinalIgnoreCase));
    }

    public static string Message(Localizer text) => text[MessageKey];
}
