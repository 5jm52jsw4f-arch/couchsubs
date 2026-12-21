// SPDX-License-Identifier: AGPL-3.0-only


namespace CouchSubs.Shell.Tests;

/// <summary>#1910 (CS-3URWP2): Microsoft yenileme jetonunun kesin reddi yeniden giriş ister; geçici hatalar istemez.</summary>
public sealed class MicrosoftSignInTests
{
    /// <summary>Kullanıcının günlüğündeki köprü hatası (başlıklar kısaltıldı).</summary>
    private const string BridgeError = """
        Error fetching login.microsoftonline.com/consumers/oauth2/v2.0/token. Details:{
          "statuscode": 400,
          "headers": {
            "cache-control": "no-store, no-cache",
            "content-type": "application/json; charset=utf-8"
          },
          "body": "{\"error\":\"invalid_grant\",\"error_description\":\"AADSTS70000: The user could not be authenticated as the grant is expired. The user must sign in again. Trace ID: x\",\"error_codes\":[70000]}",
          "message": "Error fetching login.microsoftonline.com/consumers/oauth2/v2.0/token"
        }
        """;

    [Fact]
    public void ExpiredGrantFromTheBridgeAsksForSignIn() => Assert.True(MicrosoftSignIn.Expired(BridgeError));

    [Theory]
    [InlineData(400, """{"error":"invalid_grant","error_description":"AADSTS70000: The user must sign in again."}""", true)]
    [InlineData(400, """{"error":"invalid_request","error_description":"AADSTS700082: The refresh token has expired due to inactivity."}""", true)]
    [InlineData(401, """{"error":"interaction_required"}""", true)]
    [InlineData(500, """{"error":"invalid_grant"}""", false)]
    [InlineData(503, "", false)]
    [InlineData(429, """{"error":"temporarily_unavailable"}""", false)]
    [InlineData(0, "timeout", false)]
    [InlineData(400, """{"error":"invalid_scope"}""", false)]
    public void ClassifiesRefreshReplies(int status, string body, bool expired) => Assert.Equal(expired, MicrosoftSignIn.Expired(status, body));

    [Theory]
    [InlineData("Error fetching login.microsoftonline.com/consumers/oauth2/v2.0/token. Details:{ \"statuscode\": 503, \"body\": \"invalid_grant\" }")]
    [InlineData("The Xbox service didn't answer the 'start' request.")]
    [InlineData("connect ETIMEDOUT 40.126.31.1:443")]
    [InlineData("Error fetching login.microsoftonline.com/consumers/oauth2/v2.0/token. Details:{ \"statuscode\": 429 }")]
    [InlineData("")]
    [InlineData(null)]
    public void TemporaryErrorsKeepRetrying(string? message) => Assert.False(MicrosoftSignIn.Expired(message));

    [Fact]
    public void LogLineIsTheSameOnEveryPlatform() =>
        Assert.Equal("Xbox: Microsoft girişinin süresi doldu (invalid_grant), yeniden giriş gerekli", MicrosoftSignIn.LogLine);
}
