// SPDX-License-Identifier: AGPL-3.0-only

/// Android TV / Google TV kurulum ekranının yolları (22 Ara). Önerilen yol TV'nin kendi Play Store'u: kullanıcı CouchSubs'ı TV'de
/// aratıp kurar, geliştirici seçenekleriyle uğraşmaz; güncellemeleri Play getirir. Hata ayıklamayla (ADB) kurma ikinci yoldur:
/// Play Store'u olmayan TV'ler, Katman modu (yalnız bu APK'da) ve telefonun TV uygulamasını kendisi açması için. Android'deki
/// AndroidTvSetup ile aynı kural.
enum AndroidTVSetup {
    /// Hata ayıklama bölümü açık mı başlasın: ana ekrandaki "TV uygulamasını güncelle"den gelindiyse ya da bu telefon TV
    /// uygulamasını daha önce hata ayıklamayla kurduysa eski akış sürer; yoksa Play Store yolu.
    static func opensDebugPath(fromUpdate: Bool, hasInstalledTV: Bool) -> Bool { fromUpdate || hasInstalledTV }
}
