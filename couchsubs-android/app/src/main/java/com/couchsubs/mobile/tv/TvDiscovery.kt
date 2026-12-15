// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv

import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.net.URL

enum class TvBrand { LG, SAMSUNG, ANDROID_TV }

/**
 * Ağda bulunan (ya da kayıtlı) TV. [uuid]: cihazın kalıcı kimliği (SSDP USN / cihaz tanımı UDN, Samsung `device.id`,
 * Android TV'de Google Cast UDN); [mac]: biliniyorsa MAC adresi (Samsung `wifiMac`). Modem TV'ye yeni adres verince TV
 * bununla tanınır ([TvIdentity.locate]); eski kayıtlarda yoktur.
 */
data class FoundTv(val name: String, val host: String, val brand: TvBrand, val uuid: String? = null, val mac: String? = null)

/**
 * Ev ağındaki TV'leri SSDP ile bulur (Windows: LgDiscovery / SamsungTv, aynı arama hedefleri). Telefon TV'yi denetlemez:
 * CouchSubs TV uygulaması açılınca ağı tarar ve telefondaki altyazı sunucusunu kendisi bulur (`/hello`). Bu liste
 * kullanıcıya hangi TV'nin görüldüğünü gösterir; Android TV'ler DIAL üzerinden görünür.
 */
object TvDiscovery {
    private val targets = mapOf(
        "urn:lge-com:service:webos-second-screen:1" to TvBrand.LG,
        "urn:samsung.com:device:RemoteControlReceiver:1" to TvBrand.SAMSUNG,
        "urn:dial-multiscreen-org:service:dial:1" to TvBrand.ANDROID_TV,
    )

    /** Yedek arama: webOS 3.x (2017) LG TV'ler ikinci ekran hedefine cevap vermiyor, "ssdp:all"a veriyor (#498). */
    private const val ALL_TARGET = "ssdp:all"

    /**
     * SSDP yanıtından (adres, marka); hedeflerden biri değilse null. Kendini LG webOS TV olarak tanıtan her yanıt
     * (bkz. [isLgHeader]) LG sayılır: "ssdp:all" aramasında eski LG'ler yalnız böyle görünür.
     */
    fun parse(response: String): Pair<String, TvBrand>? {
        var location: String? = null
        var brand: TvBrand? = null
        var lg = false
        var samsung = false
        for (line in response.split("\r\n")) {
            val colon = line.indexOf(':')
            if (colon < 0) continue
            val name = line.substring(0, colon).trim().uppercase()
            val value = line.substring(colon + 1).trim()
            if (name == "LOCATION") location = value
            if (name == "ST" || name == "NT") targets[value]?.let { brand = it }
            if (name !in setOf("ST", "NT", "USN", "SERVER")) continue
            // Sorulan hedefin adı (".../webos-second-screen", "samsung.com") başlıktan çıkarılarak bakılır: yalnız hedefi
            // geri söyleyen yanıt marka kanıtı değildir.
            val own = targets.keys.fold(value) { text, target -> text.replace(target, "") }
            if (isLgHeader(own)) lg = true
            if ("samsung" in own.lowercase()) samsung = true
        }
        val url = location?.let { runCatching { URL(it) }.getOrNull() } ?: return null
        // Bazı cihazların UPnP yığını her M-SEARCH'e sorulan hedefi aynen yazıp cevap veriyor: Android TV LG (ve Samsung)
        // listesine düşüyor, DIAL'dan gelen Android TV'yi de eziyordu (Mac'te "LG TV — 192.168.1.133", Toshiba Android
        // TV). LG yanıtı webOS başlığı ya da webOS'un 1990 portu, Samsung yanıtı Samsung başlığı ya da 7676 portu taşımalı.
        if (lg) brand = TvBrand.LG
        else if (brand == TvBrand.LG && url.port != 1990) brand = null
        if (brand == TvBrand.SAMSUNG && !samsung && url.port != 7676) brand = null
        // Samsung Tizen TV'ler de DIAL'a yanıt veriyor (YouTube/Netflix için); Samsung başlığı taşıyan DIAL yanıtı Android
        // TV değil Samsung'dur. CS-WPZ6CY (#1862, Tizen 4.0 UE55NU7300): Samsung hedefine yanıt gelmeyince TV listede
        // "Android TV" görünüyor, seçilince kayıt Android TV oluyordu; "TV uygulamasını güncelle" Android TV kurulumunu
        // (5555) açıyor, Samsung TV'nin yeni adresi (#1863) hiç denenmiyordu.
        if (brand == TvBrand.ANDROID_TV && samsung && !lg) brand = TvBrand.SAMSUNG
        return brand?.let { url.host to it }
    }

    /**
     * LG webOS TV'nin SSDP başlığı mı: sunucu adında "webOS" (webOS 3: "... LGE WebOS TV ...") ya da cihaz kimliğinde
     * "LGTV" (webOS 3: "uuid:LGTV2017..."). Windows/Mac: LgDiscovery, aynı kural.
     */
    fun isLgHeader(value: String): Boolean {
        val text = value.lowercase()
        return "webos" in text || "lgtv" in text
    }

    /** Ağda arar (bloklar, ~[timeoutMs]); aynı adreste LG/Samsung, DIAL'dan önce gelir. */
    fun search(timeoutMs: Int = 3000): List<FoundTv> {
        val found = linkedMapOf<String, Pair<TvBrand, String?>>()
        val usn = mutableMapOf<String, String>()
        DatagramSocket().use { socket ->
            socket.soTimeout = 300
            val group = InetAddress.getByName("239.255.255.250")
            repeat(2) {
                for (target in targets.keys + ALL_TARGET) {
                    val request = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: $target\r\n\r\n"
                    val bytes = request.toByteArray(Charsets.US_ASCII)
                    socket.send(DatagramPacket(bytes, bytes.size, group, 1900))
                }
            }
            val deadline = System.currentTimeMillis() + timeoutMs
            val buffer = ByteArray(4096)
            while (System.currentTimeMillis() < deadline) {
                val packet = DatagramPacket(buffer, buffer.size)
                try {
                    socket.receive(packet)
                } catch (error: SocketTimeoutException) {
                    continue
                }
                val text = String(packet.data, 0, packet.length, Charsets.UTF_8)
                val (host, brand) = parse(text) ?: continue
                val location = text.split("\r\n").firstOrNull { it.startsWith("LOCATION:", ignoreCase = true) }?.substringAfter(':')?.trim()
                val existing = found[host]
                // Samsung'un kendi hedefinin (7676) yanıtı DIAL'dan tanınan Samsung'un yerine geçer (kimliği oradan gelir).
                val betterSamsung = existing?.first == TvBrand.SAMSUNG && brand == TvBrand.SAMSUNG &&
                    existing.second?.let(::isDialLocation) == true && location?.let(::isDialLocation) == false
                if (existing == null || existing.first == TvBrand.ANDROID_TV || betterSamsung) {
                    found[host] = brand to location
                    TvIdentity.uuidFromSsdp(text)?.let { usn[host] = it }
                }
            }
        }
        return found.map { (host, value) ->
            // Kimlik: cihaz tanımındaki UDN (Android TV'de DIAL adresi Google Cast'in tanımıdır), yoksa SSDP USN.
            val xml = description(value.second)
            val name = xml?.substringAfter("<friendlyName>", "")?.substringBefore("</friendlyName>")?.takeIf { it.isNotBlank() }
            // Başlıksız DIAL yanıtı da cihaz tanımında üreticisi Samsung ise Samsung TV'dir (bkz. [parse], CS-WPZ6CY).
            val brand = if (value.first == TvBrand.ANDROID_TV && isSamsungDescription(xml)) TvBrand.SAMSUNG else value.first
            // DIAL'dan tanınan Samsung'un UDN'si 8001'deki `device.id` ile aynı olmayabilir: kimlik 8001'den öğrenilir
            // (yanlış UUID kayıtlı TV'nin yeni adresini "kimlik eşleşmedi" diye reddettirirdi).
            val uuid = if (brand == TvBrand.SAMSUNG && value.second?.let(::isDialLocation) == true) null
                else TvIdentity.uuidFromDescription(xml) ?: usn[host]
            FoundTv(name ?: defaultName(brand), host, brand, uuid)
        }
    }

    /** UPnP cihaz tanımında üretici Samsung mı (`<manufacturer>Samsung Electronics</manufacturer>`). */
    fun isSamsungDescription(xml: String?): Boolean {
        xml ?: return false
        val maker = xml.substringAfter("<manufacturer>", "").substringBefore("</manufacturer>")
        return "samsung" in maker.lowercase()
    }

    /** Samsung'un DIAL yanıtı mı (RemoteControlReceiver 7676'dadır). */
    private fun isDialLocation(location: String): Boolean = runCatching { URL(location).port != 7676 }.getOrDefault(true)

    private fun defaultName(brand: TvBrand) = when (brand) {
        TvBrand.LG -> "LG TV"
        TvBrand.SAMSUNG -> "Samsung TV"
        TvBrand.ANDROID_TV -> "Android TV"
    }

    /** Cihaz tanımı (ad: "[LG] webOS TV UK7550", kimlik: UDN); okunamazsa null. */
    private fun description(location: String?): String? {
        location ?: return null
        return try {
            val connection = URL(location).openConnection() as HttpURLConnection
            connection.connectTimeout = 1500
            connection.readTimeout = 1500
            val xml = connection.inputStream.use { String(it.readBytes(), Charsets.UTF_8) }
            connection.disconnect()
            xml
        } catch (error: Exception) {
            null
        }
    }
}
