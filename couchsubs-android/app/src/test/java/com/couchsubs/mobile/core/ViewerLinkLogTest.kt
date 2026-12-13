// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import java.net.InetAddress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** İzleyici (OBS, ikinci ekran) bağlantı satırları (CS-JVARMM). Mac/iPhone ve Windows ile aynı metin ve kural. */
class ViewerLinkLogTest {
    @Test fun linesNameKindPlaceAndDuration() {
        assertEquals("İzleyici bağlandı (obs, yerel)", ViewerLinkLog.openedLine("obs", true, 0))
        assertEquals("İzleyici bağlandı (viewer, uzak); arada 3 yeniden bağlanma yazılmadı", ViewerLinkLog.openedLine("viewer", false, 3))
        assertEquals("İzleyici koptu (obs, yerel, izleyici kapattı): 125 sn açıktı",
            ViewerLinkLog.closedLine("obs", true, "izleyici kapattı", 125))
        assertEquals("obs", ViewerLinkLog.kind("obs"))
        assertEquals("viewer", ViewerLinkLog.kind(SecondScreen.VIEWER))
        assertTrue(ViewerLinkLog.isLocal(InetAddress.getByName("127.0.0.1")))
        assertTrue(ViewerLinkLog.isLocal(InetAddress.getByName("::1")))
        assertFalse(ViewerLinkLog.isLocal(InetAddress.getByName("192.168.1.20")))
        assertFalse(ViewerLinkLog.isLocal(null))
    }

    @Test fun quickReconnectsAreThinnedAndCountedPerViewer() {
        val log = ViewerLinkLog()
        assertEquals("İzleyici bağlandı (obs, yerel)", log.opened("obs", true, 1_000))
        // Aynı izleyici bir dakika içinde yeniden bağlandı: yazılmaz.
        assertNull(log.opened("obs", true, 5_000))
        assertNull(log.opened("obs", true, 60_999))
        // Başka tür ya da başka yer ayrı sayılır.
        assertEquals("İzleyici bağlandı (viewer, yerel)", log.opened("viewer", true, 6_000))
        assertEquals("İzleyici bağlandı (obs, uzak)", log.opened("obs", false, 7_000))
        // Bir dakika geçti: yazılır, atlananların sayısıyla.
        assertEquals("İzleyici bağlandı (obs, yerel); arada 2 yeniden bağlanma yazılmadı", log.opened("obs", true, 61_000))
        assertEquals("İzleyici bağlandı (obs, yerel)", log.opened("obs", true, 200_000))
        assertFalse(ViewerLinkLog.logsClose(false, 10))
        assertTrue(ViewerLinkLog.logsClose(false, 60))
        assertTrue(ViewerLinkLog.logsClose(true, 0))
    }

    @Test fun serverStartsAtLaunchOnlyForObsOrASeenViewer() {
        assertFalse(ViewerLinkLog.startsServerAtLaunch(outputIsObs = false, viewerSeen = false))
        assertTrue(ViewerLinkLog.startsServerAtLaunch(outputIsObs = true, viewerSeen = false))
        assertTrue(ViewerLinkLog.startsServerAtLaunch(outputIsObs = false, viewerSeen = true))
    }
}
