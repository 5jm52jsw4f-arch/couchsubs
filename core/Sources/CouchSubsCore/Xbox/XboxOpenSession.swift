// SPDX-License-Identifier: AGPL-3.0-only
// Xbox'ta açık olan oturumun kimliği kalıcı tutulur (#1876). Kapatılamayan oturumların listesi (XboxCloseGate) yalnız
// bellekteydi: uygulama çökünce, sistem süreci öldürünce ya da bilgisayar kapanınca kimlik kayboluyor, oturum Xbox
// hizmetinde kapatılmadan kalıyordu. Artık kimlik `play` yanıtında yazılır, oturum kapatılınca silinir; kalan kimlik bir
// sonraki `play`dan önce kapatılır. Yalnız bu uygulamanın açtığı oturumun kimliği yazılır, jeton yazılmaz. Android'deki
// XboxOpenSession.kt ve Windows'taki XboxOpenSession.cs ile aynı kurallar.

import Foundation

public final class XboxOpenSession: @unchecked Sendable {
    public static let shared = XboxOpenSession(
        load: { SecureStore.load(String.self, for: XboxStoreKey.openSession) },
        save: { id in
            if let id { SecureStore.save(id, for: XboxStoreKey.openSession) } else { SecureStore.remove(XboxStoreKey.openSession) }
        })

    private let lock = NSLock()
    private let load: () -> String?
    private let save: (String?) -> Void

    public init(load: @escaping () -> String?, save: @escaping (String?) -> Void) {
        self.load = load
        self.save = save
    }

    /// Açılıp kapatıldığı bilinmeyen oturum (yoksa nil). `play` başarılı olana ya da oturum kapatılana dek kalır.
    public var leftover: String? {
        lock.lock()
        defer { lock.unlock() }
        guard let id = load(), !id.isEmpty else { return nil }
        return id
    }

    /// Yeni oturum açıldı: öncekinin yerine geçer (önceki `play`dan önce kapatılmaya çalışılmıştı, sonsuza dek denenmez).
    public func opened(_ id: String) {
        lock.lock()
        save(id)
        lock.unlock()
    }

    /// Oturum Xbox hizmetinde kapatıldı. Bu arada yeni oturum açıldıysa onun kaydı kalır.
    public func closed(_ id: String) {
        lock.lock()
        if load() == id { save(nil) }
        lock.unlock()
    }
}
