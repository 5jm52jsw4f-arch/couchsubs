// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Microsoft yenileme jetonunun kesin reddi (#1910): jeton süresi dolmuş ya da geçersiz, kullanıcı yeniden giriş yapmalı.
/// Yeniden bağlanmak aynı yere çıkar; kayıtlı jeton silinir, ana ekranda giriş istenir. Geçici hatalar (zaman aşımı, 5xx,
/// 429) bu sınıfa girmez. Windows `MicrosoftSignIn` ve Android `MicrosoftSignIn` ile aynı kural ve aynı günlük satırı.
public enum MicrosoftSignIn {
    /// Hata ayrıntısı (oturum bunu görünce günlüğe tek satır yazar, yeniden denemez).
    public static let expiredDetail = "Microsoft girişinin süresi doldu (invalid_grant), yeniden giriş gerekli"
    /// Günlük satırı (dört platformda aynı).
    public static let logLine = "Xbox: " + expiredDetail

    /// Microsoft'un "yeniden giriş yapın" dediği hata kodları ve metinleri (AADSTS70000 izin süresi doldu, 70008 süresi
    /// dolmuş/iptal edilmiş jeton, 700082 kullanılmadan süresi dolan yenileme jetonu, 700084 tek sayfalık uygulama jetonu).
    static let markers = ["invalid_grant", "aadsts70000", "aadsts70008", "aadsts700082", "aadsts700084",
                          "must sign in again", "interaction_required"]

    /// Jeton yenileme yanıtı kesin "yeniden giriş" mi: yalnız 400/401 ve gövdede yukarıdaki işaretlerden biri.
    public static func expired(status: Int, body: String) -> Bool {
        guard status == 400 || status == 401 else { return false }
        let text = body.lowercased()
        return markers.contains { text.contains($0) }
    }
}
