//! Port of LocalUsageServer: a read-only, LAN-only dashboard on port 8731 so
//! a phone on the same Wi-Fi can watch usage live.

use crate::{api, monitor, store};
use tauri::AppHandle;
use tiny_http::{Header, Response, Server};

const DASHBOARD_HTML: &str = include_str!("../../dashboard.html");

pub fn start(app: AppHandle) {
    std::thread::spawn(move || {
        let Ok(server) = Server::http(("0.0.0.0", monitor::PHONE_PORT)) else { return };
        for request in server.incoming_requests() {
            let path = request.url().split('?').next().unwrap_or("/").to_string();
            let (status, content_type, body): (u16, &str, Vec<u8>) = match path.as_str() {
                "/" => (200, "text/html; charset=utf-8", DASHBOARD_HTML.as_bytes().to_vec()),
                "/api/status" => (200, "application/json", monitor::status_json(&app).to_string().into_bytes()),
                // Debug-only: the raw claude.ai usage JSON.
                "/api/debug-usage-raw" => {
                    let body = match tauri::async_runtime::block_on(api::fetch_raw_usage_json()) {
                        Ok(json) => serde_json::to_string_pretty(&json).unwrap_or_default(),
                        Err(e) => serde_json::json!({ "error": e.message }).to_string(),
                    };
                    (200, "application/json", body.into_bytes())
                }
                // Debug-only: saved cookie names/domains — never values.
                "/api/debug-cookies" => {
                    let list: Vec<_> = store::load_cookie_jar()
                        .iter()
                        .map(|c| serde_json::json!({ "domain": c.domain, "name": c.name }))
                        .collect();
                    (200, "application/json", serde_json::to_string_pretty(&list).unwrap_or_default().into_bytes())
                }
                _ => (404, "text/plain", b"Not found".to_vec()),
            };
            let headers = [
                Header::from_bytes("Content-Type", content_type).unwrap(),
                Header::from_bytes("Access-Control-Allow-Origin", "*").unwrap(),
                Header::from_bytes("Cache-Control", "no-store").unwrap(),
                Header::from_bytes("Connection", "close").unwrap(),
            ];
            let mut response = Response::from_data(body).with_status_code(status);
            for h in headers {
                response.add_header(h);
            }
            let _ = request.respond(response);
        }
    });
}
