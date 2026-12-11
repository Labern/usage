pub mod api;
pub mod core;
pub mod monitor;
pub mod scan;
pub mod sentinel;
pub mod server;
pub mod store;
pub mod strip;
pub mod tray;
pub mod windows;

use monitor::Monitor;
use tauri::{AppHandle, Manager, WebviewWindow};
use tauri_plugin_autostart::ManagerExt as _;
use tauri_plugin_global_shortcut::{Code, Modifiers, Shortcut, ShortcutState};

/// The user's regional time format (Control Panel → Region): 24-hour unless
/// the short-time pattern uses a 12-hour "h".
fn system_uses_24h() -> bool {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey(r"Control Panel\International")
        .and_then(|k| k.get_value::<String, _>("sShortTime"))
        .map(|f| !f.contains('h') || f.contains('H'))
        .unwrap_or(true)
}

fn open_url(url: &str) {
    use std::os::windows::process::CommandExt;
    let _ = std::process::Command::new("rundll32")
        .args(["url.dll,FileProtocolHandler", url])
        .creation_flags(0x0800_0000) // CREATE_NO_WINDOW
        .spawn();
}

/// Opens a URL in Chrome specifically, falling back to the default browser.
fn open_in_chrome(url: &str) {
    let candidates = [
        std::env::var("ProgramFiles").ok().map(|p| format!(r"{p}\Google\Chrome\Application\chrome.exe")),
        std::env::var("ProgramFiles(x86)").ok().map(|p| format!(r"{p}\Google\Chrome\Application\chrome.exe")),
        std::env::var("LOCALAPPDATA").ok().map(|p| format!(r"{p}\Google\Chrome\Application\chrome.exe")),
    ];
    match candidates.into_iter().flatten().find(|p| std::path::Path::new(p).exists()) {
        Some(chrome) => {
            let _ = std::process::Command::new(chrome).arg(url).spawn();
        }
        None => open_url(url),
    }
}

fn apply_launch_at_login(app: &AppHandle, enabled: bool) {
    // Dev builds would register the debug exe; only release builds touch it.
    if cfg!(debug_assertions) {
        return;
    }
    let al = app.autolaunch();
    if enabled {
        if !al.is_enabled().unwrap_or(false) {
            let _ = al.enable();
        }
    } else {
        let _ = al.disable();
    }
}

// MARK: - Commands

#[tauri::command]
fn get_state(app: AppHandle) -> monitor::Snapshot {
    monitor::snapshot(&app)
}

#[tauri::command]
fn refresh_now(app: AppHandle) {
    monitor::refresh_now(app);
}

/// Async: on Windows a window built inside a synchronous command never gets
/// its web view going.
#[tauri::command]
async fn open_window(app: AppHandle, kind: String) {
    match kind.as_str() {
        "connect" => {
            let _ = windows::open_connect(&app);
        }
        other => windows::open_aux(&app, other),
    }
}

#[tauri::command]
fn window_ready(app: AppHandle, window: WebviewWindow, content_height: Option<f64>) {
    windows::window_ready(&app, window.label(), content_height);
}

/// Settings: the window follows the page's height as rows appear or go.
#[tauri::command]
fn fit_window(app: AppHandle, window: WebviewWindow, content_height: f64) {
    windows::fit_height(&app, &window, content_height);
}

/// The × and Esc.
#[tauri::command]
fn close_window(window: WebviewWindow) {
    if window.label() == "feedback" {
        let _ = window.destroy();
    } else {
        let _ = window.hide();
    }
}

#[tauri::command]
fn apply_preset(app: AppHandle, look: store::MenuBarLook) {
    {
        let m = app.state::<Monitor>();
        let mut s = m.0.lock();
        s.settings.apply_preset(look);
        store::save_settings(&s.settings);
    }
    monitor::broadcast(&app);
}

#[tauri::command]
fn strip_size(app: AppHandle, width: f64, height: f64) {
    strip::set_content_size(&app, width, height);
}

/// The taskbar page has loaded: which way should it read?
#[tauri::command]
fn strip_ready(app: AppHandle) {
    strip::send_layout(&app);
}

#[tauri::command]
fn strip_click(app: AppHandle) {
    windows::toggle_popover_from(&app, windows::Anchor::Strip);
}

/// Script errors from the pages, kept in js-errors.log beside the settings.
#[tauri::command]
fn js_error(page: String, message: String) {
    use std::io::Write;
    eprintln!("[{page}] {message}");
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(store::data_dir().join("js-errors.log")) {
        let _ = writeln!(f, "{} [{page}] {message}", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"));
    }
}

#[tauri::command]
fn manual_text() -> &'static str {
    include_str!("../../../MANUAL.md")
}

fn os_version() -> String {
    use winreg::{enums::HKEY_LOCAL_MACHINE, RegKey};
    let k = RegKey::predef(HKEY_LOCAL_MACHINE).open_subkey(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion");
    let get = |n: &str| k.as_ref().ok().and_then(|k| k.get_value::<String, _>(n).ok()).unwrap_or_default();
    let build: u32 = get("CurrentBuild").parse().unwrap_or(0);
    let name = if build >= 22000 { "Windows 11" } else { "Windows 10" };
    format!("{name} {} (build {build})", get("DisplayVersion"))
}

/// Feedback, posted to paradoxica.co.uk/api/feedback (which emails
/// help@paradoxica.co.uk). If the site doesn't answer, the same message opens
/// in a new email so nothing written is lost. Returns "sent" or "emailed".
#[tauri::command]
async fn send_feedback(text: String) -> String {
    const ADDRESS: &str = "help@paradoxica.co.uk";
    let text = text.trim().to_string();
    let first = text.lines().next().unwrap_or("").trim().to_string();
    let short = if first.chars().count() > 60 { first.chars().take(57).collect::<String>() + "…" } else { first };
    let subject = format!("USAGE {}", if short.is_empty() { "feedback".to_string() } else { short });
    let version = env!("CARGO_PKG_VERSION");
    let os = os_version();
    let body = serde_json::json!({
        "app": "Usage", "to": ADDRESS, "subject": subject, "email": "",
        "version": version, "macOS": os, "os": os, "message": text,
    });
    let ok = match reqwest::Client::builder().timeout(std::time::Duration::from_secs(12)).build() {
        Ok(c) => c
            .post("https://paradoxica.co.uk/api/feedback")
            .json(&body)
            .send()
            .await
            .map(|r| r.status().is_success())
            .unwrap_or(false),
        Err(_) => false,
    };
    if ok {
        return "sent".into();
    }
    let enc = |s: &str| {
        s.bytes()
            .map(|b| match b {
                b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (b as char).to_string(),
                _ => format!("%{b:02X}"),
            })
            .collect::<String>()
    };
    let mail_body = format!("{text}\n\nUsage {version} · {os}");
    open_url(&format!("mailto:{ADDRESS}?subject={}&body={}", enc(&subject), enc(&mail_body)));
    "emailed".into()
}

pub fn quit_app(app: &AppHandle) {
    monitor::save_offsets_now();
    app.exit(0);
}

#[tauri::command]
fn popover_content_height(app: AppHandle, width: f64, height: f64) {
    windows::set_popover_content_size(&app, width, height);
}

#[tauri::command]
fn set_settings(app: AppHandle, settings: store::AppSettings) {
    let settings = settings.minimalist_only();
    let launch_changed = {
        let m = app.state::<Monitor>();
        let mut s = m.0.lock();
        let changed = s.settings.launch_at_login != settings.launch_at_login;
        s.settings = settings.clone();
        store::save_settings(&s.settings);
        strip::set_shown(s.settings.show_on_taskbar);
        changed
    };
    if launch_changed {
        apply_launch_at_login(&app, settings.launch_at_login);
    }
    monitor::broadcast(&app);
}

#[tauri::command]
fn get_insights(app: AppHandle) -> Vec<core::Insight> {
    app.state::<Monitor>().0.lock().insights.clone()
}

#[tauri::command]
fn rescan_insights(app: AppHandle) {
    monitor::refresh_insights(&app);
}

#[tauri::command]
async fn turn_history(hours: f64) -> Vec<scan::TurnHistoryEntry> {
    tauri::async_runtime::spawn_blocking(move || scan::scan_turn_history(hours))
        .await
        .unwrap_or_default()
}

#[tauri::command]
async fn connect_done(app: AppHandle) {
    windows::connect_done(app).await;
}

#[tauri::command]
fn open_link(url: String, chrome: bool) {
    if chrome {
        open_in_chrome(&url);
    } else {
        open_url(&url);
    }
}

#[tauri::command]
fn quit(app: AppHandle) {
    quit_app(&app);
}

// MARK: - App

pub fn run() {
    core::USE_24H.store(system_uses_24h(), std::sync::atomic::Ordering::Relaxed);
    let ctrl_e = Shortcut::new(Some(Modifiers::CONTROL), Code::KeyE);

    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            windows::show_popover(app);
        }))
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, None))
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_shortcuts([ctrl_e])
                .expect("Ctrl+E shortcut")
                .with_handler(move |app, shortcut, event| {
                    if *shortcut == ctrl_e && event.state() == ShortcutState::Pressed {
                        windows::toggle_popover(app);
                    }
                })
                .build(),
        )
        .manage(Monitor::new(system_uses_24h()))
        .invoke_handler(tauri::generate_handler![
            get_state,
            refresh_now,
            open_window,
            window_ready,
            fit_window,
            close_window,
            popover_content_height,
            set_settings,
            apply_preset,
            strip_size,
            strip_click,
            strip_ready,
            manual_text,
            js_error,
            send_feedback,
            get_insights,
            rescan_insights,
            turn_history,
            connect_done,
            open_link,
            quit
        ])
        .setup(|app| {
            let handle = app.handle().clone();
            let (launch, shown) = {
                let m = handle.state::<Monitor>();
                let s = m.0.lock();
                (s.settings.launch_at_login, s.settings.show_on_taskbar)
            };
            apply_launch_at_login(&handle, launch);
            strip::set_shown(shown);
            tray::create(&handle)?;
            windows::create_popover(&handle)?;
            strip::create(&handle)?;
            monitor::start(&handle);
            // The phone dashboard answers on the local network: personal builds only
            // (`--features personal`), as on the Mac.
            if cfg!(feature = "personal") {
                server::start(handle.clone());
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building Usage")
        .run(|_app, event| match event {
            // A tray app keeps running with no windows open.
            tauri::RunEvent::ExitRequested { api, code, .. } if code.is_none() => api.prevent_exit(),
            tauri::RunEvent::Exit => monitor::save_offsets_now(),
            _ => {}
        });
}
