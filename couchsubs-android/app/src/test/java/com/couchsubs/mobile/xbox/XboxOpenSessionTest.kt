// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.xbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Açık kalan Xbox oturumunun kimliği uygulama yeniden açılınca da bilinir (#1876; iPhone/Mac ve Windows testleriyle aynı). */
class XboxOpenSessionTest {
    private var disk: String? = null
    private fun make() = XboxOpenSession({ disk }, { disk = it })

    @Test fun sessionLeftOpenIsKnownAfterRestart() {
        make().opened("a")
        assertEquals("a", make().leftover)
    }

    @Test fun closedSessionIsForgotten() {
        val session = make()
        session.opened("a")
        session.closed("a")
        assertNull(session.leftover)
        assertNull(disk)
    }

    @Test fun lateCloseOfThePreviousSessionKeepsTheNewOne() {
        val session = make()
        session.opened("a")
        session.opened("b")
        session.closed("a")
        assertEquals("b", session.leftover)
    }

    /** Xbox kapatılan oturumun kimliğini yeni oturuma yeniden verebilir (#1679 günlüğü). */
    @Test fun sameIdCanBeOpenedAgain() {
        val session = make()
        session.opened("a")
        session.closed("a")
        session.opened("a")
        assertEquals("a", session.leftover)
    }

    @Test fun brokenStoreDoesNotStopTheStream() {
        val session = XboxOpenSession({ error("keystore") }, { error("keystore") })
        session.opened("a")
        session.closed("a")
        assertNull(session.leftover)
    }
}
