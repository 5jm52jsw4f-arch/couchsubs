// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv.android

/**
 * Android TV / Google TV kurulum ekranının yolları (22 Ara). Önerilen yol TV'nin kendi Play Store'u: kullanıcı CouchSubs'ı
 * TV'de aratıp kurar, geliştirici seçenekleriyle uğraşmaz; güncellemeleri Play getirir. Hata ayıklamayla (ADB) kurma ikinci
 * yoldur: Play Store'u olmayan TV'ler, Katman modu (yalnız bu APK'da) ve telefonun TV uygulamasını kendisi açması için.
 * iPhone'daki AndroidTVSetup ile aynı kural.
 */
object AndroidTvSetup {
    /**
     * Hata ayıklama bölümü açık mı başlasın: ana ekrandaki "TV uygulamasını güncelle"den gelindiyse ([fromUpdate]) ya da bu
     * telefon TV uygulamasını daha önce hata ayıklamayla kurduysa ([hasInstalledTv]) eski akış sürer; yoksa Play Store yolu.
     */
    fun opensDebugPath(fromUpdate: Boolean, hasInstalledTv: Boolean): Boolean = fromUpdate || hasInstalledTv
}
