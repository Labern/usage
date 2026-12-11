//! The menu bar item, on Windows: Windows has no menu bar text, so the item
//! (icon, then "› 91%  ›  New session at 23:29") is drawn on the taskbar,
//! just before the notification area, in a small borderless window that
//! never takes focus. Clicking it opens the popover beside it, as clicking
//! the Mac's status item does.
//!
//! The taskbar can be on any edge, at either size, and may hide itself:
//! - along a top or bottom taskbar the item reads across, left of the tray;
//! - on a left or right taskbar (too narrow for a line of text) it stacks,
//!   icon over the chosen items, one per line, just above the tray;
//! - it shows the user's chosen line whenever it can: on one line if it fits
//!   between the taskbar's last button and the tray, else on two lines like
//!   the clock; failing that, always at least the icon and percentage;
//! - with auto-hide it comes and goes with the taskbar;
//! - it steps aside for full-screen apps;
//! - Settings › Menu bar › "Show on taskbar" turns it off (the tray icon stays).

use binaria_desktop::geometry::{item_frame, room_for};
pub use binaria_desktop::geometry::Edge;
use binaria_desktop::windows::{full_screen_app_in_front as should_hide, keep_on_top, make_overlay, taskbar, taskbar_buttons_end as read_buttons_end};
use parking_lot::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};
use tauri::webview::WebviewWindowBuilder;
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl};

// The taskbar maths, UI Automation reading and full-screen check live in
// Pax Binaria's binaria-desktop crate (with their tests), so every port shares them.

pub const STRIP: &str = "strip";
/// Gap between the item and the notification area, in logical px.
const GAP: f64 = 6.0;

/// Settings › "Show on taskbar".
static SHOWN: AtomicBool = AtomicBool::new(true);

pub fn set_shown(on: bool) {
    SHOWN.store(on, Ordering::Relaxed);
}

/// The page's content size, logical px.
static CONTENT: Mutex<(f64, f64)> = Mutex::new((0.0, 0.0));
/// Where the item is (physical px, x y w h) and the edge it's on, while it's showing.
static PLACED: Mutex<Option<((f64, f64, f64, f64), Edge)>> = Mutex::new(None);
/// The layout last sent to the page: the edge, the room (logical px) along
/// the taskbar between its buttons and the tray, and the taskbar's thickness
/// (logical px: its height, or its width on a side).
static LAYOUT: Mutex<Option<(Edge, i32, i32)>> = Mutex::new(None);
/// Where the taskbar's buttons end (physical px along the bar), and when that was read.
static BUTTONS_END: Mutex<Option<(Option<i32>, Instant)>> = Mutex::new(None);

/// The edge the taskbar is on, for the popover to open away from it.
pub fn taskbar_edge() -> Option<Edge> {
    taskbar().map(|t| t.edge)
}

/// A work area (physical px: left, top, right, bottom) with an auto-hiding
/// taskbar's band taken out, when the taskbar is on it: windows stop where
/// the taskbar shows, so it never slides over them.
pub fn usable(l: f64, t: f64, r: f64, b: f64) -> (f64, f64, f64, f64) {
    binaria_desktop::windows::usable_work_area(l, t, r, b)
}

pub fn create(app: &AppHandle) -> tauri::Result<()> {
    let win = WebviewWindowBuilder::new(app, STRIP, WebviewUrl::App("strip.html".into()))
        .title("Usage")
        .inner_size(10.0, 10.0)
        .decorations(false)
        .transparent(true)
        .shadow(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .focused(false)
        .visible(false)
        .build()?;
    if let Ok(hwnd) = win.hwnd() {
        make_overlay(hwnd.0 as _);
    }
    #[cfg(debug_assertions)]
    if std::env::var_os("USAGE_DEVTOOLS").is_some() {
        win.open_devtools();
    }
    let app = app.clone();
    // Quick enough to keep up with an auto-hiding taskbar sliding in. Only this
    // thread reads the taskbar's buttons (about once a second).
    std::thread::spawn(move || loop {
        if let Some(bar) = taskbar().filter(|b| b.on_screen()) {
            let stale = BUTTONS_END.lock().map_or(true, |(_, at)| at.elapsed() > Duration::from_millis(900));
            if stale {
                let end = read_buttons_end(&bar);
                *BUTTONS_END.lock() = Some((end, Instant::now()));
            }
        }
        let fast = place(&app);
        std::thread::sleep(Duration::from_millis(if fast { 60 } else { 400 }));
    });
    Ok(())
}

/// The page reports its content size whenever it changes.
pub fn set_content_size(app: &AppHandle, width: f64, height: f64) {
    *CONTENT.lock() = (width, height);
    place(app);
}

/// Tells the page which way to lay the item out and how much room it has
/// (it asks again once loaded).
pub fn send_layout(app: &AppHandle) {
    if let Some((edge, room, thickness)) = *LAYOUT.lock() {
        let _ = app.emit_to(STRIP, "strip-layout", serde_json::json!({ "edge": edge, "vertical": edge.vertical(), "room": room, "thickness": thickness }));
    }
}

/// Debug builds: each placement decision, when it changes, to strip-debug.log.
fn trace(what: String) {
    #[cfg(debug_assertions)]
    {
        use std::io::Write;
        static LAST: Mutex<String> = Mutex::new(String::new());
        if *LAST.lock() == what {
            return;
        }
        *LAST.lock() = what.clone();
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(crate::store::data_dir().join("strip-debug.log")) {
            let _ = writeln!(f, "{} {what}", chrono::Local::now().format("%H:%M:%S%.3f"));
        }
    }
    #[cfg(not(debug_assertions))]
    let _ = what;
}

/// Puts the item on the taskbar. Returns true while the taskbar auto-hides
/// (keep checking often).
fn place(app: &AppHandle) -> bool {
    let Some(win) = app.get_webview_window(STRIP) else { return false };
    let bar = taskbar();
    let fast = bar.as_ref().map_or(false, |b| b.auto_hide);
    let hide_it = || {
        if win.is_visible().unwrap_or(false) {
            let _ = win.hide();
        }
        *PLACED.lock() = None;
    };
    if !SHOWN.load(Ordering::Relaxed) {
        trace("hidden: turned off in Settings".into());
        hide_it();
        return false;
    }
    let Some(bar) = bar.filter(|b| b.on_screen() && !should_hide()) else {
        trace(format!("hidden: taskbar off screen or full-screen app (busy={})", should_hide()));
        hide_it();
        return fast;
    };

    let scale = win.scale_factor().unwrap_or(1.0);
    let gap = GAP * scale;
    let (r, n) = (&bar.rect, &bar.tray);
    let room = room_for(bar.edge, n, BUTTONS_END.lock().and_then(|(end, _)| end), gap, scale);
    // Which way it reads, and what fits, decide its size: tell the page first;
    // it reports its new size, which places it.
    let across = if bar.edge.vertical() { bar.shown.width() } else { bar.shown.height() };
    let thickness = (across as f64 / scale).floor() as i32;
    if *LAYOUT.lock() != Some((bar.edge, room, thickness)) {
        let edge_changed = LAYOUT.lock().map(|l| l.0) != Some(bar.edge);
        *LAYOUT.lock() = Some((bar.edge, room, thickness));
        if edge_changed {
            *CONTENT.lock() = (0.0, 0.0);
        }
        send_layout(app);
    }
    let (cw, ch) = *CONTENT.lock();
    trace(format!("edge={:?} room={room} content={cw}x{ch} notify={},{} end={:?}", bar.edge, n.left, n.top, BUTTONS_END.lock().map(|b| b.0)));
    if cw < 1.0 || ch < 1.0 {
        hide_it();
        return fast;
    }
    let placed = item_frame(bar.edge, r, n, cw, ch, scale, gap);
    if PLACED.lock().map(|p| p.0) != Some(placed) {
        let (x, y, w, h) = placed;
        let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
        let _ = win.set_position(PhysicalPosition::new(x as i32, y as i32));
    }
    *PLACED.lock() = Some((placed, bar.edge));
    if !win.is_visible().unwrap_or(false) {
        let _ = win.show();
    }
    // The taskbar comes forward whenever it's clicked; stay above it.
    if let Ok(hwnd) = win.hwnd() {
        keep_on_top(hwnd.0 as _);
    }
    fast
}

/// Where the item is on screen (physical px), while it's showing.
pub fn rect() -> Option<(f64, f64, f64, f64)> {
    PLACED.lock().map(|p| p.0)
}

/// One frame of the pie's spin when a turn lands.
pub fn pulse_frame(app: &AppHandle, rotation: f32) {
    if let Some(png) = crate::tray::pie_png(app, rotation) {
        let _ = app.emit_to(STRIP, "strip-pulse", png);
    }
}
