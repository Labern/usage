//! The menu bar item, on Windows: Windows has no menu bar text, so the item
//! (icon, then "› 91%  ›  New session at 23:29") is drawn on the taskbar,
//! just left of the notification area, in a small borderless window that
//! never takes focus. Clicking it opens the popover above it, as clicking the
//! Mac's status item does. It steps aside for full-screen apps and an
//! auto-hiding taskbar.

use parking_lot::Mutex;
use std::time::Duration;
use tauri::webview::WebviewWindowBuilder;
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl};
use windows::core::w;
use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::UI::Shell::{
    SHAppBarMessage, SHQueryUserNotificationState, ABM_GETSTATE, APPBARDATA, QUNS_BUSY, QUNS_PRESENTATION_MODE,
    QUNS_RUNNING_D3D_FULL_SCREEN,
};
use windows::Win32::UI::WindowsAndMessaging::{
    FindWindowExW, FindWindowW, GetWindowLongPtrW, GetWindowRect, SetWindowLongPtrW, SetWindowPos, GWL_EXSTYLE,
    HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
};

pub const STRIP: &str = "strip";
/// Gap between the text and the notification area, in logical px.
const GAP: f64 = 6.0;

/// The page's content size, logical px.
static CONTENT: Mutex<(f64, f64)> = Mutex::new((0.0, 0.0));
/// Where the strip is (physical px), when it's showing.
static PLACED: Mutex<Option<(f64, f64, f64, f64)>> = Mutex::new(None);

fn rect_of(h: HWND) -> Option<RECT> {
    let mut r = RECT::default();
    unsafe { GetWindowRect(h, &mut r).ok()? };
    Some(r)
}

/// The primary taskbar and its notification area (tray icons and clock), physical px.
fn taskbar() -> Option<(RECT, RECT)> {
    unsafe {
        let bar = FindWindowW(w!("Shell_TrayWnd"), None).ok()?;
        let bar_rect = rect_of(bar)?;
        let notify = FindWindowExW(Some(bar), None, w!("TrayNotifyWnd"), None)
            .ok()
            .and_then(rect_of)
            .unwrap_or(RECT { left: bar_rect.right - 200, ..bar_rect });
        Some((bar_rect, notify))
    }
}

/// Full-screen video, a game, a presentation, or a taskbar that hides itself:
/// the menu bar text gets out of the way.
fn should_hide() -> bool {
    unsafe {
        let mut abd = APPBARDATA { cbSize: std::mem::size_of::<APPBARDATA>() as u32, ..Default::default() };
        if SHAppBarMessage(ABM_GETSTATE, &mut abd) & 1 != 0 {
            return true; // ABS_AUTOHIDE
        }
        matches!(SHQueryUserNotificationState(), Ok(s) if s == QUNS_BUSY || s == QUNS_RUNNING_D3D_FULL_SCREEN || s == QUNS_PRESENTATION_MODE)
    }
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
        unsafe {
            let hwnd = HWND(hwnd.0 as _);
            let ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
            SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex | (WS_EX_NOACTIVATE.0 | WS_EX_TOOLWINDOW.0) as isize);
        }
    }
    let app = app.clone();
    std::thread::spawn(move || loop {
        place(&app);
        std::thread::sleep(Duration::from_millis(400));
    });
    Ok(())
}

/// The page reports its content size whenever it changes.
pub fn set_content_size(app: &AppHandle, width: f64, height: f64) {
    *CONTENT.lock() = (width, height);
    place(app);
}

fn place(app: &AppHandle) {
    let Some(win) = app.get_webview_window(STRIP) else { return };
    let (cw, _) = *CONTENT.lock();
    let hide = should_hide() || cw < 1.0;
    let Some((bar, notify)) = (!hide).then(taskbar).flatten() else {
        if win.is_visible().unwrap_or(false) {
            let _ = win.hide();
        }
        *PLACED.lock() = None;
        return;
    };
    let scale = win.scale_factor().unwrap_or(1.0);
    let bar_h = (bar.bottom - bar.top) as f64;
    let w = (cw * scale).ceil();
    let h = bar_h;
    let x = notify.left as f64 - GAP * scale - w;
    let y = bar.top as f64;
    let placed = (x, y, w, h);
    let changed = *PLACED.lock() != Some(placed);
    if changed {
        let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
        let _ = win.set_position(PhysicalPosition::new(x as i32, y as i32));
        *PLACED.lock() = Some(placed);
    }
    if !win.is_visible().unwrap_or(false) {
        let _ = win.show();
    }
    // The taskbar comes forward whenever it's clicked; stay above it.
    if let Ok(hwnd) = win.hwnd() {
        unsafe {
            let _ = SetWindowPos(HWND(hwnd.0 as _), Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }
    }
}

/// Where the item is on screen (physical px), while it's showing.
pub fn rect() -> Option<(f64, f64, f64, f64)> {
    *PLACED.lock()
}

/// One frame of the pie's spin when a turn lands.
pub fn pulse_frame(app: &AppHandle, rotation: f32) {
    if let Some(png) = crate::tray::pie_png(app, rotation) {
        let _ = app.emit_to(STRIP, "strip-pulse", png);
    }
}
