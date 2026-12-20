// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * "Bu telefonda" altyazı ekranında parmakla verilen yer ve yazı boyu (kalıcı; TV'nin yazı boyuna dokunmaz). Yer, altyazının
 * varsayılan yerinden ekran yüksekliğine oranla kaydırmadır (negatif: yukarı). iPhone: PhoneSubtitleLayout.swift.
 */
object PhoneSubtitleLayout {
    const val SMALLEST_SCALE = 0.6f
    const val LARGEST_SCALE = 2.0f
    /** Altyazı ekranın en çok bu oranı kadar yukarı ya da aşağı kaydırılır (yazı ekrandan çıkmaz). */
    const val LARGEST_OFFSET = 0.4f

    fun clampScale(scale: Float): Float = if (scale.isFinite() && scale > 0f) scale.coerceIn(SMALLEST_SCALE, LARGEST_SCALE) else 1f

    fun clampOffset(offset: Float): Float = if (offset.isFinite()) offset.coerceIn(-LARGEST_OFFSET, LARGEST_OFFSET) else 0f

    /** Sürükleme: [moved] parmağın gittiği yol (piksel), [height] ekran yüksekliği (piksel). */
    fun offset(start: Float, moved: Float, height: Float): Float =
        if (!height.isFinite() || height <= 0f || !moved.isFinite()) clampOffset(start) else clampOffset(start + moved / height)

    /** İki parmakla büyütüp küçültme: [zoom] hareketin çarpanı (1: değişmedi). */
    fun scale(start: Float, zoom: Float): Float =
        if (!zoom.isFinite() || zoom <= 0f) clampScale(start) else clampScale(start * zoom)

    /** Ekrana sığmayan altyazı en çok bu çarpana kadar küçülür. */
    const val SMALLEST_FIT = 0.3f

    /**
     * Altyazı ekrana sığmıyorsa yazı boyu çarpanı (#1903): [measure] çarpana göre yazının yüksekliği, [area] kullanılabilir
     * yükseklik (ipucu satırının yeri dahil, tüm ekran). Sığıyorsa 1; sığmıyorsa sığana dek küçülür (satırlar yeniden
     * bölündüğü için birkaç kez ölçülür). Eskiden büyük yazı ve uzun çeviri alanın altında kesiliyordu.
     */
    fun fitScale(area: Float, measure: (Float) -> Float): Float {
        if (!area.isFinite() || area <= 0f) return 1f
        var factor = 1f
        repeat(8) {
            val height = measure(factor)
            if (!height.isFinite() || height <= area) return factor
            val next = maxOf(SMALLEST_FIT, factor * area / height * 0.98f)
            if (next >= factor) return factor
            factor = next
        }
        return factor
    }

    /**
     * Parmakla verilen kaydırmanın ([desired], piksel) sınırı: kaydırmasız yeri [top]..[bottom] olan altyazı [area]
     * yüksekliğindeki ekrandan çıkmaz (#1903). Eskiden yukarı taşınmış uzun altyazının altı ekranın içinde kesiliyordu.
     * Altyazı ekrandan uzunsa üst kenarı ekranın üstüne oturur.
     */
    fun shift(desired: Float, top: Float, bottom: Float, area: Float): Float {
        if (!area.isFinite() || area <= 0f || !top.isFinite() || !bottom.isFinite()) return if (desired.isFinite()) desired else 0f
        if (bottom - top >= area) return -top
        val wanted = if (desired.isFinite()) desired else 0f
        return wanted.coerceIn(-top, area - bottom)
    }
}
