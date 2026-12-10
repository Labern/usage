//! Calls the real (undocumented) claude.ai usage endpoint with the cookies
//! captured at login — the same request the Mac app's UsageAPI makes.

use crate::store;
use serde_json::{Map, Value};

/// Edge user agent matching the installed WebView2 runtime. The login window
/// uses exactly this string, and every API call sends it too.
pub fn edge_user_agent() -> String {
    let version = tauri::webview_version().unwrap_or_else(|_| "131.0.0.0".into());
    let major = version.split('.').next().unwrap_or("131");
    format!(
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/{major}.0.0.0 Safari/537.36 Edg/{major}.0.0.0"
    )
}

/// The Mac's NSError codes: 1 no session, 2 no org cookie, 4 no data,
/// 5 not JSON, otherwise the HTTP status. 0: the request itself failed (offline).
pub struct ApiError {
    pub code: u16,
    pub message: String,
}

impl std::fmt::Display for ApiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}

fn err(code: u16, message: impl Into<String>) -> ApiError {
    ApiError { code, message: message.into() }
}

pub async fn fetch_raw_usage_json() -> Result<Map<String, Value>, ApiError> {
    let jar = store::load_cookie_jar();
    if jar.is_empty() {
        return Err(err(1, "No saved session — connect your account first."));
    }
    let org = match jar.iter().find(|c| c.name == "lastActiveOrg") {
        Some(c) => c.value.clone(),
        None => {
            let names: Vec<&str> = jar.iter().map(|c| c.name.as_str()).collect();
            return Err(err(2, format!("No lastActiveOrg cookie saved. Cookies present: {}", names.join(", "))));
        }
    };
    let cookie_header = jar.iter().map(|c| format!("{}={}", c.name, c.value)).collect::<Vec<_>>().join("; ");
    let mut ua = store::load_session_info().user_agent;
    if ua.is_empty() {
        ua = edge_user_agent();
    }

    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(30))
        .build()
        .map_err(|e| err(0, e.to_string()))?;
    // cedar_ember=1: include limit resets (what claude.ai/settings/usage asks for).
    let resp = client
        .get(format!("https://claude.ai/api/organizations/{org}/usage?cedar_ember=1"))
        .header("Cookie", cookie_header)
        .header("Accept", "application/json")
        .header("User-Agent", ua)
        .send()
        .await
        .map_err(|e| err(0, e.to_string()))?;
    let status = resp.status().as_u16();
    let body = resp.text().await.map_err(|_| err(4, "No data"))?;
    if status != 200 {
        let snippet: String = body.chars().take(400).collect();
        return Err(err(status, format!("HTTP {status}: {snippet}")));
    }
    match serde_json::from_str::<Value>(&body) {
        Ok(Value::Object(m)) => Ok(m),
        _ => {
            let snippet: String = body.chars().take(400).collect();
            Err(err(5, format!("Non-JSON response: {snippet}")))
        }
    }
}
