// SPDX-License-Identifier: AGPL-3.0-only
//! Telefonlarda doğal dublaj: Pocket TTS Turkish (wite-tech, CC BY 4.0) modelini cihaz üzerinde çalıştıran küçük
//! C kütüphanesi. Model, Kyutai'nin pocket-tts çalışma ortamıyla (MIT, `src/pocket/`) okunur; masaüstündeki "Doğal"
//! dublajla aynı model ve aynı sesler. Ağ yok: dosyaları uygulama indirir ve doğrular, buraya yerel yollar gelir.
//!
//! Kullanım (Swift ve Kotlin tarafı `include/couchsubs_tts.h`):
//! `cs_tts_new` → (`cs_tts_synthesize` …) → `cs_tts_free`. Bir motor aynı anda tek iş parçacığından kullanılır;
//! `cs_tts_cancel` her iş parçacığından çağrılabilir ve süren seslendirmeyi kısa sürede bitirir.

#[allow(dead_code)]
#[path = "pocket/audio.rs"]
mod audio;
#[allow(dead_code)]
#[path = "pocket/config.rs"]
mod config;
#[allow(dead_code)]
#[path = "pocket/defaults.rs"]
mod defaults;
#[allow(dead_code)]
#[path = "pocket/download.rs"]
mod download;
#[allow(dead_code)]
#[path = "pocket/model.rs"]
mod model;
#[allow(dead_code)]
#[path = "pocket/rng.rs"]
mod rng;
#[allow(dead_code)]
#[path = "pocket/text.rs"]
mod text;
#[allow(dead_code)]
#[path = "pocket/tokenizer.rs"]
mod tokenizer;
#[allow(dead_code)]
#[path = "pocket/weights.rs"]
mod weights;

use anyhow::{Context, Result, bail};
use config::Config;
use model::{CpuBackend, LoadOptions, TtsModel, VoiceState};
use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

/// Tek model ve ona hazırlanmış sesler (ses dosyası yolu → ses durumu; her ses bir kez hazırlanır).
struct Inner<Q: CpuBackend> {
    model: TtsModel<Q>,
    voices: Mutex<HashMap<String, VoiceState<Q>>>,
}

impl<Q: CpuBackend> Inner<Q> {
    fn load(config_path: &str) -> Result<Self> {
        let (config, origin) = Config::load(None, Some(config_path))?;
        let model = TtsModel::load(config, origin, &LoadOptions::default())?;
        Ok(Self { model, voices: Mutex::new(HashMap::new()) })
    }

    fn prepare(&self, voice_path: &str) -> Result<()> {
        let mut voices = self.voices.lock().map_err(|_| anyhow::anyhow!("ses önbelleği kilitlenemedi"))?;
        if !voices.contains_key(voice_path) {
            let state = self
                .model
                .get_state_for_audio_prompt(voice_path, true)
                .with_context(|| format!("ses hazırlanamadı: {voice_path}"))?;
            voices.insert(voice_path.to_string(), state);
        }
        Ok(())
    }

    fn synthesize(&self, voice_path: &str, text: &str, stop: &AtomicBool) -> Result<Vec<f32>> {
        self.prepare(voice_path)?;
        let voices = self.voices.lock().map_err(|_| anyhow::anyhow!("ses önbelleği kilitlenemedi"))?;
        let voice = voices.get(voice_path).context("ses bulunamadı")?;
        let mut samples = Vec::new();
        let mut on_chunk = |pcm: &[f32]| -> Result<()> {
            samples.extend_from_slice(pcm);
            Ok(())
        };
        self.model.generate_audio_stream(
            voice,
            text,
            defaults::MAX_TOKEN_PER_CHUNK,
            None,
            stop,
            &mut on_chunk,
        )?;
        Ok(samples)
    }
}

enum Engine {
    Full(Inner<xn::Unquantized<f32, xn::CpuDevice>>),
    /// 8 bit ağırlıklar: denemede bellek ~870 MB yerine ~650 MB, cümle ~2 kat yavaş; ses biraz değişebilir.
    Quantized(Inner<xn::quantized::Q80F32>),
}

/// C tarafına verilen tutamaç.
pub struct CsTts {
    engine: Engine,
    stop: AtomicBool,
}

impl CsTts {
    fn sample_rate(&self) -> usize {
        match &self.engine {
            Engine::Full(inner) => inner.model.sample_rate(),
            Engine::Quantized(inner) => inner.model.sample_rate(),
        }
    }

    fn prepare(&self, voice: &str) -> Result<()> {
        match &self.engine {
            Engine::Full(inner) => inner.prepare(voice),
            Engine::Quantized(inner) => inner.prepare(voice),
        }
    }

    fn synthesize(&self, voice: &str, text: &str) -> Result<Vec<f32>> {
        self.stop.store(false, Ordering::Relaxed);
        match &self.engine {
            Engine::Full(inner) => inner.synthesize(voice, text, &self.stop),
            Engine::Quantized(inner) => inner.synthesize(voice, text, &self.stop),
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------
// C arayüzü. Hatalar `error` çıkışına ayrılmış bir dize olarak yazılır (`cs_tts_free_string` ile bırakılır).
// Rust tarafında bir panik olursa uygulama çökmesin diye her giriş catch_unwind içinde.

fn write_error(error: *mut *mut c_char, message: String) {
    if error.is_null() {
        return;
    }
    let text = CString::new(message.replace('\0', " ")).unwrap_or_default();
    unsafe { *error = text.into_raw() };
}

fn string_arg<'a>(pointer: *const c_char, name: &str) -> Result<&'a str> {
    if pointer.is_null() {
        bail!("{name} boş");
    }
    unsafe { CStr::from_ptr(pointer) }.to_str().with_context(|| format!("{name} UTF-8 değil"))
}

fn guarded<T>(error: *mut *mut c_char, fallback: T, body: impl FnOnce() -> Result<T>) -> T {
    match catch_unwind(AssertUnwindSafe(body)) {
        Ok(Ok(value)) => value,
        Ok(Err(err)) => {
            write_error(error, format!("{err:#}"));
            fallback
        }
        Err(_) => {
            write_error(error, "ses motorunda beklenmeyen hata".to_string());
            fallback
        }
    }
}

/// Modeli yükler. `config_path`: yerel yollara çevrilmiş ayar dosyası (`DubbingModel.localConfig`).
/// `quantized`: 8 bit ağırlıklar (daha az bellek). Başarısızsa NULL döner ve `error` yazılır.
#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_new(config_path: *const c_char, quantized: bool, error: *mut *mut c_char) -> *mut CsTts {
    guarded(error, std::ptr::null_mut(), || {
        let path = string_arg(config_path, "config_path")?;
        let engine = if quantized {
            Engine::Quantized(Inner::load(path)?)
        } else {
            Engine::Full(Inner::load(path)?)
        };
        Ok(Box::into_raw(Box::new(CsTts { engine, stop: AtomicBool::new(false) })))
    })
}

/// Üretilen sesin örnekleme hızı (Hz).
#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_sample_rate(tts: *const CsTts) -> u32 {
    if tts.is_null() {
        return 0;
    }
    unsafe { &*tts }.sample_rate() as u32
}

/// Bir sesi önceden hazırlar (ilk cümle beklemesin). `voice_path`: sesin WAV dosyası.
#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_prepare_voice(tts: *const CsTts, voice_path: *const c_char, error: *mut *mut c_char) -> bool {
    guarded(error, false, || {
        if tts.is_null() {
            bail!("motor boş");
        }
        let voice = string_arg(voice_path, "voice_path")?;
        unsafe { &*tts }.prepare(voice)?;
        Ok(true)
    })
}

/// `text`'i `voice_path` sesiyle okur. Başarılıysa `samples`'a tek kanallı float örnekler (−1…1), `count`'a
/// sayıları yazılır; bellek `cs_tts_free_samples` ile bırakılır. `cs_tts_cancel` çağrılırsa o ana kadar üretilen ses döner.
#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_synthesize(
    tts: *const CsTts,
    voice_path: *const c_char,
    text: *const c_char,
    samples: *mut *mut f32,
    count: *mut usize,
    error: *mut *mut c_char,
) -> bool {
    guarded(error, false, || {
        if tts.is_null() || samples.is_null() || count.is_null() {
            bail!("geçersiz argüman");
        }
        let voice = string_arg(voice_path, "voice_path")?;
        let text = string_arg(text, "text")?;
        let audio = unsafe { &*tts }.synthesize(voice, text)?.into_boxed_slice();
        let length = audio.len();
        let pointer = Box::into_raw(audio) as *mut f32;
        unsafe {
            *samples = pointer;
            *count = length;
        }
        Ok(true)
    })
}

/// Süren `cs_tts_synthesize`'ı durdurur (her iş parçacığından çağrılabilir).
#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_cancel(tts: *const CsTts) {
    if !tts.is_null() {
        unsafe { &*tts }.stop.store(true, Ordering::Relaxed);
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_free_samples(samples: *mut f32, count: usize) {
    if !samples.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(samples, count)) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_free_string(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn cs_tts_free(tts: *mut CsTts) {
    if !tts.is_null() {
        drop(unsafe { Box::from_raw(tts) });
    }
}
