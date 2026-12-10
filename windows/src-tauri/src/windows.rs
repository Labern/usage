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

/// The work area of a monitor (physical px: left, top, right, bottom), less
/// the band an auto-hiding taskbar shows in.
fn usable_area(wa: &tauri::PhysicalRect<i32, u32>) -> (f64, f64, f64, f64) {
    let (x, y) = (wa.position.x as f64, wa.position.y as f64);
    crate::strip::usable(x, y, x + wa.size.width as f64, y + wa.size.height as f64)
}

/// Sizes the popover to its content and puts it against the taskbar, on
/// whichever edge that is, with its arrow on the item it opened from; clamped
/// inside the screen. (On the Mac it always hangs below the menu bar.)
pub fn place_popover(app: &AppHandle) {
    use crate::strip::Edge;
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
    let (l, t, r, b) = usable_area(monitor.work_area());

    // The edge to open from: the taskbar's, or failing that the nearest one.
    let edge = crate::strip::taskbar_edge().unwrap_or(if cy > (t + b) / 2.0 { Edge::Bottom } else { Edge::Top });
    let f = popover_frame(edge, (cx, cy), (l, t, r, b), scale, *CONTENT_WIDTH.lock(), *CONTENT_HEIGHT.lock());
    let (x, y, w, h, arrow, max_content) = (f.x, f.y, f.w, f.h, f.arrow, f.max_content);

    let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
    let _ = win.set_position(PhysicalPosition::new(x as i32, y as i32));
    let _ = app.emit_to(POPOVER, "placement", serde_json::json!({ "arrow": arrow, "edge": edge, "maxHeight": max_content }));
}
/// Where the popover goes (physical px), its arrow (logical px along the
/// taskbar side, from the window's corner) and the tallest its content may be.
#[derive(Debug)]
pub(crate) struct PopoverFrame {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    pub arrow: f64,
    pub max_content: f64,
}

/// The popover opens from the taskbar's edge, its arrow on the anchor
/// (centre, physical px), kept inside the usable area (l, t, r, b).
pub(crate) fn popover_frame(
    edge: crate::strip::Edge,
    (cx, cy): (f64, f64),
    (l, t, r, b): (f64, f64, f64, f64),
    scale: f64,
    content_width: f64,
    content_height: f64,
) -> PopoverFrame {
    use crate::strip::Edge;
    let vertical = edge.vertical();
    let max_content = if vertical { (b - t) / scale - MARGIN * 2.0 } else { (b - t) / scale - MARGIN - ARROW };
    let content = content_height.min(max_content);
    let (w, h) = if vertical {
        (((content_width + MARGIN + ARROW) * scale).round(), ((content + MARGIN * 2.0) * scale).round())
    } else {
        (((content_width + MARGIN * 2.0) * scale).round(), ((content + MARGIN + ARROW) * scale).round())
    };
    let clamp_x = |x: f64| x.max(l).min(r - w);
    let clamp_y = |y: f64| y.max(t).min(b - h);
    let (x, y) = match edge {
        Edge::Bottom => (clamp_x(cx - w / 2.0), b - h),
        Edge::Top => (clamp_x(cx - w / 2.0), t),
        Edge::Left => (l, clamp_y(cy - h / 2.0)),
        Edge::Right => (r - w, clamp_y(cy - h / 2.0)),
    };
    let arrow = if vertical { (cy - y) / scale } else { (cx - x) / scale };
    PopoverFrame { x, y, w, h, arrow, max_content }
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

/// The window follows the page's height, keeping its top edge where it is,
/// never taller than the screen below its top (the page scrolls instead).
pub fn fit_height(app: &AppHandle, win: &tauri::WebviewWindow, wanted: f64) {
    let (Ok(size), Ok(pos)) = (win.inner_size(), win.outer_position()) else { return };
    let scale = win.scale_factor().unwrap_or(1.0);
    let mut h = wanted.ceil();
    if let Some(m) = app.monitor_from_point(pos.x as f64 + 1.0, pos.y as f64 + 1.0).ok().flatten() {
        let room = ((usable_area(m.work_area()).3 - pos.y as f64) / scale - 8.0).max(200.0);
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
    let (ul, ut, ur, ub) = usable_area(wa);
    let screen = Rect { x: l(ul), y: l(ut), width: l(ur - ul), height: l(ub - ut) };
    let a = Rect { x: l(anchor.x), y: l(anchor.y), width: l(anchor.width), height: l(anchor.height) };
    let (ow, oh) = (l(outer.width as f64), l(outer.height as f64));
    let x = if (gap - 14.0).abs() < 0.01 {
        // Left of the popover, or right of it when the taskbar is on the left.
        let side = if a.x - ow - gap >= screen.x { WindowSide::Left } else { WindowSide::Right };
        target_window_x(ow, a, side, screen)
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

#[cfg(test)]
mod popover_frame_tests {
    //! The popover against a taskbar on each edge, at 2880×1800 and 225%.
    use super::*;
    use crate::strip::Edge;

    const S: f64 = 2.25;
    // Usable areas with the taskbar taken out, and the item's centre on it.
    fn cases() -> Vec<(Edge, (f64, f64, f64, f64), (f64, f64))> {
        vec![
            (Edge::Bottom, (0.0, 0.0, 2880.0, 1692.0), (2180.0, 1746.0)),
            (Edge::Top, (0.0, 108.0, 2880.0, 1800.0), (2180.0, 54.0)),
            (Edge::Left, (140.0, 0.0, 2880.0, 1800.0), (70.0, 1150.0)),
            (Edge::Right, (0.0, 0.0, 2740.0, 1800.0), (2810.0, 1150.0)),
        ]
    }

    #[test]
    fn opens_against_the_taskbar_inside_the_usable_area() {
        for (edge, (l, t, r, b), c) in cases() {
            let f = popover_frame(edge, c, (l, t, r, b), S, 400.0, 600.0);
            assert!(f.x >= l && f.y >= t && f.x + f.w <= r && f.y + f.h <= b, "{edge:?}: {f:?}");
            match edge {
                Edge::Bottom => assert_eq!(f.y + f.h, b),
                Edge::Top => assert_eq!(f.y, t),
                Edge::Left => assert_eq!(f.x, l),
                Edge::Right => assert_eq!(f.x + f.w, r),
            }
        }
    }

    #[test]
    fn the_arrow_points_at_the_item() {
        for (edge, area, (cx, cy)) in cases() {
            let f = popover_frame(edge, (cx, cy), area, S, 400.0, 600.0);
            let at = if edge.vertical() { f.y + f.arrow * S } else { f.x + f.arrow * S };
            let want = if edge.vertical() { cy } else { cx };
            assert!((at - want).abs() < 0.5, "{edge:?}: arrow at {at}, item at {want}");
            let along = if edge.vertical() { f.h } else { f.w } / S;
            assert!(f.arrow > 0.0 && f.arrow < along, "{edge:?}: {} of {along}", f.arrow);
        }
    }

    #[test]
    fn a_tall_popover_is_capped_to_the_screen() {
        for (edge, (l, t, r, b), c) in cases() {
            let f = popover_frame(edge, c, (l, t, r, b), S, 400.0, 5000.0);
            assert!(f.h <= b - t + 1.0, "{edge:?}: {} > {}", f.h, b - t);
            assert!(f.max_content < 5000.0);
        }
    }
}