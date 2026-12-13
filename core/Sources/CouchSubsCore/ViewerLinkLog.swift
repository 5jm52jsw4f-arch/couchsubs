// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// İzleyici (OBS katmanı `/obs`, ikinci ekran / tarayıcı `/view`) bağlantılarının günlük satırları (CS-JVARMM). Eskiden
/// yalnız TV bağlantısı günlüğe yazılıyordu; "altyazı OBS'e gitmiyor" bildiriminde OBS'in hiç bağlanıp bağlanmadığı
/// görünmüyordu. Satır türü (`obs` / `viewer`), adresin yalnız yerel/uzak olduğu ve bağlantının ne kadar açık kaldığını
/// yazar; adresin kendisi yazılmaz. Aynı türden ve aynı yerden gelen izleyici `window` içinde yeniden bağlanırsa satır
/// yazılmaz, sayılır; sonraki yazılan bağlanma satırı kaç tanesinin atlandığını söyler (OBS sahneler arasında gezerken
/// kaynağı yeniden yükler). Windows ve Android ile aynı metin ve kural.
public final class ViewerLinkLog: @unchecked Sendable {
    /// Aynı izleyicinin bağlanma satırları arasındaki en kısa süre (ms).
    public static let windowMs = 60_000

    private let lock = NSLock()
    private var last: [String: (at: Int, skipped: Int)] = [:]

    public init() {}

    /// Altyazı sunucusu uygulama açılınca açılsın mı: altyazı OBS'e gidiyor ya da bu kurulumda OBS / ikinci ekran daha önce
    /// bağlandı. Yoksa sunucu eskisi gibi ilk "Başlat"ta ya da bir TV işleminde açılır.
    public static func startsServerAtLaunch(outputIsObs: Bool, viewerSeen: Bool) -> Bool { outputIsObs || viewerSeen }

    /// Sorgudaki `viewer` değerinden tür: `obs` ya da `viewer` (ikinci ekran, tarayıcı).
    public static func kind(_ parameter: String?) -> String { parameter == "obs" ? "obs" : "viewer" }

    /// Uzak adres bu cihaz mı (Network.framework'ün yazdığı biçimde: `127.0.0.1`, `::1`, `::ffff:127.0.0.1`, `%` bölgeli).
    public static func isLocal(peer: String) -> Bool {
        var host = peer.lowercased()
        if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasPrefix("::ffff:") { host = String(host.dropFirst(7)) }
        return host == "::1" || host == "localhost" || host.hasPrefix("127.")
    }

    private static func place(_ local: Bool) -> String { local ? "yerel" : "uzak" }

    /// İzleyici bağlandı: yazılacak satır ya da (aynı izleyici `windowMs` içinde yeniden bağlandıysa) nil. `nowMs`: tekdüze saat.
    public func opened(kind: String, local: Bool, nowMs: Int) -> String? {
        let key = kind + "|" + Self.place(local)
        lock.lock()
        defer { lock.unlock() }
        if let seen = last[key], nowMs - seen.at < Self.windowMs {
            last[key] = (seen.at, seen.skipped + 1)
            return nil
        }
        let skipped = last[key]?.skipped ?? 0
        last[key] = (nowMs, 0)
        return Self.openedLine(kind: kind, local: local, skipped: skipped)
    }

    public static func openedLine(kind: String, local: Bool, skipped: Int) -> String {
        "İzleyici bağlandı (\(kind), \(place(local)))" + (skipped > 0 ? "; arada \(skipped) yeniden bağlanma yazılmadı" : "")
    }

    /// Kopma satırı yazılır mı: bağlanma satırı yazıldıysa ya da bağlantı `windowMs`'den uzun açık kaldıysa (seyreltilen hızlı
    /// yeniden bağlanmalar sessiz kalır, uzun süren bağlantının kopması görünür).
    public static func logsClose(openedLogged: Bool, openSeconds: Int) -> Bool { openedLogged || openSeconds >= windowMs / 1000 }

    /// İzleyici koptu ya da kapatıldı.
    public static func closedLine(kind: String, local: Bool, why: String, openSeconds: Int) -> String {
        "İzleyici koptu (\(kind), \(place(local)), \(why)): \(max(openSeconds, 0)) sn açıktı"
    }
}
