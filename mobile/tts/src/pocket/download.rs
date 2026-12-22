// SPDX-License-Identifier: MIT
// CouchSubs: telefonlar için download.rs'in yerine geçer. Telefonda model dosyalarını uygulama kendisi indirip
// doğruladığı için (DubbingModelStore) burada ağ yok: yalnız yerel yollar kabul edilir.

use anyhow::{Result, bail};
use std::path::PathBuf;

pub fn download_if_necessary(file_path: &str) -> Result<PathBuf> {
    if file_path.starts_with("http://")
        || file_path.starts_with("https://")
        || file_path.starts_with("hf://")
    {
        bail!("{file_path}: telefonda yalnız indirilmiş yerel dosyalar kullanılır")
    }
    Ok(PathBuf::from(file_path))
}
