// SPDX-License-Identifier: AGPL-3.0-only
// Telefonlarda doğal dublaj: Pocket TTS Turkish'i cihazda çalıştıran C arayüzü (mobile/tts/src/lib.rs).
// Bir motor aynı anda tek iş parçacığından kullanılır; cs_tts_cancel her iş parçacığından çağrılabilir.
// Hata çıkışı (error) NULL olabilir; doluysa cs_tts_free_string ile bırakılır.

#ifndef COUCHSUBS_TTS_H
#define COUCHSUBS_TTS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CsTts CsTts;

/// Modeli yükler (birkaç saniye sürer). config_path: yerel yollara çevrilmiş ayar dosyası.
/// quantized: 8 bit ağırlıklar, daha az bellek. Başarısızsa NULL.
CsTts *cs_tts_new(const char *config_path, bool quantized, char **error);

/// Üretilen sesin örnekleme hızı (Hz).
uint32_t cs_tts_sample_rate(const CsTts *tts);

/// Sesi önceden hazırlar; ilk cümle beklemesin. voice_path: sesin WAV dosyası.
bool cs_tts_prepare_voice(const CsTts *tts, const char *voice_path, char **error);

/// text'i voice_path sesiyle okur. Başarılıysa samples tek kanallı float örnekler (-1…1), count sayıları;
/// bellek cs_tts_free_samples ile bırakılır.
bool cs_tts_synthesize(const CsTts *tts, const char *voice_path, const char *text,
                       float **samples, size_t *count, char **error);

/// Süren seslendirmeyi durdurur.
void cs_tts_cancel(const CsTts *tts);

void cs_tts_free_samples(float *samples, size_t count);
void cs_tts_free_string(char *text);
void cs_tts_free(CsTts *tts);

#ifdef __cplusplus
}
#endif

#endif
