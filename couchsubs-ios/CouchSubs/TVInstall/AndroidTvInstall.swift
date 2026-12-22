// SPDX-License-Identifier: AGPL-3.0-only
// Android'deki tv/android (AdbConnection.kt, AdbTls.kt, AdbPairing.kt, AndroidTvInstaller.kt) Swift karşılığı.
// Protokol: AOSP packages/modules/adb (protocol.txt, pairing_connection). Google'ın adb aracı dağıtılmaz.

import CryptoKit
import CouchSubsCore
import Foundation

enum AndroidInstallError: Equatable, Sendable {
    /// TV yanıt vermedi ya da ağ hata ayıklaması kapalı.
    case unreachable
    /// TV'de "hata ayıklamaya izin verilsin mi" sorusu onaylanmadı.
    case notApproved
    /// Kablosuz hata ayıklama portu bu telefonu tanımıyor: önce eşleme kodu ile eşlenmeli.
    case notPaired
    case pairingFailed
    /// TV'deki kopya başka anahtarla imzalı (ör. Google Play'den); kullanıcı onaylarsa kaldırılır.
    case replaceNeeded
    case notEnoughSpace, installFailed, connectionLost, packageMissing
    /// TV'de com.couchsubs.tv adıyla başka bir uygulama kurulu (imza sertifikası bizim değil); kullanıcı onaylamadan
    /// kaldırılmaz.
    case foreignApp
}

struct AndroidInstallFailure: Error, CustomStringConvertible {
    let error: AndroidInstallError
    var detail: String?
    var installedFromPlay = false
    var description: String { detail.map { "\(error): \($0)" } ?? "\(error)" }
}

/// ADB istemcisi: bağlantı, RSA kimlik doğrulama (TV'de onay sorusu), kablosuz hata ayıklamada TLS ve kanallar.
final class AdbConnection: WireConnection {
    static let defaultPort: UInt16 = 5555
    static let keyName = "couchsubs@iphone"
    private var relay: LoopbackRelay?
    private var tls: TLSStream?
    var secure: Bool { tls != nil }

    /// - Parameter onApprovalNeeded: TV bu telefonu ilk kez görüyor; ekranda onay sorusu çıktı. Hata atarsa vazgeçilir.
    static func connect(host: String, port: UInt16, key: AdbKey, onApprovalNeeded: () throws -> Void = {},
                        approvalTimeout: TimeInterval = 90, connectTimeout: TimeInterval = 5) throws -> AdbConnection {
        let socket: PosixSocket
        do {
            socket = try PosixSocket.connect(host: host, port: port, timeout: connectTimeout)
        } catch {
            throw AndroidInstallFailure(error: .unreachable, detail: "\(host):\(port): \(error)")
        }
        let connection = AdbConnection(stream: socket, checkSum: false, firstLocalId: 0)
        do {
            try connection.handshake(key, onApprovalNeeded, approvalTimeout)
            return connection
        } catch {
            connection.close()
            throw error
        }
    }

    private func handshake(_ key: AdbKey, _ onApprovalNeeded: () throws -> Void, _ approvalTimeout: TimeInterval) throws {
        stream.readTimeout = 10
        let offered = 256 * 1024
        try send(WireFrame(command: WireFrame.cnxn, arg0: 0x0100_0001, arg1: UInt32(offered), payload: Array("host::\u{0}".utf8)))
        var signed = false
        var waiting = false
        while true {
            let packet: WireFrame
            do {
                packet = try WireFrame.read(reader, checkSum: false, maxPayload: 1024 * 1024)
            } catch {
                let kind: AndroidInstallError = tls != nil ? .notPaired : waiting ? .notApproved : .unreachable
                throw AndroidInstallFailure(error: kind, detail: "\(error)")
            }
            switch packet.command {
            case WireFrame.cnxn:
                maxData = min(offered, packet.arg1 == 0 ? 4096 : Int(packet.arg1))
                output.readTimeout = 120
                return
            case WireFrame.stls:
                // Kablosuz hata ayıklama: TV yalnız eşleştirmede öğrendiği anahtarın sertifikasını kabul eder.
                try send(WireFrame(command: WireFrame.stls, arg0: 0x0100_0000, arg1: 0))
                do {
                    let identity = try TLSIdentity.make(key: key.key, certificateFile: key.certificateFile)
                    let relay = try LoopbackRelay(upstream: stream, leftover: reader.leftover)
                    let session = try TLSStream(host: "127.0.0.1", port: relay.port, identity: identity)
                    self.relay = relay
                    tls = session
                    reader = StreamReader(session)
                    output = session
                    session.readTimeout = 10
                } catch {
                    throw AndroidInstallFailure(error: .notPaired, detail: "TLS: \(error)")
                }
            case WireFrame.auth where packet.arg0 == 1 && !signed:
                signed = true
                try send(WireFrame(command: WireFrame.auth, arg0: 2, arg1: 0, payload: try key.signAdbToken(packet.payload)))
            case WireFrame.auth where packet.arg0 == 1:
                // İmza tanınmadı: TV bu anahtarı ilk kez görüyor; açık anahtarı gönderince TV kullanıcıya sorar.
                if waiting { throw AndroidInstallFailure(error: .notApproved, detail: "TV anahtarı yine sordu") }
                try onApprovalNeeded()
                try send(WireFrame(command: WireFrame.auth, arg0: 3, arg1: 0, payload: Array((key.publicKeyLine(Self.keyName) + "\u{0}").utf8)))
                waiting = true
                output.readTimeout = approvalTimeout
            default:
                throw AndroidInstallFailure(error: .unreachable, detail: String(format: "beklenmeyen paket %08x", packet.command))
            }
        }
    }

    /// Dosyayı TV'ye gönderir (sync: SEND "yol,kip", DATA…, DONE).
    func push(_ data: [UInt8], to remotePath: String, mode: Int = 0o644) throws {
        let channel = try open("sync:")
        defer { channel.close() }
        try channel.write(syncPacket("SEND", ArraySlice(Array("\(remotePath),\(0o100000 | mode)".utf8))))
        var offset = 0
        while offset < data.count {
            let size = min(64 * 1024, data.count - offset)
            try channel.write(syncPacket("DATA", data[offset..<offset + size]))
            offset += size
        }
        try channel.write(Array("DONE".utf8) + le32(UInt32(Date().timeIntervalSince1970)))
        let header = try channel.readExactly(8)
        let id = String(decoding: header.prefix(4), as: UTF8.self)
        let length = Int(readLE32(header, 4))
        if id == "OKAY" { return }
        let message = id == "FAIL" && (1...4096).contains(length) ? String(decoding: try channel.readExactly(length), as: UTF8.self) : id
        throw ConnectFailed(description: "ADB sync: FAIL: \(message)")
    }

    override func close() {
        tls?.close()
        relay?.close()
        super.close()
    }
}

/// Android 11+ "Cihazı eşleme kodu ile eşle" (AOSP pairing_connection, pairing_auth): TLS 1.3, SPAKE2, AES-128-GCM.
enum AdbPairing {
    static let exportedKeyLabel = Array("adb-label\u{0}".utf8)
    static let peerInfoSize = 8192

    static func pair(host: String, port: UInt16, code: String, key: AdbKey) throws {
        let identity: SecIdentity
        let tls: TLSStream
        do {
            identity = try TLSIdentity.make(key: key.key, certificateFile: key.certificateFile)
        } catch {
            throw AndroidInstallFailure(error: .pairingFailed, detail: "TLS kimliği: \(error)")
        }
        do {
            tls = try TLSStream(host: host, port: port, identity: identity, timeout: 10)
        } catch {
            throw AndroidInstallFailure(error: .pairingFailed, detail: "TLS: \(error)")
        }
        defer { tls.close() }
        tls.readTimeout = 15
        guard let exported = tls.exportKeyingMaterial(label: exportedKeyLabel, length: 64) else {
            throw AndroidInstallFailure(error: .pairingFailed, detail: "TLS anahtar dışa aktarımı yok")
        }
        let reader = StreamReader(tls)
        let spake = Spake2(alice: true, password: Array(code.trimmingCharacters(in: .whitespaces).utf8) + exported)
        try writePacket(tls, type: 0, spake.message)
        let theirs = try readPacket(reader, type: 0)
        guard let material = spake.finish(theirs) else { throw AndroidInstallFailure(error: .pairingFailed, detail: "geçersiz SPAKE2 mesajı") }
        var cipher = PairingCipher(material)
        var info = [UInt8](repeating: 0, count: peerInfoSize)
        let line = Array(key.publicKeyLine(AdbConnection.keyName).utf8)
        info.replaceSubrange(1..<(1 + min(line.count, peerInfoSize - 1)), with: line.prefix(peerInfoSize - 1))
        try writePacket(tls, type: 1, try cipher.encrypt(info))
        let answer = try readPacket(reader, type: 1)
        guard cipher.decrypt(answer) != nil else { throw AndroidInstallFailure(error: .pairingFailed, detail: "eşleştirme kodu yanlış") }
    }

    static func writePacket(_ stream: ByteStream, type: UInt8, _ payload: [UInt8]) throws {
        try stream.write([1, type] + be32(UInt32(payload.count)) + payload)
    }

    static func readPacket(_ reader: StreamReader, type: UInt8) throws -> [UInt8] {
        let header: [UInt8]
        do {
            header = try reader.readExactly(6)
        } catch {
            throw AndroidInstallFailure(error: .pairingFailed, detail: "TV eşleştirmeyi kapattı: \(error)")
        }
        let length = Int(UInt32(header[2]) << 24 | UInt32(header[3]) << 16 | UInt32(header[4]) << 8 | UInt32(header[5]))
        guard header[0] == 1, header[1] == type, length <= peerInfoSize * 2 else {
            throw AndroidInstallFailure(error: .pairingFailed, detail: "beklenmeyen eşleştirme paketi \(header[0])/\(header[1])/\(length)")
        }
        return try reader.readExactly(length)
    }

    /// adb'nin Aes128Gcm'i: HKDF-SHA256 ("adb pairing_auth aes-128-gcm key"), her yönde 0'dan sayan nonce.
    struct PairingCipher {
        private let key: SymmetricKey
        private var encrypted: UInt64 = 0
        private var decrypted: UInt64 = 0

        init(_ material: [UInt8]) {
            key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: Data(),
                                         info: Data("adb pairing_auth aes-128-gcm key".utf8), outputByteCount: 16)
        }

        private func nonce(_ sequence: UInt64) -> AES.GCM.Nonce {
            var bytes = [UInt8](repeating: 0, count: 12)
            for index in 0..<8 { bytes[index] = UInt8(truncatingIfNeeded: sequence >> (8 * UInt64(index))) }
            return try! AES.GCM.Nonce(data: bytes)
        }

        mutating func encrypt(_ plain: [UInt8]) throws -> [UInt8] {
            let box = try AES.GCM.seal(plain, using: key, nonce: nonce(encrypted))
            encrypted += 1
            return Array(box.ciphertext) + Array(box.tag)
        }

        mutating func decrypt(_ sealed: [UInt8]) -> [UInt8]? {
            guard sealed.count >= 16 else { return nil }
            let current = decrypted
            decrypted += 1
            guard let box = try? AES.GCM.SealedBox(nonce: nonce(current), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16)) else { return nil }
            return (try? AES.GCM.open(box, using: key)).map(Array.init)
        }
    }
}

/// CouchSubs'ın Android TV uygulamasını (com.couchsubs.tv) ağ üzerinden kurar (Android'deki AndroidTvInstaller).
final class AndroidTvInstaller {
    static let packageName = "com.couchsubs.tv"
    private static let tempApk = "/data/local/tmp/couchsubs-tv.apk"

    struct Pairing: Sendable {
        let port: UInt16
        let code: String
    }

    struct Result: Sendable {
        let version: String
        let installed: Bool
    }

    static let playURL = URL(string: "https://play.google.com/store/apps/details?id=\(packageName)")!
    static let openPlayCommand = "shell:am start -a android.intent.action.VIEW -d market://details?id=\(packageName)"

    /// CouchSubs TV Google Play'de herkese açık mı (sayfa 200)? Ağ yoksa ya da sayfa yoksa false. Bloklar.
    static func isListedOnPlay(timeout: TimeInterval = 5) -> Bool {
        var request = URLRequest(url: playURL)
        request.timeoutInterval = timeout
        let done = DispatchSemaphore(value: 0)
        var listed = false
        URLSession.shared.dataTask(with: request) { _, response, _ in
            listed = (response as? HTTPURLResponse)?.statusCode == 200
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return listed
    }

    static func hasPlayStore(_ output: String) -> Bool {
        output.deviceLines.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == "package:com.android.vending" }
    }

    let host: String
    let port: UInt16
    private let adbKey: () throws -> AdbKey
    private let pairing: Pairing?
    /// Play'de herkese açıksa ve TV'de Play Store varsa uygulama Play'den kurulur.
    private let playListed: () -> Bool
    private let playWait: TimeInterval
    private let playPoll: TimeInterval
    private let report: (InstallStep) -> Void
    private let log: InstallLog
    /// Adımların süreleri (testlerde kısaltılır); verilmezse `TVStall.limit(for:)`.
    var stallLimits: (String) -> TimeInterval? = TVStall.limit(for:)
    /// Sürmekte olan denemenin bekçisi.
    private var stall: TVStall?
    /// Bu çağrıda eşleme yapıldı (eşleme kodu tek kullanımlık: ikinci denemede yeniden eşlenmez).
    private var paired = false
    /// Bu çağrıda APK kuruldu (ikinci deneme güncel bulsa da "kuruldu" sayılır).
    private var installCompleted = false

    init(host: String, port: UInt16, adbKey: @escaping () throws -> AdbKey = { try AdbKey.loadOrCreate(TVPaths.directory("adb").appendingPathComponent("adbkey")) },
         pairing: Pairing? = nil, progress: @escaping (InstallStep) -> Void = { _ in }, log: InstallLog = .shared,
         playListed: @escaping () -> Bool = { false }, playWait: TimeInterval = 240, playPoll: TimeInterval = 3) {
        self.playListed = playListed
        self.playWait = playWait
        self.playPoll = playPoll
        self.host = host
        self.port = port
        self.adbKey = adbKey
        self.pairing = pairing
        self.report = progress
        self.log = log
    }

    /// Yalnız eşleme (#1433): formda bağlantı portu yok ve ağda bulunamadı. Kod tek kullanımlık olduğu için eşleme yine de
    /// yapılır, sonra kullanıcıdan yalnız port istenir. Windows'taki AdbWireless.PairOnlyAsync ve Android'deki pairOnly ile aynı.
    func pairOnly() throws {
        guard let pairing else { return }
        log.write("--- Android TV eşlemesi (iPhone, bağlantı portu bilinmiyor): TV \(host), eşleme portu \(pairing.port)")
        progress(.pairing)
        do {
            try AdbPairing.pair(host: host, port: pairing.port, code: pairing.code, key: try adbKey())
        } catch {
            log.write("HATA eşleme: \(error)")
            throw error
        }
        log.write("Eşleme tamam (port \(pairing.port)).")
    }

    /// Yeni adım: bekçinin süresi baştan başlar, arayüz adımı yazar.
    private func progress(_ step: InstallStep) {
        stall?.enter(step)
        report(step)
    }

    /// Takılma ya da bağlantı kopması: yeni bağlantıyla bir kez daha denenir.
    static func isRetryable(_ error: Error) -> Bool {
        if error is TVStepTimeout || error is StreamClosed || error is ConnectFailed { return true }
        return (error as? AndroidInstallFailure)?.error == .connectionLost
    }

    /// Çalışan uygulamayı kapatan komut (Windows/Mac ForceStopCommand, Android telefondaki FORCE_STOP ile aynı).
    static let forceStopCommand = "shell:am force-stop \(packageName)"

    static func versionFromDumpsys(_ output: String) -> String? { match(#"versionName=(\S+)"#, output) }
    /// dumpsys'teki kullanıcı satırları ("User 0: ceDataInode=… installed=true …"): kullanıcı numarası → kurulu mu.
    private static func usersFromDumpsys(_ output: String) -> [String: Bool] {
        guard let regex = try? NSRegularExpression(pattern: #"^\s*User (\d+):.*?\binstalled=(true|false)\b"#,
                                                   options: .anchorsMatchLines) else { return [:] }
        var users: [String: Bool] = [:]
        for found in regex.matches(in: output, range: NSRange(output.startIndex..., in: output)) {
            guard let user = Range(found.range(at: 1), in: output), let value = Range(found.range(at: 2), in: output) else { continue }
            if users[String(output[user])] == nil { users[String(output[user])] = output[value] == "true" }
        }
        return users
    }

    /// dumpsys sürüm söylüyor ama uygulama TV'nin ana kullanıcısında (User 0) kurulu değil: kaydı kalmış (#352, #389) ya da
    /// TV uygulamayı yalnız ana kullanıcıdan kaldırmış, çocuk/ikincil profilde bırakmış (#528). Kullanıcı satırı yoksa
    /// (eski Android) kalıntı sayılmaz. Android'deki AndroidTvInstaller.isLeftover ile aynıdır.
    static func isLeftover(_ output: String) -> Bool {
        guard versionFromDumpsys(output) != nil else { return false }
        let users = usersFromDumpsys(output)
        guard !users.isEmpty else { return false }
        return users["0"] == false || !users.values.contains(true)
    }
    /// Kalıntı ama APK başka bir profilde kurulu: `pm install-existing --user 0` ile APK göndermeden geri getirilir (#528).
    static func canInstallExisting(_ output: String) -> Bool { isLeftover(output) && usersFromDumpsys(output).values.contains(true) }
    static let installExistingCommand = "shell:pm install-existing --user 0 \(packageName)"
    static func installExistingSucceeded(_ output: String) -> Bool { output.contains("installed for user") }
    /// TV'de kurulu CouchSubs sürümü; yoksa ya da yalnız kaydı kalmışsa nil.
    static func installedVersionFromDumpsys(_ output: String) -> String? { isLeftover(output) ? nil : versionFromDumpsys(output) }
    static func installedFromPlay(_ output: String) -> Bool { match(#"installerPackageName=(\S+)"#, output) == "com.android.vending" }
    static func looksFailed(_ output: String) -> Bool {
        ["Error", "Exception", "Unknown", "not allowed"].contains { output.range(of: $0, options: .caseInsensitive) != nil }
    }
    /// CouchSubs TV'nin imza sertifikasının (CN=CouchSubs TV, O=Enmera; SHA-256 5FFE122E…CBAD0D5FB) dumpsys'te görünen
    /// özeti: Android `Signature.hashCode()` (sertifikanın DER baytlarının `Arrays.hashCode`'u) onaltılık. ADB ile kurulan
    /// APK bununla imzalıdır.
    static let ownSignature = "32d37cf9"

    /// Google Play'in com.couchsubs.tv için uygulama imza anahtarı (Play App Signing; SHA-256 2D6248B4…904AD0FC): Play'den
    /// kurulan kopya bununla imzalıdır, bizimkiyle değil. Bizim uygulamamızdır (başka uygulama değil) ama APK'mız onun
    /// üstüne kurulamaz; Play'deki sürüm geride kalınca TV hep "güncelle" diyordu (Play yorumları, 16 Ara). Android ile aynı.
    static let playSignature = "186474d9"

    /// TV'deki kopya Google Play'in imzasını taşıyor (Play'den kurulmuş CouchSubs TV).
    static func isPlaySigned(_ output: String) -> Bool {
        versionFromDumpsys(output) != nil && signatureHashes(output).contains(playSignature)
    }

    /// dumpsys'teki imza özetleri: `signatures=PackageSignatures{…}` satırındaki ilk `[…]` (yeni biçim
    /// "version:2, signatures:[32d37cf9], past signatures:[]", eski biçim "{41ab21 [32d37cf9]}"). Okunamazsa boş.
    static func signatureHashes(_ output: String) -> [String] {
        guard let line = output.deviceLines.first(where: { $0.contains("signatures=PackageSignatures{") }),
              let open = line.firstIndex(of: "["), let close = line[open...].firstIndex(of: "]") else { return [] }
        return line[line.index(after: open)..<close].split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    /// TV'deki com.couchsubs.tv'nin imzası bizim mi (özet okunduysa ve bizimkiyse).
    static func signatureIsOurs(_ output: String) -> Bool { signatureHashes(output).contains(ownSignature) }

    /// TV'de com.couchsubs.tv var ama imzası bizim değil: aynı paket adını kullanan başka bir uygulama. İmza okunamazsa
    /// bilinmiyor sayılır (başka uygulama değil); o zaman TV kurulumda INSTALL_FAILED_UPDATE_INCOMPATIBLE der.
    /// Mac, Windows ve Android'deki denetimle aynı.
    static func isForeign(_ output: String) -> Bool {
        let hashes = signatureHashes(output)
        return versionFromDumpsys(output) != nil && !hashes.isEmpty && !hashes.contains(ownSignature) && !hashes.contains(playSignature)
    }

    static func needsReplace(_ output: String) -> Bool {
        output.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE") || output.contains("INSTALL_FAILED_VERSION_DOWNGRADE")
    }
    static func isStorageProblem(_ output: String) -> Bool {
        output.contains("INSTALL_FAILED_INSUFFICIENT_STORAGE") || output.range(of: "No space left", options: .caseInsensitive) != nil
    }
    static func streamInstallUnsupported(_ output: String) -> Bool { !output.contains("Success") && !output.contains("Failure") }

    /// "192.168.1.5:37123" → (adres, port); port yoksa `defaultPort`.
    static func parseAddress(_ text: String, defaultPort: UInt16 = AdbConnection.defaultPort) -> (String, UInt16)? {
        // Türkçe klavyeyle yazılan virgüller ("192,168,1,20:41235") noktaya döner; port korunur.
        let value = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !value.isEmpty else { return nil }
        guard let colon = value.lastIndex(of: ":") else { return (value, defaultPort) }
        guard let port = UInt16(value[value.index(after: colon)...]), port > 0 else { return nil }
        let address = value[..<colon].trimmingCharacters(in: .whitespaces)
        return address.isEmpty ? nil : (address, port)
    }

    private static func match(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(found.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    /// TV'deki sürüm (kurmadan). TV onay sorarsa (bu telefon tanınmıyor) vazgeçilir: sessiz denetim TV'de pencere açmaz.
    func installedVersion() throws -> String? {
        try TVLane.shared.run(host: host, "sürüm denetimi", log: { log.write($0) }) { try installedVersionNow() }
    }

    private func installedVersionNow() throws -> String? {
        let adb = try AdbConnection.connect(host: host, port: port, key: try adbKey(),
                                            onApprovalNeeded: { throw AndroidInstallFailure(error: .notApproved, detail: "onay gerekiyor") })
        defer { adb.close() }
        return Self.installedVersionFromDumpsys(try adb.run("shell:dumpsys package \(Self.packageName)"))
    }

    /// Uygulama eksikse ya da eskiyse kurar ve açar. `allowReplace`: TV'deki bizim imzalı ama kurulamayan (daha yeni) kopya
    /// kaldırılsın mı. `replaceForeign`: TV'de com.couchsubs.tv adıyla başka bir uygulama varsa kullanıcı onayladı; o
    /// kaldırılıp CouchSubs kurulur.
    ///
    /// Aynı TV'de kurulum zaten sürüyorsa yenisi başlatılmaz, sürenin sonucu döner; bekçinin açma denemesi kurulum bitene
    /// kadar bekler (#1223; `TVLane`, Windows, Mac ve Android ile aynı).
    func ensureInstalled(apk: () throws -> [UInt8], version: String?, allowReplace: Bool = false, replaceForeign: Bool = false) throws -> Result {
        try TVLane.shared.install(host: host, log: { log.write($0) }) {
            try ensureInstalledNow(apk: apk, version: version, allowReplace: allowReplace, replaceForeign: replaceForeign)
        }
    }

    private func ensureInstalledNow(apk: () throws -> [UInt8], version: String?, allowReplace: Bool, replaceForeign: Bool) throws -> Result {
        log.write("--- Android TV kurulumu (iPhone) başlıyor: TV \(host):\(port), paket \(version ?? "?")"
            + (pairing.map { ", eşleme portu \($0.port)" } ?? ""))
        paired = false
        installCompleted = false
        do {
            // Her adımın süre sınırı var (TVStall); takılırsa ya da bağlantı koparsa yeni bağlantıyla bir kez daha denenir.
            let found = try TVStall.retryOnce(log: log, retryable: Self.isRetryable) { _ in
                let watch = TVStall(limits: stallLimits)
                stall = watch
                defer { stall = nil }
                return try watch.run { try installCore(apk: apk, version: version, allowReplace: allowReplace, replaceForeign: replaceForeign) }
            }
            let result = Result(version: found.version, installed: found.installed || installCompleted)
            log.write(result.installed ? "Kurulum tamam." : "TV'de \(result.version) sürümü var; kurulum gerekmedi.")
            return result
        } catch let timeout as TVStepTimeout {
            log.write("HATA connectionLost: \(timeout.gaveUp)")
            throw AndroidInstallFailure(error: .connectionLost, detail: timeout.gaveUp)
        } catch let failure as AndroidInstallFailure {
            log.write("HATA \(failure.error): \(failure.detail ?? "")")
            throw failure
        } catch {
            log.write("Bağlantı koptu: \(error)")
            throw AndroidInstallFailure(error: .connectionLost, detail: "\(error)")
        }
    }

    private func installCore(apk: () throws -> [UInt8], version: String?, allowReplace: Bool, replaceForeign: Bool) throws -> Result {
        let key = try adbKey()
        if let pairing, !paired {
            progress(.pairing)
            try AdbPairing.pair(host: host, port: pairing.port, code: pairing.code, key: key)
            paired = true
            log.write("Eşleme tamam (port \(pairing.port)).")
        }
        progress(.connecting)
        let adb = try AdbConnection.connect(host: host, port: port, key: key, onApprovalNeeded: { [self] in
            log.write("TV bu telefonu ilk kez görüyor; onay bekleniyor.")
            progress(.approveOnTV)
        })
        defer { adb.close() }
        // Takılınca bağlantı kapatılır: bekleyen okuma hatayla döner.
        stall?.onStall { adb.close() }
        log.write("ADB bağlantısı kuruldu (\(adb.secure ? "TLS" : "düz"), en çok \(adb.maxData) bayt).")
        progress(.reading)
        var dumpsys = try adb.run("shell:dumpsys package \(Self.packageName)")
        if Self.isForeign(dumpsys) {
            // Aynı paket adıyla başka bir uygulama (kalıntısı dahil): onaysız hiçbir şey silinmez, geri de getirilmez.
            let other = "imza \(Self.signatureHashes(dumpsys).joined(separator: ",")), sürüm \(Self.versionFromDumpsys(dumpsys) ?? "?")"
            guard replaceForeign else { throw AndroidInstallFailure(error: .foreignApp, detail: "TV'de aynı paket adıyla başka bir uygulama var: \(other)") }
            progress(.uninstalling)
            log.write("TV'deki başka uygulama kaldırılıyor (kullanıcı onayladı; \(other)): \((try? adb.run("shell:pm uninstall \(Self.packageName)")) ?? "?")")
            dumpsys = try adb.run("shell:dumpsys package \(Self.packageName)")
        }
        let oursConfirmed = Self.signatureIsOurs(dumpsys)
        if Self.canInstallExisting(dumpsys) {
            // TV uygulamayı yalnız ana kullanıcıdan kaldırmış, başka profilde duruyor: APK göndermeden geri getirilir (#528).
            let existing = (try? adb.run(Self.installExistingCommand)) ?? ""
            log.write("CouchSubs TV başka bir profilde kurulu; ana kullanıcıya geri getiriliyor: \(existing.trimmingCharacters(in: .whitespacesAndNewlines))")
            if Self.installExistingSucceeded(existing) { dumpsys = try adb.run("shell:dumpsys package \(Self.packageName)") }
        }
        let installed = Self.installedVersionFromDumpsys(dumpsys)
        let fromPlay = Self.installedFromPlay(dumpsys)
        let playCopy = Self.isPlaySigned(dumpsys)
        if Self.isLeftover(dumpsys) { log.write("TV'de CouchSubs'ın kaydı kalmış ama uygulama kurulu değil; yeniden kuruluyor.") }
        log.write("TV'deki CouchSubs: \(installed ?? "yok")\(fromPlay ? " (Google Play'den)" : "")\(playCopy ? " (Play imzası)" : "")")
        // İmzası CouchSubs olduğu doğrulanmayan aynı paket adlı uygulama "güncel" sayılıp açılmaz (Windows/Android ile aynı).
        if let installed, Self.signatureIsOurs(dumpsys) || playCopy, let version, !Versions.isNewer(version, than: installed) {
            grantOverlay(adb)
            launch(adb)
            return Result(version: installed, installed: false)
        }
        // Play'den kurulmuş (Play imzalı) eski kopya kaldırılmaz, üstüne APK kurulmaz (22 Ara: Google TV'de TV uygulaması TV'nin
        // Play Store'undan kurulur). Güncellemesi de Play'den: TV'de Play sayfası açılır, güncellenmesi beklenir; olmazsa "TV'deki
        // Play Store'dan güncelleyin" denir (replaceNeeded, installedFromPlay). Kullanıcı açıkça "kaldırıp kur" derse
        // (allowReplace ya da replaceForeign; Katman modu yalnız bu APK'da) kopya kaldırılıp APK kurulur. Android ile aynı.
        if playCopy, !allowReplace, !replaceForeign {
            if let result = try installFromPlay(adb, before: installed, fromPlay: true, force: true) { return result }
            throw AndroidInstallFailure(error: .replaceNeeded,
                                        detail: "TV'deki CouchSubs TV \(installed ?? "?") Google Play'den (Play imzası \(Self.playSignature)); TV'deki Play Store'dan güncellenmeli",
                                        installedFromPlay: true)
        }
        // İlk kurulum ve bizim APK'mızın güncellemesi APK ile (playListed varsayılanı false): bu yolu seçen kullanıcı hata
        // ayıklamayı açmış (Play Store'u olmayan TV ya da Katman modu); Play kopyasında Katman modu yok.
        if let result = try installFromPlay(adb, before: installed, fromPlay: fromPlay) { return result }
        // Güncellemede TV'de çalışan eski uygulama önce kapatılır; kurulumdan sonra temiz açılır.
        if installed != nil {
            stall?.enter("closing")
            log.write("Güncellemeden önce eski uygulama kapatılıyor: \(Self.stopApp(run: { try adb.run($0) }))")
        }
        // Kullanıcı onayıyla Play kopyası kaldırılıp bu sürüm kurulur; TV uygulamasının ayarları (giriş, görüntü modu) sıfırlanır.
        if playCopy {
            progress(.uninstalling)
            log.write("TV'deki CouchSubs TV \(installed ?? "?") Google Play'den (Play imzası \(Self.playSignature)); kullanıcı onayladı, Play kopyası kaldırılıp \(version ?? "?") kuruluyor: \((try? adb.run("shell:pm uninstall \(Self.packageName)")) ?? "?")")
        }
        progress(.installing)
        let bytes = try apk()
        var output = try install(adb, bytes)
        // İmza tutmuyor (ya da imzası bizim olduğu doğrulanmamış kopya daha yeni): TV'deki uygulama bizim olmayabilir; sessizce
        // kaldırılmaz, aynı "başka uygulama" sorusu sorulur.
        if Self.needsReplace(output), output.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE") || !oursConfirmed {
            // Onaylı Play kopyası kaldırılamadıysa bir kez daha denenir; olmazsa "TV'de kendin kaldır" (installFailed).
            guard replaceForeign || (playCopy && allowReplace) else {
                throw AndroidInstallFailure(error: .foreignApp, detail: output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            progress(.uninstalling)
            log.write("TV'deki başka imzalı kopya kaldırılıyor (kullanıcı onayladı): \((try? adb.run("shell:pm uninstall \(Self.packageName)")) ?? "?")")
            progress(.installing)
            output = try install(adb, bytes)
        } else if Self.needsReplace(output) {
            guard allowReplace else {
                throw AndroidInstallFailure(error: .replaceNeeded, detail: output.trimmingCharacters(in: .whitespacesAndNewlines), installedFromPlay: fromPlay)
            }
            progress(.uninstalling)
            log.write("Eski kopya kaldırılıyor (kullanıcı onayladı): \((try? adb.run("shell:pm uninstall \(Self.packageName)")) ?? "?")")
            progress(.installing)
            output = try install(adb, bytes)
        }
        guard output.contains("Success") else {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AndroidInstallFailure(error: Self.isStorageProblem(output) ? .notEnoughSpace : .installFailed, detail: trimmed.isEmpty ? "TV yanıt vermedi" : trimmed)
        }
        installCompleted = true
        grantOverlay(adb)
        let after = Self.installedVersionFromDumpsys((try? adb.run("shell:dumpsys package \(Self.packageName)")) ?? "")
        launch(adb)
        return Result(version: after ?? version ?? "", installed: true)
    }

    /// TV'de Play sayfasını açar ve kurulmasını bekler; olunca izin verip uygulamayı açar. Olmazsa nil. `force`: Play kopyasının
    /// güncellemesi (playListed'e bakılmaz).
    private func installFromPlay(_ adb: AdbConnection, before: String?, fromPlay: Bool, force: Bool = false) throws -> Result? {
        guard force || playListed() else { return nil }
        if !fromPlay, !Self.hasPlayStore((try? adb.run("shell:pm list packages com.android.vending")) ?? "") {
            log.write("TV'de Play Store yok; APK ile kuruluyor.")
            return nil
        }
        let opened = try adb.run(Self.openPlayCommand)
        log.write("Play sayfası açılıyor: \(opened.trimmingCharacters(in: .whitespacesAndNewlines))")
        if opened.range(of: "Error", options: .caseInsensitive) != nil { return nil }
        progress(.openPlay)
        let deadline = Date().addingTimeInterval(playWait)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: playPoll)
            let now = Self.installedVersionFromDumpsys(try adb.run("shell:dumpsys package \(Self.packageName)"))
            if let now, now != before {
                log.write("Play'den kuruldu: \(now)")
                grantOverlay(adb)
                launch(adb)
                return Result(version: now, installed: true)
            }
        }
        log.write(force ? "Play'den \(Int(playWait)) sn içinde güncellenmedi; kullanıcıdan TV'deki Play Store'dan güncellemesi isteniyor."
                  : "Play'den \(Int(playWait)) sn içinde kurulmadı; APK ile kuruluyor.")
        return nil
    }

    /// Android 7+: paket yöneticisine akıtılır; olmazsa gönderilip `pm install`.
    private func install(_ adb: AdbConnection, _ apk: [UInt8]) throws -> String {
        let streamed: String
        do {
            streamed = try adb.run("exec:cmd package install -r -S \(apk.count)", input: apk)
        } catch let failure as AndroidInstallFailure {
            throw failure
        } catch {
            streamed = "exec: \(error)"
        }
        log.write("cmd package install çıktısı: \(streamed.trimmingCharacters(in: .whitespacesAndNewlines))")
        if !Self.streamInstallUnsupported(streamed) { return streamed }
        try adb.push(apk, to: Self.tempApk)
        let output = try adb.run("shell:pm install -r \(Self.tempApk)")
        log.write("pm install çıktısı: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        _ = try? adb.run("shell:rm -f \(Self.tempApk)")
        return output
    }

    /// "Diğer uygulamaların üzerinde göster" izni (katman modu); verilemezse kurulum yine başarılıdır.
    private func grantOverlay(_ adb: AdbConnection) {
        var output = (try? adb.run("shell:appops set \(Self.packageName) SYSTEM_ALERT_WINDOW allow")) ?? "Error"
        if Self.looksFailed(output) { output = (try? adb.run("shell:pm grant \(Self.packageName) android.permission.SYSTEM_ALERT_WINDOW")) ?? "Error" }
        log.write("Üstte gösterme izni: \(Self.looksFailed(output) ? "verilemedi (\(output.trimmingCharacters(in: .whitespacesAndNewlines)))" : "verildi")")
    }

    private func launch(_ adb: AdbConnection) {
        progress(.launching)
        let started = ((try? adb.run(Self.startCommand(launchParams))) ?? "açılamadı").trimmingCharacters(in: .whitespacesAndNewlines)
        log.write("Uygulama açılıyor: \(started)")
        // TV "zaten çalışıyor, öne getirildi" derse eski ekran kapatılıp temiz açılır (Samsung'daki "resumed" gibi, #1248).
        guard started.contains("Activity not started") else { return }
        log.write("Uygulama zaten çalışıyordu (eski ekran); kapatılıp (kapanma isteği, gerekirse am force-stop) yeniden açılıyor")
        log.write("Uygulama açılıyor: \(((try? Self.restart(adb, launchParams: launchParams, log: { [log] in log.write($0) })) ?? "açılamadı"))")
    }

    /// Uygulamayı kapatır (`stopApp`: kapanma isteği, gerekirse `am force-stop`) ve temiz açar (`am start`); `am start` çıktısı döner.
    static func restart(_ adb: AdbConnection, launchParams: String?, log: ((String) -> Void)? = nil) throws -> String {
        let stopped = stopApp(run: { try adb.run($0) })
        log?("Android TV uygulaması kapatılıyor: \(stopped)")
        return try adb.run(startCommand(launchParams)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Kapanma isteğinden sonra `am force-stop`'a kadar beklenen süre.
    static let exitWait: TimeInterval = 1.5

    /// Çalışan uygulamayı kapatır (#1221): önce kendisinden kapanmasını ister (`AndroidTVApp.exitCommand`; HDMI girişini
    /// bırakır), `wait` bekler, hâlâ çalışıyorsa (ya da bilinemiyorsa) `am force-stop`. Eskiden doğrudan `am force-stop`
    /// gönderiliyordu; MediaTek'li Philips Google TV'lerde bırakılmayan HDMI TV kapatılıp açılana kadar siyah kalıyordu.
    /// Günlüğe yazılacak sonucu döner. Android telefondaki stopApp ve Windows/Mac ForceStopAsync ile aynı.
    static func stopApp(run: (String) throws -> String, wait: TimeInterval = exitWait,
                        sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> String {
        let exit = ((try? run(AndroidTVApp.exitCommand)) ?? "?").trimmingCharacters(in: .whitespacesAndNewlines)
        if wait > 0 { sleep(wait) }
        let after = (try? run(AndroidTVApp.runningCommand)) ?? ""
        guard AndroidTVApp.needsForceStop(after) else { return "kapanma isteğiyle kapandı (\(exit))" }
        let forced = ((try? run(forceStopCommand)) ?? "?").trimmingCharacters(in: .whitespacesAndNewlines)
        return "kapanma isteğinden \(Int(wait * 1000)) ms sonra hâlâ çalışıyordu; am force-stop (\(forced))"
    }

    /// Uygulama açılırken verilecek başlatma parametreleri (`{"server":"http://…"}`); TV telefonu ağda aramadan bağlanır.
    var launchParams: String?

    /// Uygulamayı açan ADB komutu; `launchParams` varsa `--es params '…'` ile (Windows'taki StartCommand ile aynı kural).
    static func startCommand(_ launchParams: String?) -> String {
        let command = "shell:am start -n \(packageName)/.MainActivity"
        // TV'de sh çalıştırır: değer tek tırnak içinde gider; tek tırnak ve satır sonu içeren değer hiç gönderilmez.
        guard let launchParams, !launchParams.isEmpty,
              !launchParams.contains(where: { $0 == "'" || $0.isNewline || $0 == "\0" }) else { return command }
        return "\(command) --es params '\(launchParams)'"
    }

    /// TV'de çalışan CouchSubs'a adresi bildiren yayın (TV uygulamasındaki AddressReceiver): ekranı öne çekmez, görüntü
    /// modunu değiştirmez. Parametre yoksa ya da kabukta güvenle gönderilemiyorsa nil (Windows'taki AddressCommand ile aynı).
    static func addressCommand(_ launchParams: String?) -> String? {
        guard let launchParams, !launchParams.isEmpty,
              !launchParams.contains(where: { $0 == "'" || $0.isNewline || $0 == "\0" }) else { return nil }
        return "shell:am broadcast -a \(packageName).action.ADDRESS -n \(packageName)/.AddressReceiver --es params '\(launchParams)'"
    }

    /// Yalnız sunucu adresi gider; erişim anahtarı gitmez (Android TV kullanıcı onaylı eşleştirmeyle bağlanır).
    static func launchParams(server: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["server": server], options: [.withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Kurulu uygulamayı telefonun adresiyle açar (kurmadan, sessizce): TV onay sorarsa vazgeçilir. Bloklar. Uygulama TV'de
    /// zaten çalışıyorsa (ekranı önde ya da arkada, ya da katmanı) `am start` gönderilmez, `AndroidTVApp.alreadyRunning`
    /// döner: `am start` çalışan uygulamayı öne çekiyor, TV uygulaması da parametreli açılışta katmana dönüp ekranı
    /// kapatıyordu (X, Android TV 8, beta.74; Windows ve Android telefonla aynı).
    ///
    /// `restart`: uygulama çalışıyor olsa da kapatılıp (`am force-stop`) temiz açılır: bekçi uygulamayı çalışırken buldu ama
    /// uygulama 10 sn'de bağlanmadı (`AndroidTVLauncher`, Samsung'daki #1248 ile aynı). Aynı TV'de kurulum ya da başka bir
    /// ADB oturumu sürüyorsa sırası beklenir (#1223; `TVLane`).
    func open(launchParams: String?, restart: Bool = false, connectTimeout: TimeInterval = 3) throws -> String {
        try TVLane.shared.run(host: host, restart ? "kapatıp açma" : "açma", log: { log.write($0) }) {
            try openNow(launchParams: launchParams, restart: restart, connectTimeout: connectTimeout)
        }
    }

    private func openNow(launchParams: String?, restart: Bool, connectTimeout: TimeInterval) throws -> String {
        let adb = try AdbConnection.connect(host: host, port: port, key: try adbKey(),
                                            onApprovalNeeded: { throw AndroidInstallFailure(error: .notApproved, detail: "onay gerekiyor") },
                                            connectTimeout: connectTimeout)
        defer { adb.close() }
        if restart { return try Self.restart(adb, launchParams: launchParams, log: { [log] in log.write($0) }) }
        if AndroidTVApp.isRunning((try? adb.run(AndroidTVApp.runningCommand)) ?? "") {
            // Çalışan uygulama telefona bağlı değil (bekçi yalnız o zaman açar): kayıtlı eski bir adrese bağlı kalmış olabilir.
            // Adres ekranı öne çekmeden bildirilir (TV 0.9.63+; eski TV uygulaması yok sayar). Windows/Mac ve Android'le aynı.
            if let address = Self.addressCommand(launchParams) { _ = try? adb.run(address) }
            return AndroidTVApp.alreadyRunning
        }
        return try adb.run(Self.startCommand(launchParams)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Notification.Name {
    /// Android TV bekçisi kablosuz hata ayıklamanın yeni portuyla açtı (userInfo: "host", "port" UInt16; #1757).
    static let androidTVPortChanged = Notification.Name("CouchSubsAndroidTVPortChanged")
}

/// Android TV'de CouchSubs TV'yi telefonun adresiyle açar (ADB açıksa). Ne zaman açılacağı `AndroidTVOpenRule`'dadır: bu
/// çeviride bağlanmış uygulama bir daha açılmaz, hiç bağlanmadıysa en çok üç kez, 30 sn arayla; TV'de zaten çalışıyorsa
/// `am start` gönderilmez (Mac, Windows ve Android telefonla aynı kural).
///
/// Eskiden telefon Android TV'ye hiç dokunmuyor, TV uygulaması telefonu ağı (yalnız 8787 portunu) tarayarak bulmak
/// zorunda kalıyordu: TV başka alt ağdaysa, tarama telefonu kaçırırsa ya da telefonun portu değiştiyse "Ağda CouchSubs
/// aranıyor…"da kalıyordu (TestFlight, 20 Kas). Adres verilince TV doğrudan bağlanır ve adresi saklar; ADB kapalıysa
/// (Play'den kurulan TV) sessizce vazgeçilir, tarama yolu sürer.
final class AndroidTVKeeper: KeeperControlling, @unchecked Sendable {
    /// TV yeni adreste bulunursa değişir (`locator`; `lock` altında).
    private var host: String
    /// Kablosuz hata ayıklamada TV yeniden başlayınca değişir (`followPort`; `lock` altında).
    private var port: UInt16
    /// (adres, kayıtlı port) → kayıtlı port reddettiyse ağda (mDNS) bulunan yeni kablosuz hata ayıklama portu, yoksa nil (#1757).
    private let followPort: @Sendable (String, UInt16) async -> UInt16?
    /// Açma yeni portla başarılı oldu: kayıt güncellenir.
    private let onPortChanged: @Sendable (UInt16) -> Void
    /// Açma TV'ye ulaşamazsa TV'yi ağda yeniden arar; ilk başarılı açılışta kimliği kayda yazar (yoksa nil).
    private let locator: AndroidTVLocator?
    /// Son kontrolün ardından yapılacak ağ işi (yeniden arama ya da kimlik okuma; `lock` altında).
    private var followUp: FollowUp?
    private enum FollowUp { case relocate, learn }
    private let launchParams: String?
    private let appConnected: @Sendable () -> Bool
    /// (adres, ADB portu, başlatma parametreleri, kapatıp aç) → açma çıktısı.
    private let open: @Sendable (String, UInt16, String?, Bool) throws -> String
    /// Çalışan uygulamanın kendiliğinden bağlanması için beklenen süre (testlerde kısaltılır).
    private let resumeWait: TimeInterval
    private let log: @Sendable (String) -> Void
    /// Her açma denemesinin sonucu (ana ekrandaki satır): açıldıysa nil.
    private let onOpenResult: @Sendable (TVOpenProblem?) -> Void
    private let lock = NSLock()
    private var loop: Task<Void, Never>?
    private var rule: AndroidTVOpenRule
    private var lastResult: String?

    init(host: String, port: UInt16, server: String, appConnected: @escaping @Sendable () -> Bool,
         relaunchInterval: TimeInterval = AndroidTVOpenRule.defaultInterval, maxOpens: Int = AndroidTVOpenRule.defaultMaxOpens,
         locator: AndroidTVLocator? = nil,
         open: @escaping @Sendable (String, UInt16, String?, Bool) throws -> String = { host, port, params, restart in
             try AndroidTvInstaller(host: host, port: port).open(launchParams: params, restart: restart)
         }, log: @escaping @Sendable (String) -> Void = { InstallLog.shared.write($0) },
         onOpenResult: @escaping @Sendable (TVOpenProblem?) -> Void = { _ in },
         resumeWait: TimeInterval = TimeInterval(SamsungLauncher.resumeWait.components.seconds),
         followPort: @escaping @Sendable (String, UInt16) async -> UInt16? = AndroidTVKeeper.followPortOnNetwork,
         onPortChanged: @escaping @Sendable (UInt16) -> Void = { _ in }) {
        self.followPort = followPort
        self.onPortChanged = onPortChanged
        self.resumeWait = resumeWait
        self.host = host
        self.locator = locator
        self.onOpenResult = onOpenResult
        self.port = port
        launchParams = AndroidTvInstaller.launchParams(server: server)
        self.appConnected = appConnected
        rule = AndroidTVOpenRule(maxOpens: maxOpens, interval: relaunchInterval)
        self.open = open
        self.log = log
    }

    /// Bir kontrol: `AndroidTVOpenRule` izin verirse açmayı dener. Bloklar.
    func tick(now: Date = Date()) {
        lock.lock()
        let host = self.host
        let port = self.port
        lock.unlock()
        guard !host.isEmpty else { return }
        let connected = appConnected()
        lock.lock()
        let due = rule.shouldTry(connected: connected, now: now.timeIntervalSinceReferenceDate)
        lock.unlock()
        guard due else { return }
        let result: String
        do {
            // Uygulama çalışıyor ama 10 sn'de bağlanmazsa bir kez kapatılıp (am force-stop) temiz açılır (Samsung'daki #1248 ile
            // aynı; `AndroidTVLauncher`, Windows, Mac ve Android ile aynı).
            let params = launchParams
            let output = try AndroidTVLauncher.openBlocking({ restart in try open(host, port, params, restart) },
                                                            appConnected: appConnected, resumeWait: resumeWait, log: log)
            // Uygulama TV'de çalışırken bulunduysa `am start` gönderilmedi: açılış sayılmaz.
            if output != AndroidTVApp.alreadyRunning {
                lock.lock()
                rule.opened()
                lock.unlock()
            }
            result = "açıldı: \(output)"
            onOpenResult(nil)
            if locator != nil { lock.withLock { followUp = .learn } }
        } catch {
            result = "açılamadı: \(error)"
            let problem = Self.problem(error)
            onOpenResult(problem)
            // TV'ye ulaşılamadı (onay sorusu değil): kablosuz hata ayıklamanın portu değişmiş (#1757) ya da TV ağda yeni
            // adreste olabilir.
            if problem == .debugOff { lock.withLock { followUp = .relocate } }
        }
        // Aynı sonuç her denemede yeniden yazılmaz.
        lock.lock()
        let changed = lastResult != result
        lastResult = result
        lock.unlock()
        if changed { log("Android TV (\(host):\(port)) telefonun adresiyle \(result)") }
    }

    /// Kontrolden sonra: açılamadıysa TV ağda aranır, yeni adreste bulunursa beklemeden yeniden denenir; açıldıysa
    /// kimliği bilinmeyen kayda kimlik yazılır (Mac ve Windows bekçisiyle aynı).
    func afterTick() async {
        let next: FollowUp? = lock.withLock { defer { followUp = nil }; return followUp }
        switch next {
        case .relocate:
            // Önce aynı adreste: TV yeniden başlayınca kablosuz hata ayıklama yeni port açar (#1757, CS-DS23XU: 41153 →
            // 38981). Ağda bulunan yeni portla hemen yeniden denenir; açılırsa kayıt güncellenir.
            let (current, saved) = lock.withLock { (host, port) }
            if let moved = await followPort(current, saved) {
                lock.withLock {
                    port = moved
                    lastResult = nil
                    rule.reset()
                }
                log(AdbDiscovery.portChangedLine(old: Int(saved), new: Int(moved)))
                tick()
                if lock.withLock({ lastResult?.hasPrefix("açıldı") == true }) { onPortChanged(moved) }
                await afterTick()
                return
            }
            guard let locator, let moved = await locator.relocate() else { return }
            lock.withLock {
                host = moved
                lastResult = nil
                rule.reset()
            }
            tick()
            await afterTick()
        case .learn:
            await locator?.learnIdentity()
        case nil:
            break
        }
    }

    /// Kayıtlı port reddettiyse aynı adreste ağda (mDNS) bulunan yeni kablosuz hata ayıklama portu (`AdbDiscovery.followPort`;
    /// en çok ~1,5 sn); bulunamazsa ya da bağlantı kabul etmiyorsa nil.
    static let followPortOnNetwork: @Sendable (String, UInt16) async -> UInt16? = { host, saved in
        let found = await AdbDiscovery.followPort(saved: Int(saved), reachable: { port in
            guard let port = UInt16(exactly: port), let socket = try? PosixSocket.connect(host: host, port: port, timeout: 1.5) else { return false }
            socket.close()
            return true
        }, discover: { await AdbDiscovery.findConnectPort(host: host, timeout: AdbDiscovery.followTimeout) })
        return found.flatMap { UInt16(exactly: $0) }
    }

    /// Açılamamanın nedeni: TV hata ayıklama iznini onaylamadıysa (ADB eşleşmesi yok) ayrı, gerisi "ulaşılamıyor".
    static func problem(_ error: Error) -> TVOpenProblem {
        switch (error as? AndroidInstallFailure)?.error {
        case .notApproved, .notPaired: .debugNotApproved
        default: .debugOff
        }
    }

    func start(interval: Duration) {
        stop()
        loop = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                // Güçlü başvuru yalnız tur boyunca tutulur (beklerken bekçi bırakılabilsin).
                if let keeper = self { await keeper.round() } else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// Bir tur: kontrol ve ardından gelen ağ işi. `tick` bloklar (ADB, 10 sn bağlanma beklemesi, aynı TV'de süren kurulumun
    /// sırası): iş parçacığı havuzunu tıkamasın diye ayrı kuyrukta çalışır.
    private func round() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                self.tick()
                done.resume()
            }
        }
        await afterTick()
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// "Otomatik açmayı dene" ya da öne dönüş: sayaç sıfırlanır, sonraki kontrol beklemeden dener (uygulama bağlıysa ya da
    /// TV'de çalışıyorsa yine açılmaz).
    func reconnect() {
        lock.lock()
        rule.reset()
        lock.unlock()
    }

    deinit { loop?.cancel() }
}

/// Android TV kurulumunda hangi bağlantı yolunun seçileceği (Android'deki AdbMode ile aynı kural, GitHub #478).
///
/// Yeni Android TV ve Google TV'lerde eski ADB portu 5555 kapalıdır; bunlara yalnız "Kablosuz hata ayıklama" (eşleme kodu ve
/// her açılışta değişen port) ile bağlanılır. Eskiden ekran hep "USB/ağ hata ayıklama" sekmesinde açılıyor, 5555'e
/// bağlanılamayınca yalnız küçük bir notta "kablosuz hata ayıklama ayrı port kullanır" yazıyordu; kullanıcılar fark etmiyordu.
enum AdbMode {
    /// Seçilen TV'de 5555 açık değilse kablosuz hata ayıklama sekmesi seçilir.
    static func prefersWireless(legacyAdbReachable: Bool) -> Bool { !legacyAdbReachable }

    /// Ağ hata ayıklamasıyla (5555) TV'ye bağlanılamadı: belirgin "Kablosuz hata ayıklamayla dene" düğmesi gösterilir.
    static func offersWireless(wireless: Bool, error: AndroidInstallError?) -> Bool {
        !wireless && error == .unreachable
    }

    /// Kablosuz sekmeye geçerken adresteki port bırakılır (kablosuz hata ayıklamanın portu farklıdır, TV'den yazılır).
    static func hostOnly(_ address: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber) else { return trimmed }
        return String(parts[0])
    }
}
