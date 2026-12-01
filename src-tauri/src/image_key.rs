//! The one OpenAI API key a person connected for image generation. It lives in
//! the same private store as the ChatGPT login (0600 file in the app's data on
//! Unix, the system credential store elsewhere) and is only ever sent to the
//! official OpenAI API host.
use crate::chatgpt_vault::Vault;
use std::{path::PathBuf, sync::Arc};

pub const OPENAI_BASE: &str = "https://api.openai.com/v1";
/// A fixed record id; the vault only accepts UUID names.
const ACCOUNT: &str = "5d0c9b1e-7a43-4f6e-9a2d-1c8e3b6f4a70";
const READ_ERROR: &str = "无法读取已保存的 API Key，请重新连接";
const WRITE_ERROR: &str = "无法安全保存 API Key，请检查应用数据目录权限后重试";

pub struct ImageKey {
    vault: Arc<dyn Vault>,
}
impl ImageKey {
    pub fn new(directory: PathBuf) -> Self {
        #[cfg(unix)]
        let vault: Arc<dyn Vault> = Arc::new(crate::chatgpt_file_vault::FileVault::new(
            directory.join("credentials"),
        ));
        #[cfg(not(unix))]
        let vault: Arc<dyn Vault> = {
            let _ = directory;
            Arc::new(crate::chatgpt_vault::SystemVault)
        };
        Self { vault }
    }
    #[cfg(test)]
    pub fn with_vault(vault: Arc<dyn Vault>) -> Self {
        Self { vault }
    }
    pub fn get(&self) -> Result<Option<String>, String> {
        self.vault.get(ACCOUNT).map_err(|_| READ_ERROR.into())
    }
    pub fn save(&self, key: &str) -> Result<(), String> {
        self.vault.set(ACCOUNT, key).map_err(|_| WRITE_ERROR.into())
    }
    pub fn forget(&self) -> Result<(), String> {
        self.vault.remove(ACCOUNT).map_err(|_| WRITE_ERROR.into())
    }
}

/// Only the official OpenAI host ever receives the saved key.
pub fn is_official(base_url: &str) -> bool {
    reqwest::Url::parse(base_url.trim())
        .is_ok_and(|u| u.scheme() == "https" && u.host_str() == Some("api.openai.com"))
}
/// Enough to recognise which key is connected, never enough to use it.
pub fn hint(key: &str) -> String {
    let k: Vec<char> = key.chars().collect();
    if k.len() <= 10 {
        return "…".into();
    }
    let head: String = k[..3].iter().collect();
    let tail: String = k[k.len() - 4..].iter().collect();
    format!("{head}…{tail}")
}
/// A pasted key: one token of printable ASCII, the length OpenAI keys have.
pub fn clean(raw: &str) -> Result<String, String> {
    let key = raw.trim();
    if key.len() < 20 || key.len() > 512 || !key.bytes().all(|b| b.is_ascii_graphic()) {
        return Err("这看起来不是完整的 OpenAI API Key，请粘贴以 sk- 开头的整串 Key".into());
    }
    Ok(key.to_owned())
}
/// The person's current model if this key can use it, else the first
/// recommended one it can, else whatever it lists first.
pub fn pick_model(available: &[String], current: &str) -> Option<String> {
    if available.iter().any(|m| m == current) {
        return Some(current.to_owned());
    }
    crate::image_api::RECOMMENDED_MODELS
        .iter()
        .find(|m| available.iter().any(|a| a == *m))
        .map(|m| (*m).to_owned())
        .or_else(|| available.first().cloned())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keys_are_recognised_hinted_and_kept_to_the_official_host() {
        assert_eq!(clean("  sk-proj-abcdefghijklmnopqrstuv \n").unwrap(), "sk-proj-abcdefghijklmnopqrstuv");
        assert!(clean("sk-proj abc def ghi jkl mno pqr").is_err());
        assert!(clean("short").is_err());
        assert_eq!(hint("sk-proj-abcdefghijklmnopqrstuv"), "sk-…stuv");
        assert!(is_official("https://api.openai.com/v1"));
        assert!(!is_official("https://api.openai.com.example.net/v1"));
        assert!(!is_official("http://api.openai.com/v1"));
        let listed = vec!["gpt-image-1-mini".to_string(), "gpt-image-2.6-sunburst".to_string()];
        assert_eq!(pick_model(&listed, "gpt-image-1-mini").as_deref(), Some("gpt-image-1-mini"), "a usable choice is kept");
        assert_eq!(pick_model(&listed, "gpt-image-2.5-flare").as_deref(), Some("gpt-image-2.6-sunburst"));
        assert_eq!(pick_model(&["vendor-image".to_string()], "x").as_deref(), Some("vendor-image"));
        assert_eq!(pick_model(&[], "x"), None);
    }
}
