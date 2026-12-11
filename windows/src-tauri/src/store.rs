//! Persisted state, settings and the saved login cookies — same files and
//! same JSON keys as the Mac app, in %APPDATA%\ClaudeUsageMonitor.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

pub fn data_dir() -> PathBuf {
    let dir = dirs::config_dir().unwrap_or_else(std::env::temp_dir).join("ClaudeUsageMonitor");
    let _ = std::fs::create_dir_all(&dir);
    dir
}

fn load<T: for<'de> Deserialize<'de> + Default>(file: &str) -> T {
    std::fs::read(data_dir().join(file))
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default()
}

fn save<T: Serialize>(file: &str, value: &T) {
    if let Ok(bytes) = serde_json::to_vec_pretty(value) {
        let path = data_dir().join(file);
        let tmp = path.with_extension("tmp");
        if std::fs::write(&tmp, bytes).is_ok() {
            let _ = std::fs::rename(&tmp, &path);
        }
    }
}

// MARK: - Sync state

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct SyncState {
    pub session_percent: Option<f64>,
    pub session_resets_at: Option<DateTime<Utc>>,
    pub weekly_percent: Option<f64>,
    pub weekly_resets_at: Option<DateTime<Utc>>,
    /// The model-scoped weekly limit (e.g. Fable) from the API's `limits` array.
    pub top_model_percent: Option<f64>,
    pub top_model_name: Option<String>,
    pub last_fetch_at: Option<DateTime<Utc>>,
    pub last_fetch_failed: bool,
    pub has_connected_once: bool,
    /// Learned ratio: (API % delta) / (sum of turn weightedCosts since last delta).
    pub calibration_factor: Option<f64>,
    /// Running sum of turn weightedCosts since the last observed API tick.
    pub accumulated_weighted_cost: f64,
}

pub fn load_sync_state() -> SyncState {
    load("state.json")
}
pub fn save_sync_state(s: &SyncState) {
    save("state.json", s)
}

// MARK: - Settings

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SeparatorStyle {
    Chevron,
    Dot,
    Bar,
    Diamond,
}
impl SeparatorStyle {
    pub fn glyph(self) -> &'static str {
        match self {
            SeparatorStyle::Chevron => "›",
            SeparatorStyle::Dot => "∙",
            SeparatorStyle::Bar => "│",
            SeparatorStyle::Diamond => "⋄",
        }
    }
}

/// The app's look. `paradox` (black) is the ★★★★★ design; `legacy` the original gradient.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum AppTheme {
    #[default]
    Paradox,
    Legacy,
}

/// `full` / `minimalist`: the Legacy style's layouts. `paradox` = Minimalist
/// "Classic", `paradoxCentred` = Minimalist "Centred".
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum AppLayout {
    Full,
    Minimalist,
    #[default]
    Paradox,
    ParadoxCentred,
}

/// legacy: teal / amber / red by level. modern ("Solid"): the wheel's colour
/// at the tip. gradient: teal → violet → pink across the filled part.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum PieColour {
    Legacy,
    #[default]
    Modern,
    Gradient,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum MenuBarLook {
    #[default]
    Classic,
    ClassicTwoTone,
    Compact,
    TwoTone,
    RingOnly,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum MenuIcon {
    Pie,
    Ring,
    Off,
}

/// What a preset sets (MenuBarLooks.swift).
pub struct MenuBarPreset {
    pub icon: MenuIcon,
    pub pie_colour: PieColour,
    pub percent: bool,
    pub next_session: bool,
    pub last_turn: bool,
    pub separator: SeparatorStyle,
}

impl MenuBarLook {
    pub const ALL: [MenuBarLook; 5] =
        [MenuBarLook::Classic, MenuBarLook::ClassicTwoTone, MenuBarLook::Compact, MenuBarLook::TwoTone, MenuBarLook::RingOnly];

    pub fn preset(self) -> MenuBarPreset {
        let base = MenuBarPreset {
            icon: MenuIcon::Pie,
            pie_colour: PieColour::Modern,
            percent: true,
            next_session: true,
            last_turn: false,
            separator: SeparatorStyle::Chevron,
        };
        match self {
            MenuBarLook::Classic => base,
            MenuBarLook::ClassicTwoTone => MenuBarPreset { pie_colour: PieColour::Gradient, ..base },
            MenuBarLook::Compact => MenuBarPreset { separator: SeparatorStyle::Dot, ..base },
            MenuBarLook::TwoTone => MenuBarPreset { icon: MenuIcon::Ring, ..base },
            MenuBarLook::RingOnly => MenuBarPreset { icon: MenuIcon::Ring, next_session: false, ..base },
        }
    }
}

/// Lenient field: an unknown value (from a newer build) falls back to the
/// default instead of failing the whole file, as the Mac's `try?` does.
fn lenient<'de, D, T>(d: D) -> Result<T, D::Error>
where
    D: serde::Deserializer<'de>,
    T: for<'a> Deserialize<'a> + Default,
{
    let v = serde_json::Value::deserialize(d)?;
    Ok(serde_json::from_value(v).unwrap_or_default())
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct AppSettings {
    #[serde(deserialize_with = "lenient")]
    pub theme: AppTheme,
    #[serde(deserialize_with = "lenient")]
    pub layout: AppLayout,
    /// Size of the whole popover, 1 = as designed (0.85…1.3).
    pub text_scale: f64,
    pub show_model_usage: bool,
    pub show_burn: bool,
    pub show_resets: bool,
    pub show_credits: bool,
    #[serde(deserialize_with = "lenient")]
    pub pie_colour: PieColour,
    #[serde(deserialize_with = "lenient")]
    pub menu_bar_look: MenuBarLook,
    pub show_percent: bool,
    pub show_last_turn: bool,
    pub show_next_session: bool,
    pub show_pie_icon: bool,
    pub use_ring: bool,
    pub separator_style: SeparatorStyle,
    pub launch_at_login: bool,
    /// Windows only: show the menu bar item's text on the taskbar, to the left
    /// of the tray icons. On by default; some Windows users won't expect it.
    pub show_on_taskbar: bool,
}
impl Default for AppSettings {
    fn default() -> Self {
        AppSettings {
            theme: AppTheme::Paradox,
            // Windows: the Style switcher is off, so the default is Minimalist › Classic.
            layout: AppLayout::Paradox,
            text_scale: 1.0,
            show_model_usage: true,
            show_burn: true,
            show_resets: true,
            show_credits: false,
            pie_colour: PieColour::Modern,
            menu_bar_look: MenuBarLook::Classic,
            show_percent: true,
            show_last_turn: false,
            show_next_session: true,
            show_pie_icon: true,
            use_ring: false,
            separator_style: SeparatorStyle::Chevron,
            launch_at_login: true,
            show_on_taskbar: true,
        }
    }
}

impl AppSettings {
    pub fn menu_icon(&self) -> MenuIcon {
        if !self.show_pie_icon {
            MenuIcon::Off
        } else if self.use_ring {
            MenuIcon::Ring
        } else {
            MenuIcon::Pie
        }
    }

    pub fn set_menu_icon(&mut self, icon: MenuIcon) {
        self.show_pie_icon = icon != MenuIcon::Off;
        if icon != MenuIcon::Off {
            self.use_ring = icon == MenuIcon::Ring;
        }
    }

    pub fn apply_preset(&mut self, look: MenuBarLook) {
        let p = look.preset();
        self.menu_bar_look = look;
        self.set_menu_icon(p.icon);
        if p.icon == MenuIcon::Pie {
            self.pie_colour = p.pie_colour;
        }
        self.show_percent = p.percent;
        self.show_next_session = p.next_session;
        self.show_last_turn = p.last_turn;
        self.separator_style = p.separator;
    }

    /// The preset these settings match exactly, or None (Custom).
    pub fn active_preset(&self) -> Option<MenuBarLook> {
        let p = self.menu_bar_look.preset();
        let same = self.menu_icon() == p.icon
            && (p.icon != MenuIcon::Pie || self.pie_colour == p.pie_colour)
            && self.show_percent == p.percent
            && self.show_next_session == p.next_session
            && self.show_last_turn == p.last_turn
            && self.separator_style == p.separator;
        same.then_some(self.menu_bar_look)
    }

    /// Windows has the Style switcher off: Legacy settings (from a shared
    /// settings file) open as Minimalist.
    pub fn minimalist_only(mut self) -> Self {
        if !matches!(self.layout, AppLayout::Paradox | AppLayout::ParadoxCentred) {
            self.layout = AppLayout::Paradox;
        }
        self.theme = AppTheme::Paradox;
        self.text_scale = self.text_scale.clamp(0.85, 1.3);
        self
    }
}

pub fn load_settings() -> AppSettings {
    load::<AppSettings>("settings.json").minimalist_only()
}
pub fn save_settings(s: &AppSettings) {
    save("settings.json", s)
}

// MARK: - Saved login session

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SavedCookie {
    pub name: String,
    pub value: String,
    pub domain: String,
}

pub fn load_cookie_jar() -> Vec<SavedCookie> {
    load("cookies.json")
}
pub fn save_cookie_jar(c: &[SavedCookie]) {
    save("cookies.json", &c.to_vec())
}

/// The browser identity the login window used — requests reuse it so the
/// session looks like the same browser that created it.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct SessionInfo {
    pub user_agent: String,
}
pub fn load_session_info() -> SessionInfo {
    load("session.json")
}
pub fn save_session_info(s: &SessionInfo) {
    save("session.json", s)
}

// MARK: - Where transcript reading stopped (scan-offsets.json)

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct SavedOffsets {
    pub offsets: std::collections::HashMap<String, u64>,
    pub turn_count: i64,
}

pub fn load_offsets() -> Option<SavedOffsets> {
    let bytes = std::fs::read(data_dir().join("scan-offsets.json")).ok()?;
    serde_json::from_slice(&bytes).ok()
}
pub fn save_offsets(o: &SavedOffsets) {
    save("scan-offsets.json", o)
}

// MARK: - Fetch log (fetch-log.jsonl): every usage fetch, for checking the numbers later

pub fn append_fetch_log(mut entry: serde_json::Map<String, serde_json::Value>) {
    use std::io::Write;
    use std::sync::atomic::{AtomicU32, Ordering};
    static APPENDS: AtomicU32 = AtomicU32::new(0);
    entry.insert("at".into(), Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true).into());
    let path = data_dir().join("fetch-log.jsonl");
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&path) {
        let _ = writeln!(f, "{}", serde_json::Value::Object(entry));
    }
    // Keep the last 2000 entries, trimmed every 200 appends.
    if APPENDS.fetch_add(1, Ordering::Relaxed) % 200 == 199 {
        if let Ok(text) = std::fs::read_to_string(&path) {
            let lines: Vec<&str> = text.lines().collect();
            if lines.len() > 2000 {
                let _ = std::fs::write(&path, lines[lines.len() - 2000..].join("\n") + "\n");
            }
        }
    }
}

// MARK: - Sentinel's memory of what it sent (sentinel.json)

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct SentinelState {
    pub sent: std::collections::HashMap<String, f64>,
    pub failing: std::collections::HashMap<String, f64>,
}
pub fn load_sentinel() -> SentinelState {
    load("sentinel.json")
}
pub fn save_sentinel(s: &SentinelState) {
    save("sentinel.json", s)
}
