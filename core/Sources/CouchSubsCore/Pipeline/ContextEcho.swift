// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// DeepL'e bağlamla giden çok kısa satırın yanıtı bağlamdaki öteki satırın çevirisi mi (GitHub #1735 g1605: oyun
/// başında "Giorgio!" yalnız ad; bağlamda "Yeah, if we're training we should probably try and find the gym." /
/// "He said it was on the other side of the building." / "Meet Giorgio" vardı. DeepL bu kısa satır için bağlamdaki
/// konuşmayı çevirip döndürdü; yanıt önbelleğe yazıldı ve sonraki "Lucia: Giorgio!" ekranda başka bir konuşma olarak
/// göründü). Kaynak en çok 3 sözcükse ve yanıt bundan belirgin uzunsa (en az `max(s+3, 2s+1)` sözcük ve kaynağın iki
/// katından 8 harf fazla) yanıt şüphelidir: cümle bağlamsız yeniden istenir, önbellekteki böyle kayıt yok sayılır.
/// Satır başındaki konuşan etiketi ("Lucia: …") ikisinde de sayılmaz. Kurallar ortak deneme dosyasından
/// (Fixtures/context-echo.json); Windows (ContextEcho.IsSuspect) ve Android (ContextEcho.isSuspect) aynı.
public enum ContextEcho {
    /// Bu kadar sözcükten uzun kaynak denetlenmez: uzun cümlede DeepL bağlamı çevirmiyor.
    static let maxSourceWords = 3

    public static func isSuspect(source: String, translation: String) -> Bool {
        let body = unlabeled(source)
        let output = unlabeled(translation)
        let sourceWords = words(body)
        guard sourceWords > 0, sourceWords <= maxSourceWords else { return false }
        let needed = max(sourceWords + 3, 2 * sourceWords + 1)
        guard words(output) >= needed else { return false }
        return letters(output) >= 2 * letters(body) + 8
    }

    private static func unlabeled(_ text: String) -> String {
        guard let range = text.range(of: #"^\s*\p{L}+[:：]"#, options: .regularExpression) else { return text }
        return text.replacingCharacters(in: range, with: "")
    }

    /// Harf ya da rakam taşıyan boşlukla ayrılmış parça sayısı.
    static func words(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    static func letters(_ text: String) -> Int {
        text.filter(\.isLetter).count
    }
}
