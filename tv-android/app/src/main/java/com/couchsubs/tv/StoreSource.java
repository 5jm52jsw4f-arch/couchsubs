// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.tv;

import android.content.Context;
import android.content.pm.InstallSourceInfo;
import android.content.pm.PackageManager;
import android.os.Build;

/**
 * TV uygulaması Google Play'den mi kuruldu (kurucusu com.android.vending). Play kopyası Google'ın imzasıyla imzalıdır; telefon
 * ya da bilgisayar onun üstüne APK kuramaz, güncellemesi TV'deki Play Store'dan yapılır (22 Ara). Play paketi (BuildConfig
 * OVERLAY_MODE false) yalnız Play'den gelir; kurucu okunamazsa ona bakılır.
 */
final class StoreSource {
    static final String PLAY_STORE = "com.android.vending";

    private StoreSource() {}

    static boolean of(Context context) {
        String installer = installer(context);
        if (installer != null) return isPlay(installer);
        return !BuildConfig.OVERLAY_MODE;
    }

    /** Kurucu paket adı Google Play mi. */
    static boolean isPlay(String installer) {
        return PLAY_STORE.equals(installer);
    }

    @SuppressWarnings("deprecation")
    private static String installer(Context context) {
        try {
            PackageManager pm = context.getPackageManager();
            if (Build.VERSION.SDK_INT >= 30) {
                InstallSourceInfo info = pm.getInstallSourceInfo(context.getPackageName());
                return info.getInstallingPackageName();
            }
            return pm.getInstallerPackageName(context.getPackageName());
        } catch (Exception e) {
            return null;
        }
    }
}
