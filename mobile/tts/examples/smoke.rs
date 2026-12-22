// SPDX-License-Identifier: AGPL-3.0-only
//! Ses motorunun deneme programı (CI'da ve geliştirirken): C arayüzünden modeli yükler, bir cümle okur, WAV yazar ve
//! süreleri gösterir. Kullanım: smoke <ayar.yaml> <ses.wav> <çıktı.wav> [metin] [--quantized]

use couchsubs_tts::*;
use std::ffi::{CStr, CString, c_char};
use std::time::Instant;

fn take(error: *mut c_char) -> String {
    if error.is_null() {
        return "bilinmeyen hata".into();
    }
    let text = unsafe { CStr::from_ptr(error) }.to_string_lossy().into_owned();
    cs_tts_free_string(error);
    text
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let quantized = args.iter().any(|a| a == "--quantized");
    let positional: Vec<&String> = args.iter().skip(1).filter(|a| !a.starts_with("--")).collect();
    if positional.len() < 3 {
        eprintln!("Kullanım: smoke <ayar.yaml> <ses.wav> <çıktı.wav> [metin] [--quantized]");
        std::process::exit(2);
    }
    let text = positional
        .get(3)
        .map(|s| s.as_str())
        .unwrap_or("Lucia, bu iş bitince Vice City'den çekip gidiyoruz. Söz veriyorum.");
    let config = CString::new(positional[0].as_str()).unwrap();
    let voice = CString::new(positional[1].as_str()).unwrap();
    let text_c = CString::new(text).unwrap();

    let mut error: *mut c_char = std::ptr::null_mut();
    let started = Instant::now();
    let tts = cs_tts_new(config.as_ptr(), quantized, &mut error);
    if tts.is_null() {
        eprintln!("Model yüklenemedi: {}", take(error));
        std::process::exit(1);
    }
    let rate = cs_tts_sample_rate(tts);
    println!("model: {:.2} sn (quantized={quantized}, {rate} Hz)", started.elapsed().as_secs_f64());

    let started = Instant::now();
    if !cs_tts_prepare_voice(tts, voice.as_ptr(), &mut error) {
        eprintln!("Ses hazırlanamadı: {}", take(error));
        std::process::exit(1);
    }
    println!("ses: {:.2} sn", started.elapsed().as_secs_f64());

    for round in 1..=2 {
        let mut samples: *mut f32 = std::ptr::null_mut();
        let mut count = 0usize;
        let started = Instant::now();
        if !cs_tts_synthesize(tts, voice.as_ptr(), text_c.as_ptr(), &mut samples, &mut count, &mut error) {
            eprintln!("Seslendirme başarısız: {}", take(error));
            std::process::exit(1);
        }
        let took = started.elapsed().as_secs_f64();
        let audio = count as f64 / rate as f64;
        println!("cümle {round}: {audio:.2} sn ses, {took:.2} sn'de (gerçek zaman oranı {:.2})", took / audio.max(0.01));
        if round == 2 {
            let pcm = unsafe { std::slice::from_raw_parts(samples, count) };
            write_wav(positional[2], pcm, rate).expect("WAV yazılamadı");
        }
        cs_tts_free_samples(samples, count);
    }
    cs_tts_free(tts);
}

fn write_wav(path: &str, pcm: &[f32], rate: u32) -> std::io::Result<()> {
    let mut data = Vec::with_capacity(44 + pcm.len() * 2);
    let bytes = (pcm.len() * 2) as u32;
    data.extend_from_slice(b"RIFF");
    data.extend_from_slice(&(36 + bytes).to_le_bytes());
    data.extend_from_slice(b"WAVEfmt ");
    data.extend_from_slice(&16u32.to_le_bytes());
    data.extend_from_slice(&1u16.to_le_bytes());
    data.extend_from_slice(&1u16.to_le_bytes());
    data.extend_from_slice(&rate.to_le_bytes());
    data.extend_from_slice(&(rate * 2).to_le_bytes());
    data.extend_from_slice(&2u16.to_le_bytes());
    data.extend_from_slice(&16u16.to_le_bytes());
    data.extend_from_slice(b"data");
    data.extend_from_slice(&bytes.to_le_bytes());
    for sample in pcm {
        data.extend_from_slice(&((sample.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes());
    }
    std::fs::write(path, data)
}
