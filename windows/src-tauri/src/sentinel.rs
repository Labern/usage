//! PARADOX Sentinel, the in-app half (Sentinel.swift): tells the owner by
//! email when something this app depends on breaks on a real device. Only a
//! signal's key, a short detail, the app version and the OS version are sent.
//! Never blocks or fails: a report that can't be sent is dropped.

use crate::store;
use parking_lot::Mutex;

const ENDPOINT: &str = "https://paradoxica.co.uk/api/sentinel";
const QUIET_FOR: f64 = 24.0 * 3600.0;
const APP: &str = "usage";

static LOCK: Mutex<()> = Mutex::new(());

fn now() -> f64 {
    chrono::Utc::now().timestamp_millis() as f64 / 1000.0
}

fn os_version() -> String {
    use winreg::{enums::HKEY_LOCAL_MACHINE, RegKey};
    let build = RegKey::predef(HKEY_LOCAL_MACHINE)
        .open_subkey(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion")
        .and_then(|k| k.get_value::<String, _>("CurrentBuild"))
        .unwrap_or_default();
    format!("Windows 10.0.{build}")
}

/// Sends the signal now, unless this device already sent it in the last day.
pub fn report(key: &str, detail: &str) {
    {
        let _g = LOCK.lock();
        let mut s = store::load_sentinel();
        let t = now();
        if let Some(last) = s.sent.get(key) {
            if t - last < QUIET_FOR {
                return;
            }
        }
        s.sent.insert(key.to_string(), t);
        store::save_sentinel(&s);
    }
    let body = serde_json::json!({
        "app": APP,
        "key": key,
        "detail": detail.chars().take(300).collect::<String>(),
        "version": env!("CARGO_PKG_VERSION"),
        "os": os_version(),
    });
    tauri::async_runtime::spawn(async move {
        let client = reqwest::Client::builder().timeout(std::time::Duration::from_secs(20)).build();
        if let Ok(c) = client {
            let _ = c.post(ENDPOINT).json(&body).send().await;
        }
    });
}

/// Records a failure; reports only once the same key has kept failing for an hour.
pub fn failing(key: &str, detail: &str) {
    let should_report = {
        let _g = LOCK.lock();
        let mut s = store::load_sentinel();
        let t = now();
        match s.failing.get(key) {
            None => {
                s.failing.insert(key.to_string(), t);
                store::save_sentinel(&s);
                false
            }
            Some(first) => t - first >= 3600.0,
        }
    };
    if should_report {
        report(key, detail);
    }
}

/// It works again: restart the clock.
pub fn fine(key: &str) {
    let _g = LOCK.lock();
    let mut s = store::load_sentinel();
    if s.failing.remove(key).is_some() {
        store::save_sentinel(&s);
    }
}
