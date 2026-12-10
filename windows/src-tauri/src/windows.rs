//! Window management: the popover above the tray (the Mac NSPopover), the
//! Settings / Insights / Turn History windows that open beside it, and the
//! one-time login window.

use crate::core::{target_window_x, Rect, WindowSide};
use crate::{api, monitor, store, tray};
use parking_lot::Mutex;
use std::collections::HashMap;
use std::time::{Duration, Instant};
use tauri::webview::{WebviewBuilder, WebviewWindowBuilder};
use tauri::window::{Color, WindowBuilder};
use tauri::{
    AppHandle, Emitter, LogicalPosition, LogicalSize, Manager, PhysicalPosition, PhysicalSize, Theme,
    WebviewUrl, WindowEvent,
};

pub const POPOVER: &str = "popover";
pub const POPOVER_WIDTH: f64 = 400.0;
/// Transparent margin around the popover panel for its shadow.
pub const MARGIN: f64 = 14.0;
/// Height of the arrow pointing at the tray icon.
pub const ARROW: f64 = 11.0;
const OWN_WINDOWS: [&str; 7] = [POPOVER, "settings", "feedback", "manual", "insights", "history", "connect"];
/// The connect window's bar (the Mac's, unchanged).
const BG: Color = Color(15, 12, 41, 255);
/// ★★★★★ × PARADOX: pure black.
const BLACK: Color = Color(0, 0, 0, 255);

/// What the popover hangs from: the taskbar text (the menu bar item) or the tray icon.
#[derive(Clone, Copy, PartialEq)]
pub enum Anchor {
    Auto,
    Strip,
    Tray,
}
static ANCHOR: Mutex<Anchor> = Mutex::new(Anchor::Auto);

static CONTENT_HEIGHT: Mutex<f64> = Mutex::new(700.0);
/// The panel's width (the Size setting scales it), logical px.
static CONTENT_WIDTH: Mutex<f64> = Mutex::new(POPOVER_WIDTH);
static LAST_AUTO_HIDE: Mutex<Option<Instant>> = Mutex::new(None);
/// Where each auxiliary window should open: the anchor (physical px) captured
/// when it was requested, consumed once its page reports it's ready.
static PENDING_ANCHOR: Mutex<Option<HashMap<String, Rect>>> = Mutex::new(None);

fn any_own_window_focused(app: &AppHandle) -> bool {
    OWN_WINDOWS.iter().any(|l| app.get_window(l).and_then(|w| w.is_focused().ok()).unwrap_or(false))
}

/// The Mac popover is "semitransient" plus a global outside-click monitor:
/// it stays open while you use the app's own windows, and closes the moment
/// you click anywhere else. Same rule here, driven by focus.
fn schedule_focus_check(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(150));
        if any_own_window_focused(&app) {
            return;
        }
        if let Some(p) = app.get_webview_window(POPOVER) {
            if p.is_visible().unwrap_or(false) {
                let _ = p.hide();
                *LAST_AUTO_HIDE.lock() = Some(Instant::now());
            }
        }
        // Settings closes when you go to another app, like a popover; it stays
        // open while you use Usage's own windows (Feedback, the Manual).
        if let Some(s) = app.get_webview_window("settings") {
            if s.is_visible().unwrap_or(false) {
                let _ = s.hide();
            }
        }
    });
}

// MARK: - Popover

pub fn create_popover(app: &AppHandle) -> tauri::Result<()> {
    let win = WebviewWindowBuilder::new(app, POPOVER, WebviewUrl::App("popover.html".into()))
        .title("Usage")
        .inner_size(POPOVER_WIDTH + MARGIN * 2.0, 700.0)
        .decorations(false)
        .transparent(true)
        .shadow(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .visible(false)
        .focused(false)
        .build()?;
    let handle = app.clone();
    win.on_window_event(move |e| {
        if let WindowEvent::Focused(false) = e {
            schedule_focus_check(&handle);
        }
    });
    Ok(())
}

fn popover_anchor(app: &AppHandle) -> (f64, f64, f64, f64) {
    let anchor = *ANCHOR.lock();
    if anchor != Anchor::Tray {
        if let Some(r) = crate::strip::rect() {
            return r;
        }
    }
    if let Some(r) = tray::tray_rect(app) {
        // An icon hidden in the overflow flyout reports a rect off the taskbar; fall back below.
        if r.2 > 0.0 {
            return r;
        }
    }
    // No tray position known: bottom-right corner of the primary work area.
    let m = app.primary_monitor().ok().flatten();
    match m {
        Some(m) => {
            let wa = m.work_area();
            ((wa.position.x + wa.size.width as i32 - 40) as f64, (wa.position.y + wa.size.height as i32) as f64, 24.0, 40.0)
        }
        None => (1000.0, 1000.0, 24.0, 40.0),
    }
}

/// Sizes the popover to its content and puts it against the taskbar with its
/// arrow on the tray icon, clamped inside the screen.
pub fn place_popover(app: &AppHandle) {
    let Some(win) = app.get_webview_window(POPOVER) else { return };
    let (ax, ay, aw, ah) = popover_anchor(app);
    let (cx, cy) = (ax + aw / 2.0, ay + ah / 2.0);
    let monitor = app
        .monitor_from_point(cx, cy)
        .ok()
        .flatten()
        .or_else(|| app.primary_monitor().ok().flatten());
    let Some(monitor) = monitor else { return };
    let scale = monitor.scale_factor();
    let wa = monitor.work_area();
    let (wx, wy, ww, wh) = (wa.position.x as f64, wa.position.y as f64, wa.size.width as f64, wa.size.height as f64);

    // An auto-hiding taskbar leaves the work area the whole screen: stop above
    // where the taskbar shows, as the Mac popover hangs below the menu bar.
    let bottom = match crate::strip::bottom_taskbar_top() {
        Some((top, left, right)) if left < wx + ww && right > wx && top > wy => top.min(wy + wh),
        _ => wy + wh,
    };
    let wh = bottom - wy;
    let content = *CONTENT_HEIGHT.lock();
    let max_content = wh / scale - MARGIN - ARROW;
    let content = content.min(max_content);
    let w = ((*CONTENT_WIDTH.lock() + MARGIN * 2.0) * scale).round();
    let h = ((content + MARGIN + ARROW) * scale).round();
    let edge_bottom = cy > wy + wh / 2.0;
    let x = (cx - w / 2.0).max(wx).min(wx + ww - w);
    let y = if edge_bottom { wy + wh - h } else { wy };

    let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
    let _ = win.set_position(PhysicalPosition::new(x as i32, y as i32));
    let _ = app.emit_to(
        POPOVER,
        "placement",
        serde_json::json!({ "arrowX": (cx - x) / scale, "edge": if edge_bottom { "bottom" } else { "top" }, "maxHeight": max_content }),
    );
}

pub fn show_popover(app: &AppHandle) {
    *ANCHOR.lock() = Anchor::Auto;
    show_popover_at(app);
}

fn show_popover_at(app: &AppHandle) {
    let Some(win) = app.get_webview_window(POPOVER) else { return };
    place_popover(app);
    let _ = win.show();
    let _ = win.set_focus();
    let _ = app.emit_to(POPOVER, "popover-shown", ());
}

pub fn hide_popover(app: &AppHandle) {
    if let Some(win) = app.get_webview_window(POPOVER) {
        let _ = win.hide();
    }
}

fn popover_visible(app: &AppHandle) -> bool {
    app.get_webview_window(POPOVER).and_then(|w| w.is_visible().ok()).unwrap_or(false)
}

/// Ctrl+E.
pub fn toggle_popover(app: &AppHandle) {
    if popover_visible(app) {
        hide_popover(app);
    } else {
        show_popover(app);
    }
}

/// A click on the tray icon or the taskbar text. Clicking elsewhere takes
/// focus from the popover first, which already closed it — that click must
/// not reopen it.
pub fn toggle_popover_from(app: &AppHandle, anchor: Anchor) {
    if popover_visible(app) {
        hide_popover(app);
        return;
    }
    let recently_hidden = LAST_AUTO_HIDE.lock().map_or(false, |t| t.elapsed() < Duration::from_millis(450));
    if !recently_hidden {
        *ANCHOR.lock() = anchor;
        show_popover_at(app);
    }
}

pub fn set_popover_content_size(app: &AppHandle, width: f64, height: f64) {
    let changed = {
        let (mut h, mut w) = (CONTENT_HEIGHT.lock(), CONTENT_WIDTH.lock());
        let changed = (*h - height).abs() > 0.5 || (*w - width).abs() > 0.5;
        *h = height;
        *w = width;
        changed
    };
    if changed && popover_visible(app) {
        place_popover(app);
    }
}

// MARK: - Auxiliary windows (Settings, Insights, Turn History)

fn anchor_rect(app: &AppHandle) -> Rect {
    if let Some(p) = app.get_webview_window(POPOVER) {
        if p.is_visible().unwrap_or(false) {
            if let (Ok(pos), Ok(size), Ok(scale)) = (p.outer_position(), p.outer_size(), p.scale_factor()) {
                // The visible panel, not the transparent margin around it.
                let m = MARGIN * scale;
                return Rect { x: pos.x as f64 + m, y: pos.y as f64 + m, width: size.width as f64 - 2.0 * m, height: size.height as f64 - m };
            }
        }
    }
    let (x, y, w, h) = popover_anchor(app);
    Rect { x, y, width: w, height: h }
}

/// Feedback and the Manual open to the left of Settings, top edges level,
/// when there's room; otherwise centred.
fn settings_rect(app: &AppHandle) -> Option<Rect> {
    let s = app.get_webview_window("settings")?;
    if !s.is_visible().unwrap_or(false) {
        return None;
    }
    let (pos, size) = (s.outer_position().ok()?, s.outer_size().ok()?);
    Some(Rect { x: pos.x as f64, y: pos.y as f64, width: size.width as f64, height: size.height as f64 })
}

pub fn open_aux(app: &AppHandle, kind: &str) {
    // (title, width, height, page, resizable, min size)
    let (title, w, h, page, resizable, min) = match kind {
        "settings" => ("Usage Settings", 420.0, 700.0, "settings.html", false, None),
        "feedback" => ("Send feedback", 560.0, 380.0, "feedback.html", true, Some((520.0, 340.0))),
        "manual" => ("Manual", 760.0, 720.0, "manual.html", true, Some((420.0, 320.0))),
        "insights" => ("Claude Usage Insights", 460.0, 560.0, "insights.html", false, None),
        "history" => ("Turn History", 480.0, 620.0, "history.html", false, None),
        _ => return,
    };
    // Like the Mac's window controllers: an existing window is just brought back.
    // Feedback is a fresh page each time (the Mac makes a new one).
    if let Some(win) = app.get_webview_window(kind) {
        if kind == "feedback" {
            let _ = win.destroy();
        } else {
            if kind == "manual" {
                if let Some(anchor) = settings_rect(app) {
                    position_beside(app, &win, anchor, 16.0);
                }
            }
            let _ = win.show();
            let _ = win.unminimize();
            let _ = win.set_focus();
            let _ = app.emit_to(kind, "shown", ());
            return;
        }
    }
    let anchor = match kind {
        "feedback" | "manual" => settings_rect(app),
        _ => Some(anchor_rect(app)),
    };
    if let Some(anchor) = anchor {
        PENDING_ANCHOR.lock().get_or_insert_with(HashMap::new).insert(kind.to_string(), anchor);
    }
    let black = matches!(kind, "settings" | "feedback" | "manual");
    let mut builder = WebviewWindowBuilder::new(app, kind, WebviewUrl::App(page.into()))
        .title(title)
        .inner_size(w, h)
        .resizable(resizable)
        .maximizable(false)
        .minimizable(!black)
        .always_on_top(true)
        .theme(Some(Theme::Dark))
        .background_color(if black { BLACK } else { BG })
        .decorations(!black)
        // A menu bar app: no Dock icon on the Mac, so no taskbar button here.
        .skip_taskbar(black)
        .shadow(true)
        .center()
        .visible(false);
    if let Some((mw, mh)) = min {
        builder = builder.min_inner_size(mw, mh);
    }
    let built = builder.build();
    let Ok(win) = built else { return };
    if std::env::var_os("USAGE_DEVTOOLS").is_some() {
        win.open_devtools();
    }
    let handle = app.clone();
    let label = kind.to_string();
    win.on_window_event(move |e| match e {
        WindowEvent::CloseRequested { api, .. } => {
            api.prevent_close();
            if let Some(w) = handle.get_webview_window(&label) {
                let _ = w.hide();
            }
        }
        WindowEvent::Focused(false) => schedule_focus_check(&handle),
        _ => {}
    });
}

/// Called by each auxiliary page once it has rendered: fit its height (if it
/// asks), put it beside the popover, top-aligned, and show it.
pub fn window_ready(app: &AppHandle, label: &str, content_height: Option<f64>) {
    let Some(win) = app.get_webview_window(label) else { return };
    if let Some(h) = content_height {
        fit_height(app, &win, h);
    }
    let anchor = PENDING_ANCHOR.lock().as_mut().and_then(|m| m.remove(label));
    if let Some(anchor) = anchor {
        let gap = if matches!(label, "feedback" | "manual") { 16.0 } else { 14.0 };
        position_beside(app, &win, anchor, gap);
        // Moved: fit again to the room below its new top.
        if let Some(h) = content_height {
            fit_height(app, &win, h);
        }
    }
    let _ = win.show();
    let _ = win.set_focus();
}

/// The bottom of the work area (physical px), or the top of an auto-hiding
/// taskbar on it: windows stop above where the taskbar shows.
fn usable_bottom(wa: &tauri::PhysicalRect<i32, u32>) -> f64 {
    let bottom = (wa.position.y + wa.size.height as i32) as f64;
    match crate::strip::bottom_taskbar_top() {
        Some((top, left, right)) if left < (wa.position.x + wa.size.width as i32) as f64 && right > wa.position.x as f64 => bottom.min(top),
        _ => bottom,
    }
}

/// The window follows the page's height, keeping its top edge where it is,
/// never taller than the screen below its top (the page scrolls instead).
pub fn fit_height(app: &AppHandle, win: &tauri::WebviewWindow, wanted: f64) {
    let (Ok(size), Ok(pos)) = (win.inner_size(), win.outer_position()) else { return };
    let scale = win.scale_factor().unwrap_or(1.0);
    let mut h = wanted.ceil();
    if let Some(m) = app.monitor_from_point(pos.x as f64 + 1.0, pos.y as f64 + 1.0).ok().flatten() {
        let room = ((usable_bottom(m.work_area()) - pos.y as f64) / scale - 8.0).max(200.0);
        h = h.min(room);
    }
    if (size.height as f64 / scale - h).abs() > 0.5 {
        let _ = win.set_size(LogicalSize::new(size.width as f64 / scale, h));
    }
}

fn position_beside(app: &AppHandle, win: &tauri::WebviewWindow, anchor: Rect, gap: f64) {
    let monitor = app
        .monitor_from_point(anchor.x + anchor.width / 2.0, anchor.y + anchor.height / 2.0)
        .ok()
        .flatten()
        .or_else(|| app.primary_monitor().ok().flatten());
    let (Some(monitor), Ok(outer)) = (monitor, win.outer_size()) else { return };
    let scale = monitor.scale_factor();
    let wa = monitor.work_area();
    // targetWindowX works in points; convert physical → logical and back.
    let l = |v: f64| v / scale;
    let screen = Rect { x: l(wa.position.x as f64), y: l(wa.position.y as f64), width: l(wa.size.width as f64), height: l(usable_bottom(wa) - wa.position.y as f64) };
    let a = Rect { x: l(anchor.x), y: l(anchor.y), width: l(anchor.width), height: l(anchor.height) };
    let (ow, oh) = (l(outer.width as f64), l(outer.height as f64));
    let x = if (gap - 14.0).abs() < 0.01 {
        target_window_x(ow, a, WindowSide::Left, screen)
    } else if a.x - gap - ow >= screen.x {
        a.x - gap - ow
    } else {
        // No room to the left: centred on the screen.
        let _ = win.center();
        return;
    };
    let y = a.y.min(screen.y + screen.height - oh).max(screen.y);
    let _ = win.set_position(PhysicalPosition::new((x * scale).round() as i32, (y * scale).round() as i32));
}

// MARK: - Connect (one-time login) window

pub const CONNECT_BAR_HEIGHT: f64 = 44.0;

pub fn open_connect(app: &AppHandle) -> tauri::Result<()> {
    if let Some(w) = app.get_window("connect") {
        let _ = w.show();
        let _ = w.set_focus();
        return Ok(());
    }
    let (width, height) = (900.0, 700.0);
    let win = WindowBuilder::new(app, "connect")
        .title("Connect Claude Account")
        .inner_size(width, height)
        .center()
        .theme(Some(Theme::Dark))
        .background_color(BG)
        .build()?;
    let ua = api::edge_user_agent();
    win.add_child(
        WebviewBuilder::new("connectbar", WebviewUrl::App("connect.html".into())).background_color(BG),
        LogicalPosition::new(0.0, 0.0),
        LogicalSize::new(width, CONNECT_BAR_HEIGHT),
    )?;
    win.add_child(
        WebviewBuilder::new("claude", WebviewUrl::External("https://claude.ai/login".parse().unwrap())).user_agent(&ua),
        LogicalPosition::new(0.0, CONNECT_BAR_HEIGHT),
        LogicalSize::new(width, height - CONNECT_BAR_HEIGHT),
    )?;
    let handle = app.clone();
    win.on_window_event(move |e| match e {
        WindowEvent::Resized(size) => {
            let Some(w) = handle.get_window("connect") else { return };
            let scale = w.scale_factor().unwrap_or(1.0);
            let (lw, lh) = (size.width as f64 / scale, size.height as f64 / scale);
            if lw < 1.0 || lh < 1.0 {
                return; // minimised
            }
            if let Some(bar) = handle.get_webview("connectbar") {
                let _ = bar.set_size(LogicalSize::new(lw, CONNECT_BAR_HEIGHT));
            }
            if let Some(web) = handle.get_webview("claude") {
                let _ = web.set_position(LogicalPosition::new(0.0, CONNECT_BAR_HEIGHT));
                let _ = web.set_size(LogicalSize::new(lw, (lh - CONNECT_BAR_HEIGHT).max(1.0)));
            }
        }
        WindowEvent::Focused(false) => schedule_focus_check(&handle),
        _ => {}
    });
    Ok(())
}

/// "Done — I'm logged in": copy the login cookies out of the browser into our
/// own file (exactly what the Mac does), close the window and sync.
pub async fn connect_done(app: AppHandle) {
    let set_status = |msg: &str| {
        app.state::<monitor::Monitor>().0.lock().status_message = msg.to_string();
        monitor::broadcast(&app);
    };
    set_status("Saving your session…");
    let cookies = app
        .get_webview("claude")
        .and_then(|w| w.cookies_for_url("https://claude.ai/".parse().unwrap()).ok())
        .unwrap_or_default();
    let jar: Vec<store::SavedCookie> = cookies
        .iter()
        .filter(|c| c.domain().map_or(true, |d| d.contains("claude.ai")))
        .map(|c| store::SavedCookie {
            name: c.name().to_string(),
            value: c.value().to_string(),
            domain: c.domain().unwrap_or("claude.ai").to_string(),
        })
        .collect();
    if let Some(w) = app.get_window("connect") {
        let _ = w.destroy();
    }
    if jar.is_empty() {
        set_status("Didn't see a logged-in session — make sure the page showed you logged in before clicking Done, then try again.");
        return;
    }
    store::save_cookie_jar(&jar);
    store::save_session_info(&store::SessionInfo { user_agent: api::edge_user_agent() });
    set_status("Checking for a valid session…");
    monitor::refresh_now(app.clone());
}
