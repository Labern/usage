//! The menu bar item, on Windows: Windows has no menu bar text, so the item
//! (icon, then "› 91%  ›  New session at 23:29") is drawn on the taskbar,
//! just before the notification area, in a small borderless window that
//! never takes focus. Clicking it opens the popover beside it, as clicking
//! the Mac's status item does.
//!
//! The taskbar can be on any edge, at either size, and may hide itself:
//! - along a top or bottom taskbar the item reads across, left of the tray;
//! - on a left or right taskbar (too narrow for a line of text) it stacks,
//!   icon over figure, just above the tray;
//! - it never covers the taskbar's own buttons: as the Mac hides a menu bar
//!   item that doesn't fit, it gives up words (the whole line, then the icon
//!   and figure, then the icon) for the room between the last button and the
//!   tray, and steps aside when there's none;
//! - with auto-hide it comes and goes with the taskbar;
//! - it steps aside for full-screen apps.

use parking_lot::Mutex;
use std::time::{Duration, Instant};
use tauri::webview::WebviewWindowBuilder;
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl};
use windows::core::w;
use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED};
use windows::Win32::UI::Accessibility::{CUIAutomation, IUIAutomation, TreeScope_Descendants};
use windows::Win32::UI::Shell::{
    SHAppBarMessage, SHQueryUserNotificationState, ABE_LEFT, ABE_RIGHT, ABE_TOP, ABM_GETSTATE, ABM_GETTASKBARPOS,
    APPBARDATA, QUNS_PRESENTATION_MODE, QUNS_RUNNING_D3D_FULL_SCREEN,
};
use windows::Win32::UI::WindowsAndMessaging::{
    FindWindowExW, FindWindowW, GetClassNameW, GetForegroundWindow, GetSystemMetrics, IsWindowVisible, GetWindowLongPtrW, GetWindowRect, SetWindowLongPtrW, SetWindowPos,
    GWL_EXSTYLE, HWND_TOPMOST, SM_CXSCREEN, SM_CYSCREEN, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, WS_EX_NOACTIVATE,
    WS_EX_TOOLWINDOW,
};

pub const STRIP: &str = "strip";
/// Gap between the item and the notification area, in logical px.
const GAP: f64 = 6.0;

/// Which screen edge the taskbar is on.
#[derive(Clone, Copy, Debug, PartialEq, serde::Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Edge {
    Left,
    Top,
    Right,
    Bottom,
}

impl Edge {
    pub fn vertical(self) -> bool {
        matches!(self, Edge::Left | Edge::Right)
    }
}

/// The page's content size, logical px.
static CONTENT: Mutex<(f64, f64)> = Mutex::new((0.0, 0.0));
/// Where the item is (physical px, x y w h) and the edge it's on, while it's showing.
static PLACED: Mutex<Option<((f64, f64, f64, f64), Edge)>> = Mutex::new(None);
/// The layout last sent to the page: the edge, and the room (logical px)
/// along the taskbar between its buttons and the tray.
static LAYOUT: Mutex<Option<(Edge, i32)>> = Mutex::new(None);
/// Where the taskbar's buttons end (physical px along the bar), and when that was read.
static BUTTONS_END: Mutex<Option<(Option<i32>, Instant)>> = Mutex::new(None);

fn rect_of(h: HWND) -> Option<RECT> {
    let mut r = RECT::default();
    unsafe { GetWindowRect(h, &mut r).ok()? };
    Some(r)
}

/// The primary taskbar, physical px.
pub struct Taskbar {
    /// Where it is now (an auto-hiding one may be mostly off screen).
    pub rect: RECT,
    /// Where it is when it's showing.
    pub shown: RECT,
    pub edge: Edge,
    /// The notification area (tray icons and clock).
    pub notify: RECT,
    pub auto_hide: bool,
    pub hwnd: HWND,
}

impl Taskbar {
    pub fn on_screen(&self) -> bool {
        on_screen(&self.rect, self.edge)
    }
}

fn screen() -> (i32, i32) {
    unsafe { (GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)) }
}

/// An auto-hiding taskbar leaves a sliver on screen while it's away: it
/// counts as shown once most of it is on the screen.
fn on_screen(bar: &RECT, edge: Edge) -> bool {
    let (sw, sh) = screen();
    on_screen_in(bar, edge, sw, sh)
}

fn on_screen_in(bar: &RECT, edge: Edge, sw: i32, sh: i32) -> bool {
    if edge.vertical() {
        let w = bar.right - bar.left;
        (bar.right.min(sw) - bar.left.max(0)) * 4 >= w * 3
    } else {
        let h = bar.bottom - bar.top;
        (bar.bottom.min(sh) - bar.top.max(0)) * 4 >= h * 3
    }
}

pub fn taskbar() -> Option<Taskbar> {
    unsafe {
        let bar = FindWindowW(w!("Shell_TrayWnd"), None).ok()?;
        let rect = rect_of(bar)?;
        let mut abd = APPBARDATA { cbSize: std::mem::size_of::<APPBARDATA>() as u32, ..Default::default() };
        let auto_hide = SHAppBarMessage(ABM_GETSTATE, &mut abd) & 1 != 0; // ABS_AUTOHIDE
        let mut pos = APPBARDATA { cbSize: std::mem::size_of::<APPBARDATA>() as u32, ..Default::default() };
        let edge = if SHAppBarMessage(ABM_GETTASKBARPOS, &mut pos) != 0 {
            match pos.uEdge {
                e if e == ABE_LEFT => Edge::Left,
                e if e == ABE_TOP => Edge::Top,
                e if e == ABE_RIGHT => Edge::Right,
                _ => Edge::Bottom,
            }
        } else {
            edge_from_rect(&rect)
        };
        let (sw, sh) = screen();
        let shown = shown_rect(&rect, edge, sw, sh);
        let notify = FindWindowExW(Some(bar), None, w!("TrayNotifyWnd"), None).ok().and_then(rect_of).unwrap_or(
            if edge.vertical() { RECT { top: rect.bottom - 200, ..rect } } else { RECT { left: rect.right - 200, ..rect } },
        );
        // While Explorer (re)starts, the tray exists before it's laid out: it
        // reads as empty, or at the bar's start. Wait for it.
        if !tray_laid_out(edge, &rect, &notify) {
            return None;
        }
        Some(Taskbar { rect, shown, edge, notify, auto_hide, hwnd: bar })
    }
}

/// Where an auto-hiding taskbar sits when it's showing.
fn shown_rect(rect: &RECT, edge: Edge, sw: i32, sh: i32) -> RECT {
    if on_screen_in(rect, edge, sw, sh) {
        return *rect;
    }
    let (w, h) = (rect.right - rect.left, rect.bottom - rect.top);
    match edge {
        Edge::Bottom => RECT { top: sh - h, bottom: sh, ..*rect },
        Edge::Top => RECT { top: 0, bottom: h, ..*rect },
        Edge::Left => RECT { left: 0, right: w, ..*rect },
        Edge::Right => RECT { left: sw - w, right: sw, ..*rect },
    }
}

/// The tray has a real size, in the far half of the bar.
fn tray_laid_out(edge: Edge, bar: &RECT, notify: &RECT) -> bool {
    notify.right - notify.left > 20
        && notify.bottom - notify.top > 20
        && if edge.vertical() {
            notify.top > bar.top + (bar.bottom - bar.top) / 2
        } else {
            notify.left > bar.left + (bar.right - bar.left) / 2
        }
}

/// Room (logical px) between the taskbar's last button and the tray, less a
/// gap each side, rounded down to 4 px so it doesn't re-lay out every pixel.
fn room_for(edge: Edge, notify: &RECT, buttons_end: Option<i32>, gap: f64, scale: f64) -> i32 {
    let Some(end) = buttons_end else { return 10_000 };
    let tray = if edge.vertical() { notify.top } else { notify.left };
    let room = (((tray - end) as f64 - gap * 2.0) / scale).floor().max(0.0) as i32;
    room - room.rem_euclid(4)
}

/// Where the item goes (physical px: x, y, w, h) for content of cw × ch logical px.
fn item_frame(edge: Edge, bar: &RECT, notify: &RECT, cw: f64, ch: f64, scale: f64, gap: f64) -> (f64, f64, f64, f64) {
    if edge.vertical() {
        // Across the taskbar's width, just above the tray.
        let w = (bar.right - bar.left) as f64;
        let h = (ch * scale).ceil();
        (bar.left as f64, notify.top as f64 - gap - h, w, h)
    } else {
        // The taskbar's height, just before the tray.
        let w = (cw * scale).ceil();
        let h = (bar.bottom - bar.top) as f64;
        (notify.left as f64 - gap - w, bar.top as f64, w, h)
    }
}

/// A work area with the taskbar's band (where it shows) taken out.
fn usable_in(edge: Edge, shown: &RECT, (l, t, r, b): (f64, f64, f64, f64)) -> (f64, f64, f64, f64) {
    let (bl, bt, br, bb) = (shown.left as f64, shown.top as f64, shown.right as f64, shown.bottom as f64);
    // Only a taskbar on this work area's screen.
    if br <= l || bl >= r || bb <= t || bt >= b {
        return (l, t, r, b);
    }
    match edge {
        Edge::Bottom => (l, t, r, b.min(bt)),
        Edge::Top => (l, t.max(bb), r, b),
        Edge::Left => (l.max(br), t, r, b),
        Edge::Right => (l, t, r.min(bl), b),
    }
}

fn edge_from_rect(r: &RECT) -> Edge {
    let (sw, sh) = screen();
    if r.right - r.left >= r.bottom - r.top {
        if r.top < sh / 2 { Edge::Top } else { Edge::Bottom }
    } else if r.left < sw / 2 {
        Edge::Left
    } else {
        Edge::Right
    }
}

thread_local! {
    static UIA: Option<IUIAutomation> = unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER).ok()
    };
}

/// The far edge (physical px, along the bar) of the taskbar's last button
/// before the tray: Start, Search, Task View, Widgets and the app buttons,
/// read through UI Automation. None if they can't be read.
fn read_buttons_end(bar: &Taskbar) -> Option<i32> {
    UIA.with(|uia| unsafe {
        let uia = uia.as_ref()?;
        let root = uia.ElementFromHandle(bar.hwnd).ok()?;
        let all = root.FindAll(TreeScope_Descendants, &uia.CreateTrueCondition().ok()?).ok()?;
        let mut end: Option<i32> = None;
        for i in 0..all.Length().ok()? {
            let Ok(e) = all.GetElement(i) else { continue };
            let class = e.CurrentClassName().map(|b| b.to_string()).unwrap_or_default();
            if class != "Taskbar.TaskListButtonAutomationPeer" && class != "ToggleButton" {
                continue;
            }
            let Ok(r) = e.CurrentBoundingRectangle() else { continue };
            if r.right <= r.left || r.bottom <= r.top {
                continue;
            }
            let v = if bar.edge.vertical() {
                if r.top >= bar.notify.top { continue }
                r.bottom
            } else {
                if r.left >= bar.notify.left { continue }
                r.right
            };
            end = Some(end.map_or(v, |x| x.max(v)));
        }
        end
    })
}

/// The edge the taskbar is on, for the popover to open away from it.
pub fn taskbar_edge() -> Option<Edge> {
    taskbar().map(|t| t.edge)
}

/// A work area (physical px: left, top, right, bottom) with an auto-hiding
/// taskbar's band taken out, when the taskbar is on it: windows stop where
/// the taskbar shows, so it never slides over them.
pub fn usable(l: f64, t: f64, r: f64, b: f64) -> (f64, f64, f64, f64) {
    let Some(bar) = taskbar() else { return (l, t, r, b) };
    usable_in(bar.edge, &bar.shown, (l, t, r, b))
}

/// Full-screen video, a game or a presentation: the menu bar text gets out of
/// the way. Windows' own "busy" signal (QUNS_BUSY) is also raised by invisible
/// full-screen overlays, so instead: is the window in front covering the
/// whole screen?
fn should_hide() -> bool {
    unsafe {
        if matches!(SHQueryUserNotificationState(), Ok(s) if s == QUNS_RUNNING_D3D_FULL_SCREEN || s == QUNS_PRESENTATION_MODE) {
            return true;
        }
        let fg = GetForegroundWindow();
        if fg.0.is_null() {
            return false;
        }
        let mut class = [0u16; 64];
        let n = GetClassNameW(fg, &mut class) as usize;
        let class = String::from_utf16_lossy(&class[..n]);
        if matches!(class.as_str(), "Progman" | "WorkerW" | "Shell_TrayWnd" | "Shell_SecondaryTrayWnd") {
            return false;
        }
        let mut cloaked = 0u32;
        let _ = DwmGetWindowAttribute(fg, DWMWA_CLOAKED, &mut cloaked as *mut u32 as *mut _, 4);
        if cloaked != 0 || !IsWindowVisible(fg).as_bool() {
            return false;
        }
        let Some(r) = rect_of(fg) else { return false };
        let (sw, sh) = screen();
        r.left <= 0 && r.top <= 0 && r.right >= sw && r.bottom >= sh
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
    if let Some((edge, room)) = *LAYOUT.lock() {
        let _ = app.emit_to(STRIP, "strip-layout", serde_json::json!({ "edge": edge, "vertical": edge.vertical(), "room": room }));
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
    let Some(bar) = bar.filter(|b| b.on_screen() && !should_hide()) else {
        trace(format!("hidden: taskbar off screen or full-screen app (busy={})", should_hide()));
        hide_it();
        return fast;
    };

    let scale = win.scale_factor().unwrap_or(1.0);
    let gap = GAP * scale;
    let (r, n) = (&bar.rect, &bar.notify);
    let room = room_for(bar.edge, n, BUTTONS_END.lock().and_then(|(end, _)| end), gap, scale);
    // Which way it reads, and what fits, decide its size: tell the page first;
    // it reports its new size, which places it.
    if *LAYOUT.lock() != Some((bar.edge, room)) {
        let edge_changed = LAYOUT.lock().map(|l| l.0) != Some(bar.edge);
        *LAYOUT.lock() = Some((bar.edge, room));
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
        unsafe {
            let _ = SetWindowPos(HWND(hwnd.0 as _), Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }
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

#[cfg(test)]
mod tests {
    //! The geometry for each taskbar edge, at this PC's 2880×1800 at 225%
    //! (a 48 px taskbar is 108 physical px; a side one 62 px, 140).
    use super::*;

    const SW: i32 = 2880;
    const SH: i32 = 1800;
    const SCALE: f64 = 2.25;
    const GAP: f64 = super::GAP * SCALE;

    fn r(left: i32, top: i32, right: i32, bottom: i32) -> RECT {
        RECT { left, top, right, bottom }
    }

    /// (edge, bar, tray, where the buttons end along the bar)
    fn bars() -> Vec<(Edge, RECT, RECT, i32)> {
        vec![
            (Edge::Bottom, r(0, 1692, SW, SH), r(2266, 1692, SW, SH), 2040),
            (Edge::Top, r(0, 0, SW, 108), r(2266, 0, SW, 108), 2040),
            (Edge::Left, r(0, 0, 140, SH), r(0, 1250, 140, SH), 900),
            (Edge::Right, r(SW - 140, 0, SW, SH), r(SW - 140, 1250, SW, SH), 900),
        ]
    }

    fn inside(outer: &RECT, (x, y, w, h): (f64, f64, f64, f64)) -> bool {
        x >= outer.left as f64 && y >= outer.top as f64 && x + w <= outer.right as f64 && y + h <= outer.bottom as f64
    }

    #[test]
    fn the_item_sits_on_the_bar_just_before_the_tray() {
        for (edge, bar, tray, _) in bars() {
            // Pie and figure: 65 × 40 across, 34 × 46 stacked.
            let (cw, ch) = if edge.vertical() { (34.0, 46.0) } else { (65.0, 40.0) };
            let f = item_frame(edge, &bar, &tray, cw, ch, SCALE, GAP);
            assert!(inside(&bar, f), "{edge:?}: {f:?} not on {bar:?}");
            if edge.vertical() {
                assert_eq!(f.1 + f.3 + GAP, tray.top as f64, "{edge:?}");
                assert_eq!(f.2, 140.0, "{edge:?} spans the bar");
            } else {
                assert_eq!(f.0 + f.2 + GAP, tray.left as f64, "{edge:?}");
                assert_eq!(f.3, 108.0, "{edge:?} spans the bar");
            }
        }
    }

    #[test]
    fn room_is_measured_along_the_bar() {
        for (edge, _, tray, end) in bars() {
            let room = room_for(edge, &tray, Some(end), GAP, SCALE);
            let along = if edge.vertical() { tray.top - end } else { tray.left - end };
            assert!(room > 0 && (room as f64) * SCALE <= along as f64, "{edge:?}: {room}");
            assert_eq!(room % 4, 0);
        }
        // Your bottom taskbar today: 88 px, room for the pie and figure but not the line.
        assert_eq!(room_for(Edge::Bottom, &r(2266, 1692, SW, SH), Some(2040), GAP, SCALE), 88);
        // Buttons right up to the tray: no room at all.
        assert_eq!(room_for(Edge::Bottom, &r(2266, 1692, SW, SH), Some(2266), GAP, SCALE), 0);
        // Buttons unreadable: don't hold back.
        assert_eq!(room_for(Edge::Left, &r(0, 1250, 140, SH), None, GAP, SCALE), 10_000);
    }

    #[test]
    fn a_tray_still_being_laid_out_is_ignored() {
        for (edge, bar, tray, _) in bars() {
            assert!(tray_laid_out(edge, &bar, &tray), "{edge:?}");
            assert!(!tray_laid_out(edge, &bar, &r(bar.left, bar.top, bar.left, bar.top)), "{edge:?} empty");
            assert!(!tray_laid_out(edge, &bar, &r(bar.left, bar.top, bar.left + 120, bar.top + 108)), "{edge:?} at the start");
        }
    }

    #[test]
    fn an_auto_hiding_bar_is_shown_where_it_slides_in() {
        for (edge, bar, _, _) in bars() {
            // Away: all but 2 px off screen.
            let away = match edge {
                Edge::Bottom => r(bar.left, SH - 2, bar.right, SH - 2 + 108),
                Edge::Top => r(bar.left, -106, bar.right, 2),
                Edge::Left => r(-138, bar.top, 2, bar.bottom),
                Edge::Right => r(SW - 2, bar.top, SW + 138, bar.bottom),
            };
            assert!(!on_screen_in(&away, edge, SW, SH), "{edge:?}");
            let shown = shown_rect(&away, edge, SW, SH);
            assert_eq!((shown.left, shown.top, shown.right, shown.bottom), (bar.left, bar.top, bar.right, bar.bottom), "{edge:?}");
            assert!(on_screen_in(&bar, edge, SW, SH), "{edge:?}");
        }
    }

    #[test]
    fn windows_stop_where_the_bar_shows() {
        let screen = (0.0, 0.0, SW as f64, SH as f64);
        for (edge, bar, _, _) in bars() {
            let (l, t, rr, b) = usable_in(edge, &bar, screen);
            let expect = match edge {
                Edge::Bottom => (0.0, 0.0, SW as f64, 1692.0),
                Edge::Top => (0.0, 108.0, SW as f64, SH as f64),
                Edge::Left => (140.0, 0.0, SW as f64, SH as f64),
                Edge::Right => (SW as f64 - 140.0, 0.0, SW as f64, SH as f64),
            };
            let expect = if edge == Edge::Right { (0.0, 0.0, expect.0, SH as f64) } else { expect };
            assert_eq!((l, t, rr, b), expect, "{edge:?}");
        }
        // A taskbar on another screen leaves this one alone.
        assert_eq!(usable_in(Edge::Bottom, &r(SW, 1692, SW * 2, SH), screen), screen);
    }
}