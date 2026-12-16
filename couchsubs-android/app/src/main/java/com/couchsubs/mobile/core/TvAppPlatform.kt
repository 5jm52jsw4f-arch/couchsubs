// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

/**
 * TV uygulamasının çalıştığı TV sistemi; altyazı akışına (`/events`) bağlanan isteğin `User-Agent` başlığından okunur
 * (Mac/iPhone `TVAppPlatform`, Windows `TvAppPlatforms` ile aynı kural). Her TV uygulaması sürümü bu başlığı gönderir: Tizen
 * "(SMART-TV; Linux; Tizen 4.0)", webOS "(Web0S; Linux/SmartTV)", Android TV WebView "(Linux; Android 11; …)".
 */
enum class TvAppPlatform(val code: String, val label: String) {
    TIZEN("tizen", "Samsung/Tizen"),
    WEB_OS("webos", "LG/webOS"),
    ANDROID("android", "Android TV");

    companion object {
        /** Başlıktan TV sistemi; tanınmazsa null. */
        fun of(userAgent: String?): TvAppPlatform? {
            val agent = userAgent?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
            return when {
                "tizen" in agent -> TIZEN
                "web0s" in agent || "webos" in agent || "netcast" in agent -> WEB_OS
                "android" in agent -> ANDROID
                else -> null
            }
        }

        fun label(platform: TvAppPlatform?) = platform?.label ?: "bilinmiyor"

        private val platforms = mutableMapOf<String, TvAppPlatform?>()

        /** Bu adresten altyazı akışına bağlanan TV uygulamasının başlığı (sunucu yazar). Tanınmayan başlık eski bilgiyi siler. */
        @Synchronized fun record(host: String, userAgent: String?) {
            val key = host.trim()
            if (key.isNotEmpty()) platforms[key] = of(userAgent)
        }

        /** Bu adresten bağlanan TV uygulamasının sistemi; bilinmiyorsa null. */
        @Synchronized fun platformOf(host: String): TvAppPlatform? = platforms[host.trim()]
    }
}
