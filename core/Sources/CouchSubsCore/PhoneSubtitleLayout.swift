// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// "Bu telefonda" altyazı ekranında parmakla verilen yer ve yazı boyu (kalıcı; TV'nin yazı boyuna dokunmaz). Yer, altyazının
/// varsayılan yerinden ekran yüksekliğine oranla kaydırmadır (negatif: yukarı). Android: PhoneSubtitleLayout.kt.
public enum PhoneSubtitleLayout {
    public static let smallestScale = 0.6
    public static let largestScale = 2.0
    /// Altyazı ekranın en çok bu oranı kadar yukarı ya da aşağı kaydırılır (yazı ekrandan çıkmaz).
    public static let largestOffset = 0.4

    public static func clampScale(_ scale: Double) -> Double {
        scale.isFinite && scale > 0 ? min(largestScale, max(smallestScale, scale)) : 1
    }

    public static func clampOffset(_ offset: Double) -> Double {
        offset.isFinite ? min(largestOffset, max(-largestOffset, offset)) : 0
    }

    /// Sürükleme bitince yeni yer: `moved` parmağın gittiği yol (nokta), `height` ekran yüksekliği.
    public static func offset(from start: Double, moved: Double, height: Double) -> Double {
        guard height.isFinite, height > 0, moved.isFinite else { return clampOffset(start) }
        return clampOffset(start + moved / height)
    }

    /// İki parmakla büyütüp küçültme: `magnification` hareketin çarpanı (1: değişmedi).
    public static func scale(from start: Double, magnification: Double) -> Double {
        guard magnification.isFinite, magnification > 0 else { return clampScale(start) }
        return clampScale(start * magnification)
    }

    /// Ekrana sığmayan altyazı en çok bu çarpana kadar küçülür.
    public static let smallestFit = 0.3

    /// Altyazı ekrana sığmıyorsa yazı boyu çarpanı (#1903): `measure` çarpana göre yazının yüksekliği, `area` kullanılabilir
    /// yükseklik. Sığıyorsa 1; sığmıyorsa sığana dek küçülür (satırlar yeniden bölündüğü için birkaç kez ölçülür).
    /// Android: PhoneSubtitleLayout.fitScale.
    public static func fitScale(area: Double, measure: (Double) -> Double) -> Double {
        guard area.isFinite, area > 0 else { return 1 }
        var factor = 1.0
        for _ in 0..<8 {
            let height = measure(factor)
            if !height.isFinite || height <= area { return factor }
            let next = max(smallestFit, factor * area / height * 0.98)
            if next >= factor { return factor }
            factor = next
        }
        return factor
    }

    /// Parmakla verilen kaydırmanın (`desired`, nokta) sınırı: kaydırmasız yeri `top`...`bottom` olan altyazı `area`
    /// yüksekliğindeki ekrandan çıkmaz (#1903); ekrandan uzunsa üst kenarı ekranın üstüne oturur. Android: PhoneSubtitleLayout.shift.
    public static func shift(_ desired: Double, top: Double, bottom: Double, area: Double) -> Double {
        guard area.isFinite, area > 0, top.isFinite, bottom.isFinite else { return desired.isFinite ? desired : 0 }
        if bottom - top >= area { return -top }
        let wanted = desired.isFinite ? desired : 0
        return min(area - bottom, max(-top, wanted))
    }
}
