// SPDX-License-Identifier: AGPL-3.0-only
// Xbox'ta açık olan oturumun kimliği kalıcı tutulur (#1876). Kapatılamayan oturumların listesi (XboxCloseGate) yalnız
// bellekteydi: uygulama çökünce ya da sistem süreci öldürünce kimlik kayboluyor, oturum Xbox hizmetinde kapatılmadan
// kalıyordu. Artık kimlik `play` yanıtında yazılır, oturum kapatılınca silinir; kalan kimlik bir sonraki `play`dan önce
// kapatılır. Yalnız bu uygulamanın açtığı oturumun kimliği yazılır, jeton yazılmaz. iPhone/Mac'teki XboxOpenSession.swift
// ve Windows'taki XboxOpenSession.cs ile aynı kurallar.
package com.couchsubs.mobile.xbox

class XboxOpenSession(private val load: () -> String?, private val save: (String?) -> Unit) {
    /** Açılıp kapatıldığı bilinmeyen oturum (yoksa null). `play` başarılı olana ya da oturum kapatılana dek kalır. */
    @get:Synchronized
    val leftover: String? get() = read()

    /** Yeni oturum açıldı: öncekinin yerine geçer (önceki `play`dan önce kapatılmaya çalışılmıştı, sonsuza dek denenmez). */
    @Synchronized
    fun opened(id: String) = write(id)

    /** Oturum Xbox hizmetinde kapatıldı. Bu arada yeni oturum açıldıysa onun kaydı kalır. */
    @Synchronized
    fun closed(id: String) {
        if (read() == id) write(null)
    }

    // Şifreli depo (Keystore) bazı cihazlarda hata verebilir; kayıt yayını durdurmaz.
    private fun read(): String? = runCatching { load() }.getOrNull()?.takeIf { it.isNotEmpty() }

    private fun write(id: String?) {
        runCatching { save(id) }
    }
}
