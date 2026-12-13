// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import java.net.InetAddress

/**
 * İzleyici (OBS katmanı `/obs`, ikinci ekran / tarayıcı `/view`) bağlantılarının günlük satırları (CS-JVARMM). Eskiden
 * yalnız TV bağlantısı günlüğe yazılıyordu; "altyazı OBS'e gitmiyor" bildiriminde OBS'in hiç bağlanıp bağlanmadığı
 * görünmüyordu. Satır türü (`obs` / `viewer`), adresin yalnız yerel/uzak olduğu ve bağlantının ne kadar açık kaldığını
 * yazar; adresin kendisi yazılmaz. Aynı türden ve aynı yerden gelen izleyici [WINDOW_MS] içinde yeniden bağlanırsa satır
 * yazılmaz, sayılır; sonraki yazılan bağlanma satırı kaç tanesinin atlandığını söyler. Mac/iPhone ve Windows ile aynı
 * metin ve kural. Telefonda altyazı sunucusu çeviriyle açılır (pil, ısı); açılışta açılma yalnız Mac ve Windows'ta.
 */
class ViewerLinkLog {
    private val last = HashMap<String, Pair<Long, Int>>()

    /** İzleyici bağlandı: yazılacak satır ya da (aynı izleyici [WINDOW_MS] içinde yeniden bağlandıysa) null. */
    fun opened(kind: String, local: Boolean, nowMs: Long): String? = synchronized(last) {
        val key = kind + "|" + place(local)
        val seen = last[key]
        if (seen != null && nowMs - seen.first < WINDOW_MS) {
            last[key] = seen.first to seen.second + 1
            return null
        }
        last[key] = nowMs to 0
        openedLine(kind, local, seen?.second ?: 0)
    }

    companion object {
        /** Aynı izleyicinin bağlanma satırları arasındaki en kısa süre. */
        const val WINDOW_MS = 60_000L

        /** Altyazı sunucusu uygulama açılınca açılsın mı (Mac ve Windows; telefon kullanmaz, kural aynı kalsın diye burada). */
        fun startsServerAtLaunch(outputIsObs: Boolean, viewerSeen: Boolean): Boolean = outputIsObs || viewerSeen

        /** Sorgudaki `viewer` değerinden tür: `obs` ya da `viewer` (ikinci ekran, tarayıcı). */
        fun kind(parameter: String?): String = if (parameter == "obs") "obs" else "viewer"

        /** Uzak adres bu cihaz mı (yerel) yoksa ağdaki başka bir cihaz mı (uzak). */
        fun isLocal(address: InetAddress?): Boolean = address?.isLoopbackAddress == true

        private fun place(local: Boolean) = if (local) "yerel" else "uzak"

        fun openedLine(kind: String, local: Boolean, skipped: Int): String =
            "İzleyici bağlandı ($kind, ${place(local)})" + if (skipped > 0) "; arada $skipped yeniden bağlanma yazılmadı" else ""

        /** Kopma satırı yazılır mı: bağlanma satırı yazıldıysa ya da bağlantı [WINDOW_MS]'den uzun açık kaldıysa. */
        fun logsClose(openedLogged: Boolean, openSeconds: Long): Boolean = openedLogged || openSeconds >= WINDOW_MS / 1000

        /** İzleyici koptu ya da kapatıldı. */
        fun closedLine(kind: String, local: Boolean, why: String, openSeconds: Long): String =
            "İzleyici koptu ($kind, ${place(local)}, $why): ${maxOf(openSeconds, 0)} sn açıktı"
    }
}
