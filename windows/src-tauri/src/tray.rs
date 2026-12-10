//! The tray icon and the menu bar icons: the pie (Settings › Menu bar › Pie
//! colour: Legacy, Solid or Gradient) and the ring, drawn as the Mac draws
//! them (Settings.swift renderPieIconImage, DesignOptions.swift
//! renderRingImage), at the display's resolution, plus the spin when a turn lands.

use crate::monitor::Monitor;
use crate::store::{MenuIcon, PieColour};
use parking_lot::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;
use tauri::image::Image;
use tauri::tray::{MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager};
use tiny_skia::{Color, FillRule, LineCap, Paint, PathBuilder, Pixmap, PixmapPaint, Stroke, Transform};

pub const TRAY_ID: &str = "usage";

static PULSE_GEN: AtomicU64 = AtomicU64::new(0);
/// The last tray rect we saw, in physical pixels (x, y, w, h).
pub static LAST_RECT: Mutex<Option<(f64, f64, f64, f64)>> = Mutex::new(None);

// MARK: - The wheel's palette (WheelPalette)

/// The arc, from 12 o'clock clockwise: teal → violet → pink.
const STOPS: [(f32, f32, f32); 3] = [(0.369, 0.918, 0.831), (0.655, 0.545, 0.980), (0.957, 0.447, 0.714)];

/// The colour at a point round the circle, 0…1 from 12 o'clock.
pub fn palette_at(fraction: f32) -> (f32, f32, f32) {
    let t = fraction.clamp(0.0, 1.0) * (STOPS.len() - 1) as f32;
    let i = (t as usize).min(STOPS.len() - 2);
    let f = t - i as f32;
    let (a, b) = (STOPS[i], STOPS[i + 1]);
    (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
}

/// The original teal / amber / red by level.
pub fn gauge_rgb(percent: f64) -> (f32, f32, f32) {
    if percent < 50.0 {
        (0.369, 0.918, 0.831)
    } else if percent < 80.0 {
        (0.98, 0.75, 0.35)
    } else {
        (0.96, 0.35, 0.4)
    }
}

pub fn light_taskbar() -> bool {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize")
        .and_then(|k| k.get_value::<u32, _>("SystemUsesLightTheme"))
        .map(|v| v == 1)
        .unwrap_or(false)
}

fn icon_scale(app: &AppHandle) -> f32 {
    app.primary_monitor().ok().flatten().map(|m| m.scale_factor() as f32).unwrap_or(1.0).max(1.0)
}

/// Recolours every drawn pixel of `shape` by its clockwise angle from 12
/// o'clock (screen coordinates, y down), the whole palette spanning `sweep`
/// degrees: one smooth conic gradient, no segments. Then draws it on `dst`.
fn conic_fill(dst: &mut Pixmap, mut shape: Pixmap, cx: f32, cy: f32, start_deg: f32, sweep: f32) {
    let w = shape.width();
    let span = sweep.max(0.5);
    for (idx, px) in shape.pixels_mut().iter_mut().enumerate() {
        let a = px.alpha();
        if a == 0 {
            continue;
        }
        let (x, y) = ((idx as u32 % w) as f32 + 0.5, (idx as u32 / w) as f32 + 0.5);
        // Screen angle, 0° = 3 o'clock, clockwise; distance clockwise from the start.
        let ang = (y - cy).atan2(x - cx).to_degrees();
        let mut d = (ang - start_deg) % 360.0;
        if d < 0.0 {
            d += 360.0;
        }
        let (r, g, b) = palette_at((d / span).min(1.0));
        let af = a as f32 / 255.0;
        *px = tiny_skia::PremultipliedColorU8::from_rgba(
            (r * af * 255.0).round() as u8,
            (g * af * 255.0).round() as u8,
            (b * af * 255.0).round() as u8,
            a,
        )
        .unwrap_or(*px);
    }
    dst.draw_pixmap(0, 0, shape.as_ref(), &PixmapPaint::default(), Transform::identity(), None);
}

fn wedge(c: f32, radius: f32, start: f32, sweep: f32) -> Option<tiny_skia::Path> {
    let steps = ((sweep / 3.0).ceil() as usize).max(2);
    let mut pb = PathBuilder::new();
    pb.move_to(c, c);
    for i in 0..=steps {
        let a = (start + sweep * i as f32 / steps as f32).to_radians();
        pb.line_to(c + radius * a.cos(), c + radius * a.sin());
    }
    pb.close();
    pb.finish()
}

fn arc(c: f32, radius: f32, start: f32, sweep: f32) -> Option<tiny_skia::Path> {
    let steps = ((sweep / 2.0).ceil() as usize).max(2);
    let mut pb = PathBuilder::new();
    for i in 0..=steps {
        let a = (start + sweep * i as f32 / steps as f32).to_radians();
        let (x, y) = (c + radius * a.cos(), c + radius * a.sin());
        if i == 0 {
            pb.move_to(x, y)
        } else {
            pb.line_to(x, y)
        }
    }
    pb.finish()
}

/// renderPieIconImage: 16 pt, ring inset 1.2, ring width 1.4, filling
/// clockwise from 12 o'clock. `rotation`: the pulse's offset (degrees,
/// counter-clockwise, as on the Mac).
pub fn render_pie_rgba(percent: f64, scale: f32, rotation: f32, colour: PieColour, light: bool) -> Pixmap {
    let size = (16.0 * scale).round().max(16.0) as u32;
    let s = size as f32 / 16.0;
    let mut pixmap = Pixmap::new(size, size).unwrap();
    let (d, inset) = (16.0f32, 1.2f32);
    let c = d / 2.0;
    let radius = (d - inset * 2.0) / 2.0;
    let ts = Transform::from_scale(s, s);

    let mut paint = Paint::default();
    paint.anti_alias = true;
    paint.set_color(if light { Color::from_rgba(0.2, 0.2, 0.2, 0.85).unwrap() } else { Color::from_rgba(0.88, 0.88, 0.88, 0.85).unwrap() });
    if let Some(circle) = PathBuilder::from_circle(c, c, radius) {
        pixmap.stroke_path(&circle, &paint, &Stroke { width: 1.4, ..Stroke::default() }, ts, None);
    }

    let clamped = percent.clamp(0.0, 100.0) as f32;
    if clamped > 0.0 {
        let start = -90.0 - rotation;
        let sweep = clamped / 100.0 * 360.0;
        let Some(path) = wedge(c, radius, start, sweep) else { return pixmap };
        match colour {
            PieColour::Gradient => {
                let mut shape = Pixmap::new(size, size).unwrap();
                paint.set_color(Color::WHITE);
                shape.fill_path(&path, &paint, FillRule::Winding, ts, None);
                conic_fill(&mut pixmap, shape, c * s, c * s, start, sweep);
            }
            PieColour::Modern | PieColour::Legacy => {
                let (r, g, b) = if colour == PieColour::Modern { palette_at(clamped / 100.0) } else { gauge_rgb(clamped as f64) };
                paint.set_color(Color::from_rgba(r, g, b, 1.0).unwrap());
                pixmap.fill_path(&path, &paint, FillRule::Winding, ts, None);
            }
        }
    }
    pixmap
}

/// renderRingImage: the wheel in miniature, 15 pt, a 2.2 pt track at 18%,
/// the used part in one smooth gradient.
pub fn render_ring_on(percent: f64, scale: f32, light: bool) -> Pixmap {
    let size = (16.0 * scale).round().max(16.0) as u32;
    let s = size as f32 / 16.0;
    let mut pixmap = Pixmap::new(size, size).unwrap();
    let ts = Transform::from_scale(s, s);
    let c = 8.0f32;
    let r = 15.0 / 2.0 - 1.6;
    let mut paint = Paint::default();
    paint.anti_alias = true;
    paint.set_color(if light { Color::from_rgba(0.0, 0.0, 0.0, 0.18).unwrap() } else { Color::from_rgba(1.0, 1.0, 1.0, 0.18).unwrap() });
    let stroke = Stroke { width: 2.2, line_cap: LineCap::Butt, ..Stroke::default() };
    if let Some(circle) = PathBuilder::from_circle(c, c, r) {
        pixmap.stroke_path(&circle, &paint, &stroke, ts, None);
    }
    let sweep = (percent.clamp(0.0, 100.0) / 100.0 * 360.0) as f32;
    if sweep > 0.0 {
        if let Some(path) = arc(c, r, -90.0, sweep) {
            let mut shape = Pixmap::new(size, size).unwrap();
            paint.set_color(Color::WHITE);
            shape.stroke_path(&path, &paint, &stroke, ts, None);
            conic_fill(&mut pixmap, shape, c * s, c * s, -90.0, sweep);
        }
    }
    pixmap
}

fn to_image(p: &Pixmap) -> Image<'static> {
    let mut rgba = Vec::with_capacity(p.data().len());
    for px in p.pixels() {
        let c = px.demultiply();
        rgba.extend_from_slice(&[c.red(), c.green(), c.blue(), c.alpha()]);
    }
    Image::new_owned(rgba, p.width(), p.height())
}

pub fn png_data_url(p: &Pixmap) -> String {
    use base64::Engine;
    let png = p.encode_png().unwrap_or_default();
    format!("data:image/png;base64,{}", base64::engine::general_purpose::STANDARD.encode(png))
}

fn app_icon() -> Image<'static> {
    Image::from_bytes(include_bytes!("../icons/32x32.png")).expect("bundled icon").to_owned()
}

fn tray(app: &AppHandle) -> Option<TrayIcon> {
    app.tray_by_id(TRAY_ID)
}

/// The tray's icon for the current settings. The notification area always
/// needs an icon: with Icon set to Off it shows the app's own.
fn current_icon(app: &AppHandle, rotation: f32) -> Image<'static> {
    let (percent, icon, colour) = {
        let m = app.state::<Monitor>();
        let s = m.0.lock();
        (s.percent(), s.settings.menu_icon(), s.settings.pie_colour)
    };
    let scale = icon_scale(app);
    match icon {
        MenuIcon::Pie => to_image(&render_pie_rgba(percent, scale, rotation, colour, light_taskbar())),
        MenuIcon::Ring => to_image(&render_ring_on(percent, scale, light_taskbar())),
        MenuIcon::Off => app_icon(),
    }
}

pub fn create(app: &AppHandle) -> tauri::Result<()> {
    let tooltip = app.state::<Monitor>().0.lock().menu_bar_text();
    let menu = tauri::menu::Menu::with_items(
        app,
        &[
            &tauri::menu::MenuItem::with_id(app, "open", "Open Usage", true, Some("Ctrl+E"))?,
            &tauri::menu::MenuItem::with_id(app, "settings", "Settings…", true, None::<&str>)?,
            &tauri::menu::PredefinedMenuItem::separator(app)?,
            &tauri::menu::MenuItem::with_id(app, "quit", "Quit Usage", true, None::<&str>)?,
        ],
    )?;
    TrayIconBuilder::with_id(TRAY_ID)
        .icon(current_icon(app, 0.0))
        .tooltip(if tooltip.is_empty() { "Usage".to_string() } else { tooltip })
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => crate::windows::show_popover(app),
            "settings" => crate::windows::open_aux(app, "settings"),
            "quit" => crate::quit_app(app),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click { rect, button, button_state, .. } = &event {
                remember_rect(rect);
                if *button == MouseButton::Left && *button_state == MouseButtonState::Up {
                    crate::windows::toggle_popover_from(tray.app_handle(), crate::windows::Anchor::Tray);
                }
            } else if let TrayIconEvent::Enter { rect, .. } | TrayIconEvent::Move { rect, .. } = &event {
                remember_rect(rect);
            }
        })
        .build(app)?;
    Ok(())
}

fn remember_rect(rect: &tauri::Rect) {
    let pos = rect.position.to_physical::<f64>(1.0);
    let size = rect.size.to_physical::<f64>(1.0);
    *LAST_RECT.lock() = Some((pos.x, pos.y, size.width, size.height));
}

/// Current tray icon rect in physical pixels, if Windows will tell us.
pub fn tray_rect(app: &AppHandle) -> Option<(f64, f64, f64, f64)> {
    if let Some(Ok(Some(rect))) = tray(app).map(|t| t.rect()) {
        remember_rect(&rect);
    }
    *LAST_RECT.lock()
}

/// Redraws the icon and tooltip from the current state (unless a pulse is
/// mid-spin — it redraws when it finishes).
pub fn refresh(app: &AppHandle) {
    let Some(t) = tray(app) else { return };
    let text = app.state::<Monitor>().0.lock().menu_bar_text();
    if PULSE_GEN.load(Ordering::SeqCst) % 2 == 0 {
        let _ = t.set_icon(Some(current_icon(app, 0.0)));
    }
    let _ = t.set_tooltip(Some(if text.is_empty() { "Usage".to_string() } else { text }));
}

/// Windows' "Show animations" setting (the Mac's Reduce Motion, inverted).
fn animations_on() -> bool {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey(r"Control Panel\Desktop\WindowMetrics")
        .and_then(|k| k.get_value::<String, _>("MinAnimate"))
        .map(|v| v != "0")
        .unwrap_or(true)
}

/// One ease-out revolution over 0.55 s at 24 fps — the Mac's pulseMenuBar.
/// Only the pie spins, and not when animations are off.
pub fn pulse(app: &AppHandle) {
    let is_pie = app.state::<Monitor>().0.lock().settings.menu_icon() == MenuIcon::Pie;
    if !is_pie || !animations_on() {
        return;
    }
    // Odd generation = a pulse is running; a new pulse supersedes the old one.
    let gen = (PULSE_GEN.fetch_add(2, Ordering::SeqCst) + 2) | 1;
    PULSE_GEN.store(gen, Ordering::SeqCst);
    let app = app.clone();
    std::thread::spawn(move || {
        let interval = 1.0 / 24.0;
        let duration = 0.55;
        let mut elapsed = 0.0f64;
        loop {
            std::thread::sleep(Duration::from_secs_f64(interval));
            if PULSE_GEN.load(Ordering::SeqCst) != gen {
                return;
            }
            elapsed += interval;
            if elapsed >= duration {
                break;
            }
            let t = elapsed / duration;
            let eased = 1.0 - (1.0 - t).powi(2);
            let rotation = (eased * 360.0) as f32;
            if let Some(tr) = tray(&app) {
                let _ = tr.set_icon(Some(current_icon(&app, rotation)));
            }
            crate::strip::pulse_frame(&app, rotation);
        }
        if PULSE_GEN.compare_exchange(gen, gen + 1, Ordering::SeqCst, Ordering::SeqCst).is_ok() {
            refresh(&app);
            crate::strip::pulse_frame(&app, 0.0);
        }
    });
}

/// The pie as a PNG at 2× with a given rotation, for the taskbar text's pulse.
pub fn pie_png(app: &AppHandle, rotation: f32) -> Option<String> {
    let m = app.state::<Monitor>();
    let s = m.0.lock();
    (s.settings.menu_icon() == MenuIcon::Pie)
        .then(|| png_data_url(&render_pie_rgba(s.percent(), 2.0, rotation, s.settings.pie_colour, light_taskbar())))
}
