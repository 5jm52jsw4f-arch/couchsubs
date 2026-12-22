// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.tv;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/** Play'den kurulan TV uygulaması akışta store=play bildirir; ADB ile kurulan APK bildirmez (22 Ara). */
public class StoreSourceTest {
    @Test
    public void onlyGooglePlayIsPlay() {
        assertTrue(StoreSource.isPlay("com.android.vending"));
        assertFalse(StoreSource.isPlay("com.android.shell"));
        assertFalse(StoreSource.isPlay("com.android.packageinstaller"));
        assertFalse(StoreSource.isPlay(""));
    }
}
