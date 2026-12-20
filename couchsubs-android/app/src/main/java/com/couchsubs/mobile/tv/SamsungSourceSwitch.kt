// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import kotlin.math.abs

/**
 * Samsung TV, CouchSubs TV uygulamasını açılır açılmaz kendi konsol girişine geçip arka plana atıyor mu (Anynet+ /
 * HDMI-CEC ya da Otomatik Kaynak Değiştirme).
 *
 * CS-NP2RR2 (iPhone 1.0.29, Samsung Tizen 3.0 2017, TV 0.9.146): TV uygulaması PS5'in HDMI girişini açıyor, ~1,8 sn sonra
 * TV kendisi PS5 girişine geçiyor ve uygulama arka plana düşüyordu ("hdmi open 1 (start)" → "hdmi open 2 (input changed)"
 * → "link drop (app hidden; open 2s, …)"). Telefon uygulamayı her seferinde yeniden açıyor, döngü dakikalarca sürüyordu.
 *
 * Uygulama açıldıktan en çok [SHORT_OPEN] sn sonra arka plana düşmesi [WINDOW] içinde [NEEDED] kez olursa döngü sayılır:
 * ana ekran Anynet+'ı kapatmayı söyler, günlüğe bir satır düşer ve bekçi TV uygulamasını son kısa düşüşten sonra
 * [REOPEN_EVERY] boyunca açmaz ([holdsOpen]). Uzun açık kalıp düşen uygulama döngüyü bitirir; "Otomatik açmayı dene" sıfırlar.
 * Mac/iPhone ve Windows'taki `SamsungSourceSwitch` ile aynı; ortak deneme dosyası fixtures/source-switch-loop.json.
 */
class SamsungSourceSwitch {
    private val drops = mutableListOf<Double>()
    private var lastShort: Double? = null
    private var looping = false

    /** TV'nin olay satırı (`GET /tvlog`, `m` ve `a` = kaç sn önce). Döngü bu satırla başladıysa true (bir kez). [now]: saniye. */
    @Synchronized
    fun note(event: String, age: String?, now: Double): Boolean {
        val open = hiddenAfter(event) ?: return false
        var at = now
        if (age != null && age.isNotEmpty() && age.length <= 6 && age.all { it in '0'..'9' }) at = now - age.toInt()
        if (open > SHORT_OPEN) {
            // Uygulama uzun açık kaldı: TV kendiliğinden kaynağa geçmiyor (ya da kullanıcı çıktı).
            drops.clear()
            lastShort = null
            looping = false
            return false
        }
        drops.removeAll { at - it > WINDOW || it - at > WINDOW }
        if (drops.any { abs(it - at) < DUPLICATE }) return false
        drops.add(at)
        lastShort = maxOf(lastShort ?: at, at)
        if (looping || drops.size < NEEDED) return false
        looping = true
        return true
    }

    /** Döngü tanındı ("Otomatik açmayı dene" ya da uzun açık kalan uygulama bitirene dek). */
    val isLooping: Boolean @Synchronized get() = looping

    /** Kısa düşüş sayısı (pencere içinde; günlük satırı için). */
    val count: Int @Synchronized get() = drops.size

    /** Bekçi TV uygulamasını şimdi açmasın mı: döngü tanındı ve son kısa düşüşün üstünden [REOPEN_EVERY] geçmedi. */
    @Synchronized
    fun holdsOpen(now: Double): Boolean {
        val last = lastShort ?: return false
        return looping && now - last < REOPEN_EVERY
    }

    /** "Otomatik açmayı dene": döngü unutulur, bekçi hemen açar. */
    @Synchronized
    fun reset() {
        drops.clear()
        lastShort = null
        looping = false
    }

    companion object {
        /** Uygulama en çok bu kadar saniye açık kalıp arka plana düştüyse kısa düşüş sayılır. */
        const val SHORT_OPEN = 3
        /** Kısa düşüşlerin sayıldığı pencere (saniye). */
        const val WINDOW = 120.0
        /** Pencerede bu kadar kısa düşüş döngü sayılır. */
        const val NEEDED = 2
        /** TV aynı düşüşü yeniden bağlanınca bir daha bildirebilir ("(11 sn önce)"); bu kadar yakın iki düşüş tek sayılır. */
        const val DUPLICATE = 6.0
        /** Son kısa düşüşten sonra bekçi TV uygulamasını bu kadar saniye açmaz. */
        const val REOPEN_EVERY = 300.0

        private const val PREFIX = "link drop (app hidden; open "

        /** "link drop (app hidden; open Ns, …)" için N; başka olaylarda ve açılış anı bilinmiyorsa ("open -") null. */
        fun hiddenAfter(event: String): Int? {
            if (!event.startsWith(PREFIX)) return null
            val rest = event.substring(PREFIX.length)
            val digits = rest.takeWhile { it in '0'..'9' }
            if (digits.isEmpty() || digits.length > 6 || !rest.substring(digits.length).startsWith("s")) return null
            return digits.toInt()
        }

        /** ceviri.log satırı (döngü tanınınca bir kez). */
        fun logLine(count: Int): String =
            "Samsung: TV uygulaması açıldıktan en çok $SHORT_OPEN sn sonra arka plana düştü (${(WINDOW / 60).toInt()} dk'da $count kez): " +
                "TV kendi konsol girişine geçiyor (Anynet+ / HDMI-CEC ya da Otomatik Kaynak Değiştirme); ana ekranda Anynet+ uyarısı, " +
                "otomatik açma ${(REOPEN_EVERY / 60).toInt()} dk'da bire indi"
    }
}
