// SPDX-License-Identifier: AGPL-3.0-only
//! pocket-tts kendi dil ayarlarını ikili dosyaya gömer (`config.rs` → `embedded.rs`). Telefonda yalnız indirilen
//! Pocket TTS Turkish ayarı kullanıldığı için gömülü ayar listesi boştur; sunucu sayfası da yoktur.

fn main() {
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("embedded.rs");
    std::fs::write(
        out,
        "/// Telefonda gömülü dil ayarı yok: ayar dosyası her zaman yerel yoldan okunur.\n\
         pub const CONFIGS: &[(&str, &str)] = &[];\n\
         #[allow(dead_code)]\n\
         pub const INDEX_HTML: &str = \"\";\n",
    )
    .unwrap();
    println!("cargo:rerun-if-changed=build.rs");
}
