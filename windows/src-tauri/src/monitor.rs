//! Port of the Swift `UsageMonitor` (App.swift, ClaudeWatch.swift,
//! ParadoxPopover.swift's data): reads every local Claude Code transcript,
//! fetches the real usage numbers, keeps the calibration maths, and pushes a
//! snapshot to every window whenever anything changes.

#![allow(dead_code)]

use crate::core::*;
use crate::store::{self, AppLayout, AppSettings, MenuBarLook, SyncState};
use crate::{api, scan, sentinel, tray};
use chrono::{DateTime, Local, Utc};
use parking_lot::Mutex;
use serde::Serialize;
use serde_json::{Map, Value};
use std::collections::{HashMap, HashSet};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager};

pub const PHONE_PORT: u16 = 8731;
const FETCH_COOLDOWN: Duration = Duration::from_secs(5);

pub struct Inner {
    pub sync: SyncState,
    pub settings: AppSettings,
    pub recent: Vec<TurnUsage>,
    pub last_turn: Option<TurnUsage>,
    pub last_impact: Option<f64>,
    pub turn_count: i64,
    pub status_message: String,
    pub is_fetching: bool,
    last_fetch_trigger: Option<Instant>,
    /// The newest usage-limit line Claude Code wrote.
    pub limit_event: Option<LimitEvent>,
    /// Limit resets left (claude.ai's "Limit resets · N available"); None until read.
    pub limit_resets: Option<LimitResets>,
    /// Usage credits (claude.ai's `spend`); None until read.
    pub credits: Option<UsageCredits>,
    // Legacy (Insights), kept for the Legacy style.
    pub sessions: Vec<SessionSummary>,
    pub insights: Vec<Insight>,
    pub insights_loading: bool,
    pub use_24h: bool,
}

pub struct Monitor(pub Mutex<Inner>);

impl Monitor {
    pub fn new(use_24h: bool) -> Self {
        Monitor(Mutex::new(Inner {
            sync: store::load_sync_state(),
            settings: store::load_settings(),
            recent: Vec::new(),
            last_turn: None,
            last_impact: None,
            turn_count: 0,
            status_message: String::new(),
            is_fetching: false,
            last_fetch_trigger: None,
            limit_event: None,
            limit_resets: None,
            credits: None,
            sessions: Vec::new(),
            insights: Vec::new(),
            insights_loading: false,
            use_24h,
        }))
    }
}

impl Inner {
    /// The session's figure; 0 once its window has ended, without waiting for the next fetch.
    pub fn percent(&self) -> f64 {
        if let Some(r) = self.sync.session_resets_at {
            if r <= Utc::now() {
                return 0.0;
            }
        }
        self.sync.session_percent.unwrap_or(0.0)
    }

    pub fn is_connected(&self) -> bool {
        self.sync.has_connected_once
    }

    /// The limit Claude Code last reported, while it still applies.
    pub fn active_limit(&self) -> Option<&LimitEvent> {
        let event = self.limit_event.as_ref()?;
        let now = Utc::now();
        match event.kind {
            LimitKind::Release => None,
            LimitKind::Reached => {
                // claude.ai checked since the limit was hit and you're below 99%: you're back.
                if let (Some(fetched), Some(p)) = (self.sync.last_fetch_at, self.sync.session_percent) {
                    if fetched > event.timestamp && p < 99.0 {
                        return None;
                    }
                }
                let resets = event.resets_at.or(self.sync.session_resets_at);
                (resets.map(|r| r > now) == Some(true)).then_some(event)
            }
            LimitKind::WrapUp => {
                // No reset time on a wrap-up line: the real usage decides.
                if let Some(p) = self.sync.session_percent {
                    return (p >= 99.0).then_some(event);
                }
                ((now - event.timestamp).num_seconds() < 15 * 60).then_some(event)
            }
        }
    }

    pub fn is_wrapping_up(&self) -> bool {
        match self.active_limit() {
            Some(e) if e.kind == LimitKind::WrapUp => (Utc::now() - e.timestamp).num_seconds() < 15 * 60,
            _ => false,
        }
    }

    pub fn limit_notice(&self) -> Option<LimitNoticeView> {
        let event = self.active_limit()?;
        let now = Utc::now();
        let resets = event.resets_at.or(if limit_type_name(event.limit_type.as_deref()) == "weekly" {
            self.sync.weekly_resets_at
        } else {
            self.sync.session_resets_at
        });
        let time = resets.map(|d| {
            if d.with_timezone(&Local).date_naive() == now.with_timezone(&Local).date_naive() {
                short_time(d)
            } else {
                format!("{} {}", d.with_timezone(&Local).format("%a"), short_time(d))
            }
        });
        Some(LimitNoticeView {
            new_session: time,
            refill_in: resets.map(|r| duration_until(r, now)),
            wrapping: self.is_wrapping_up(),
            resets: self.limit_resets.as_ref().map(|r| r.total()),
        })
    }

    /// Menu bar text, respecting which segments are enabled in Settings.
    pub fn menu_bar_text(&self) -> String {
        let s = &self.settings;
        let mut segments: Vec<String> = Vec::new();
        if s.show_percent {
            segments.push(format!("{:.0}%", self.percent()));
        }
        if s.show_last_turn {
            if let Some(impact) = self.last_impact {
                segments.push(format!("+{:.2}% last turn", impact));
            }
        }
        if let Some(limit) = self.active_limit() {
            // Out of usage: say so, in place of the next-session time.
            let resets = limit.resets_at.or(self.sync.session_resets_at);
            segments.push(resets.map(|r| format!("Out until {}", short_time(r))).unwrap_or_else(|| "Out of usage".into()));
        } else if s.show_next_session {
            if let Some(resets) = self.sync.session_resets_at {
                segments.push(format!("New session at {}", short_time(resets)));
            }
        }
        if segments.is_empty() && !s.show_pie_icon {
            segments.push(format!("{:.0}%", self.percent()));
        }
        segments.join(&separator(s))
    }
}

fn separator(s: &AppSettings) -> String {
    format!("  {}  ", s.separator_style.glyph())
}

// MARK: - What the popover shows (ParadoxPopoverData)

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct TurnView {
    pub id: String,
    pub model: String,
    pub ago: String,
    pub impact: Option<String>,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct LimitNoticeView {
    pub new_session: Option<String>,
    pub refill_in: Option<String>,
    pub wrapping: bool,
    pub resets: Option<i64>,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct PopoverView {
    pub percent: f64,
    pub new_session: Option<String>,
    pub session_in: Option<String>,
    pub weekly: Option<f64>,
    pub top: Option<f64>,
    pub turns: Vec<TurnView>,
    pub connect_title: Option<String>,
    pub limit: Option<LimitNoticeView>,
    pub burn_at: Option<String>,
    pub burn_in: Option<String>,
    pub resets: Option<i64>,
    pub resets_detail: Option<String>,
    pub credits: Option<String>,
    pub no_session: bool,
    /// "classic" or "centred".
    pub variant: &'static str,
    pub text_scale: f64,
}

fn popover_view(s: &Inner) -> PopoverView {
    let now = Utc::now();
    let centred = s.settings.layout == AppLayout::ParadoxCentred;
    // Model Usage can be hidden only in Centred; Classic always shows it.
    let show_model_usage = !centred || s.settings.show_model_usage;
    let out = s.sync.session_percent.unwrap_or(0.0) >= 100.0 || s.active_limit().is_some();
    let burn = if s.settings.show_burn && !out {
        session_run_out_estimate_capped(s.sync.session_percent, s.sync.session_resets_at, now, false)
    } else {
        None
    };
    let newest = s.recent.first().map(|t| t.id.clone());
    PopoverView {
        percent: s.percent(),
        new_session: s.sync.session_resets_at.map(short_time),
        session_in: s.sync.session_resets_at.map(|r| duration_until(r, now)),
        weekly: if show_model_usage { s.sync.weekly_percent } else { None },
        top: if show_model_usage { s.sync.top_model_percent } else { None },
        turns: s
            .recent
            .iter()
            .take(5)
            .map(|t| TurnView {
                id: t.id.clone(),
                model: pretty_model_name(&t.model),
                ago: relative_time(t.timestamp, now),
                impact: turn_impact_text(t, s.sync.calibration_factor, Some(&t.id) == newest.as_ref(), s.last_impact),
            })
            .collect(),
        connect_title: if s.is_connected() {
            s.sync.last_fetch_failed.then(|| "Reconnect".to_string())
        } else {
            Some("Connect Claude account".into())
        },
        limit: s.limit_notice(),
        burn_at: burn.map(|b| burn_time_text(b, now)),
        burn_in: burn.map(|b| duration_until(b, now)),
        resets: if s.settings.show_resets { s.limit_resets.as_ref().map(|r| r.total()).filter(|t| *t > 0) } else { None },
        resets_detail: s.limit_resets.as_ref().map(|r| resets_description(r, s.sync.top_model_name.as_deref())),
        credits: if s.settings.show_credits { s.credits.as_ref().map(|c| c.summary()) } else { None },
        no_session: s.is_connected()
            && !s.sync.last_fetch_failed
            && !out
            && s.sync.session_resets_at.map_or(true, |r| r <= now),
        variant: if centred { "centred" } else { "classic" },
        text_scale: s.settings.text_scale,
    }
}

// MARK: - The menu bar item's looks (MenuBarLooks.swift)

#[derive(Serialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum PieceWeight {
    System,
    Regular,
    Medium,
}

#[derive(Serialize, Clone)]
pub struct MenuBarPiece {
    pub text: String,
    pub weight: PieceWeight,
    pub secondary: bool,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct MenuBarView {
    /// "pie", "ring" or "none".
    pub icon: &'static str,
    /// The icon as drawn, a PNG data URL at 2×.
    pub icon_png: Option<String>,
    /// The same for the taskbar, whose colour may be light.
    pub strip_icon_png: Option<String>,
    pub pieces: Vec<MenuBarPiece>,
    pub text: String,
}

fn piece(text: impl Into<String>, weight: PieceWeight, secondary: bool) -> MenuBarPiece {
    MenuBarPiece { text: text.into(), weight, secondary }
}

/// Every look uses the same facts as `menu_bar_text`; a look only changes how
/// it is set: font, weight, grey labels, shorter labels.
pub fn menu_bar_content(settings: &AppSettings, menu_bar_text: &str) -> (&'static str, Vec<MenuBarPiece>) {
    let icon = if settings.show_pie_icon { if settings.use_ring { "ring" } else { "pie" } } else { "none" };
    let sep = separator(settings);
    let classic_title = if settings.show_pie_icon { format!("{sep}{menu_bar_text}") } else { menu_bar_text.to_string() };
    let look = settings.menu_bar_look;
    if look == MenuBarLook::Classic {
        return (icon, vec![piece(classic_title, PieceWeight::System, false)]);
    }
    let text = if menu_bar_text.is_empty() { classic_title.clone() } else { menu_bar_text.to_string() };
    let segments: Vec<String> = text.split(sep.as_str()).map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect();
    let split = |seg: &str| -> (String, String) {
        for label in ["New session at ", "Out until "] {
            if let Some(v) = seg.strip_prefix(label) {
                return (label.to_string(), v.to_string());
            }
        }
        if let Some(v) = seg.strip_suffix(" last turn") {
            return (" last turn".to_string(), v.to_string());
        }
        (String::new(), seg.to_string())
    };
    let is_figure = |v: &str| v.ends_with('%') && !v.starts_with('+') && !v.starts_with('<');

    let mut out = Vec::new();
    let lead = if icon == "none" {
        String::new()
    } else if matches!(look, MenuBarLook::TwoTone | MenuBarLook::RingOnly) {
        " ".to_string()
    } else {
        sep.clone()
    };
    if !lead.is_empty() {
        let plain = look == MenuBarLook::Compact;
        out.push(piece(lead, if plain { PieceWeight::System } else { PieceWeight::Regular }, !plain));
    }
    for (i, seg) in segments.iter().enumerate() {
        if i > 0 {
            let grey = matches!(look, MenuBarLook::ClassicTwoTone | MenuBarLook::TwoTone);
            out.push(piece(sep.clone(), if look == MenuBarLook::Compact { PieceWeight::System } else { PieceWeight::Regular }, grey));
        }
        let (label, value) = split(seg);
        let figure = is_figure(&value) && label.is_empty();
        match look {
            MenuBarLook::ClassicTwoTone => {
                out.push(piece(seg.clone(), if figure { PieceWeight::Medium } else { PieceWeight::Regular }, !figure))
            }
            MenuBarLook::Compact => out.push(piece(value, PieceWeight::System, false)),
            MenuBarLook::TwoTone => {
                if figure {
                    out.push(piece(value, PieceWeight::Medium, false));
                } else if label == "New session at " {
                    out.push(piece(format!("New session {value}"), PieceWeight::Regular, true));
                } else if label.starts_with(' ') {
                    out.push(piece(format!("{value}{label}"), PieceWeight::Regular, true));
                } else {
                    out.push(piece(format!("{label}{value}"), PieceWeight::Regular, true));
                }
            }
            MenuBarLook::RingOnly => {
                out.push(piece(value, if figure { PieceWeight::Medium } else { PieceWeight::Regular }, !figure))
            }
            MenuBarLook::Classic => {}
        }
    }
    (icon, out)
}

fn menu_bar_view(s: &Inner, percent: f64) -> MenuBarView {
    let settings = &s.settings;
    let text = s.menu_bar_text();
    let (icon, pieces) = menu_bar_content(settings, &text);
    let png = |light: bool| match icon {
        "pie" => Some(tray::png_data_url(&tray::render_pie_rgba(percent, 2.0, 0.0, settings.pie_colour, light))),
        "ring" => Some(tray::png_data_url(&tray::render_ring_on(percent, 2.0, light))),
        _ => None,
    };
    let light = tray::light_taskbar();
    MenuBarView { icon, icon_png: png(false), strip_icon_png: if light { png(true) } else { png(false) }, pieces, text }
}

// MARK: - Snapshot sent to the UI

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub popover: PopoverView,
    pub settings: AppSettings,
    pub menu_bar: MenuBarView,
    /// The preset the settings match, or None for Custom.
    pub active_preset: Option<MenuBarLook>,
    pub percent: f64,
    pub is_connected: bool,
    pub is_fetching: bool,
    pub status_message: String,
    pub light_taskbar: bool,
    pub use_24h: bool,
}

pub fn snapshot(app: &AppHandle) -> Snapshot {
    let m = app.state::<Monitor>();
    let s = m.0.lock();
    let percent = s.percent();
    Snapshot {
        popover: popover_view(&s),
        settings: s.settings.clone(),
        menu_bar: menu_bar_view(&s, percent),
        active_preset: s.settings.active_preset(),
        percent,
        is_connected: s.is_connected(),
        is_fetching: s.is_fetching,
        status_message: s.status_message.clone(),
        light_taskbar: tray::light_taskbar(),
        use_24h: s.use_24h,
    }
}

/// Push the latest state everywhere: every window, the tray icon and the taskbar text.
pub fn broadcast(app: &AppHandle) {
    let snap = snapshot(app);
    let _ = app.emit("state", &snap);
    tray::refresh(app);
}

// MARK: - Legacy: phone dashboard (personal builds) and Insights

pub fn phone_url() -> String {
    let ip = local_ip_address::local_ip()
        .ok()
        .filter(|ip| ip.is_ipv4())
        .map(|ip| ip.to_string())
        .unwrap_or_else(|| "127.0.0.1".into());
    format!("http://{ip}:{PHONE_PORT}")
}

/// What the phone dashboard polls — same keys as the Mac statusSnapshot().
pub fn status_json(app: &AppHandle) -> Value {
    let m = app.state::<Monitor>();
    let s = m.0.lock();
    let mut d = Map::new();
    d.insert("percent".into(), s.percent().into());
    d.insert("turnCount".into(), s.turn_count.into());
    if let Some(w) = s.sync.weekly_percent {
        d.insert("weeklyPercent".into(), w.into());
    }
    if let Some(t) = &s.last_turn {
        d.insert("lastTurnModel".into(), t.model.replace("claude-", "").into());
    }
    if let Some(i) = s.last_impact {
        d.insert("lastTurnImpact".into(), i.into());
    }
    if let Some(last) = s.sync.last_fetch_at {
        d.insert("lastScrapeRelative".into(), relative_time(last, Utc::now()).into());
    }
    if let Some(top) = s.insights.first() {
        d.insert("topInsight".into(), top.title.clone().into());
    }
    Value::Object(d)
}

pub fn refresh_insights(app: &AppHandle) {
    {
        let m = app.state::<Monitor>();
        m.0.lock().insights_loading = true;
    }
    let app = app.clone();
    std::thread::spawn(move || {
        let sessions = scan::scan_all_sessions();
        let (weekly, pct, resets) = {
            let m = app.state::<Monitor>();
            let s = m.0.lock();
            (s.sync.weekly_percent, s.sync.session_percent, s.sync.session_resets_at)
        };
        let insights = generate_insights(&sessions, weekly, pct, resets, Utc::now());
        let m = app.state::<Monitor>();
        let mut s = m.0.lock();
        s.sessions = sessions;
        s.insights = insights;
        s.insights_loading = false;
    });
}

// MARK: - Reading transcripts
//
// Event-driven, like the Mac's FSEvents: Windows tells us when a transcript
// changes (ReadDirectoryChangesW, through `notify`), so with Claude idle Usage
// does no work. Reading resumes from the positions saved last time
// (scan-offsets.json); a slow safety-net scan catches anything an event missed.

struct Scanner {
    offsets: HashMap<String, u64>,
    seen: HashSet<String>,
    turn_count: i64,
    last_save: Option<Instant>,
}

static SCANNER: Mutex<Option<Scanner>> = Mutex::new(None);

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    /// Fill the recent-turns list from already-read text without counting it again.
    Seed,
    /// First run ever: count history, but don't calibrate, pulse or fetch on it.
    CatchUp,
    /// New lines.
    Live,
}

#[derive(Default)]
struct Found {
    turns: Vec<TurnUsage>,
    limit: Option<LimitEvent>,
}

fn all_transcript_files(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else { return };
    for entry in rd.flatten() {
        let p = entry.path();
        match entry.file_type() {
            Ok(ft) if ft.is_dir() => all_transcript_files(&p, out),
            Ok(_) if p.extension().map(|x| x == "jsonl").unwrap_or(false) => out.push(p),
            _ => {}
        }
    }
}

/// Reads every complete line of `path` in [start, end), in chunks. Returns the
/// bytes consumed: up to and including the last newline, so a line still being
/// written is left for the next read.
fn read_lines(path: &Path, start: u64, end: u64, mut each: impl FnMut(&str)) -> u64 {
    let Ok(mut f) = std::fs::File::open(path) else { return 0 };
    if end <= start || f.seek(SeekFrom::Start(start)).is_err() {
        return 0;
    }
    let mut remaining = end - start;
    let mut carry: Vec<u8> = Vec::new();
    let mut consumed = 0u64;
    let mut chunk = vec![0u8; 4 << 20];
    while remaining > 0 {
        let want = (remaining as usize).min(chunk.len());
        let n = match f.read(&mut chunk[..want]) {
            Ok(0) | Err(_) => break,
            Ok(n) => n,
        };
        remaining -= n as u64;
        carry.extend_from_slice(&chunk[..n]);
        let Some(last_nl) = carry.iter().rposition(|b| *b == b'\n') else { continue };
        for line in carry[..last_nl].split(|b| *b == b'\n') {
            if !line.is_empty() {
                each(&String::from_utf8_lossy(line));
            }
        }
        consumed += last_nl as u64 + 1;
        carry.drain(..=last_nl);
    }
    consumed
}

fn read_into(sc: &mut Scanner, path: &Path, start: u64, end: u64, mode: Mode, found: &mut Found) -> u64 {
    let path_str = path.to_string_lossy().to_string();
    let mut n = 0i64;
    let consumed = read_lines(path, start, end, |line| {
        if let Some(ev) = parse_limit_event(line) {
            if found.limit.as_ref().map_or(true, |l| ev.timestamp >= l.timestamp) {
                found.limit = Some(ev);
            }
        }
        if let Some(turn) = parse_turn_usage(line, &path_str) {
            // "<synthetic>": Claude Code's zero-token system lines, not turns.
            if turn.model != "<synthetic>" && sc.seen.insert(turn.id.clone()) {
                n += 1;
                found.turns.push(turn);
            }
        }
    });
    if mode != Mode::Seed {
        sc.turn_count += n;
    }
    consumed
}

fn tail(sc: &mut Scanner, path: &Path, mode: Mode, found: &mut Found) {
    let key = path.to_string_lossy().to_string();
    let Ok(size) = std::fs::metadata(path).map(|m| m.len()) else { return };
    let mut offset = sc.offsets.get(&key).copied().unwrap_or(0);
    if offset > size {
        offset = 0; // replaced or truncated: read it afresh
    }
    if size <= offset {
        return;
    }
    let consumed = read_into(sc, path, offset, size, mode, found);
    sc.offsets.insert(key, offset + consumed);
}

/// After resuming, fill the recent-turns list from the end of the newest
/// transcripts (only what was read last time), without counting those turns again.
fn seed_recent(sc: &mut Scanner, files: &[PathBuf], found: &mut Found) {
    let mut by_age: Vec<(std::time::SystemTime, &PathBuf)> = files
        .iter()
        .map(|p| (std::fs::metadata(p).and_then(|m| m.modified()).unwrap_or(std::time::UNIX_EPOCH), p))
        .collect();
    by_age.sort_by(|a, b| b.0.cmp(&a.0));
    for (_, path) in by_age.into_iter().take(6) {
        let key = path.to_string_lossy().to_string();
        let size = std::fs::metadata(path).map(|m| m.len()).unwrap_or(0);
        let bound = sc.offsets.get(&key).copied().unwrap_or(0).min(size);
        if bound == 0 {
            continue;
        }
        // The last 400 KB is plenty for ten recent turns. Skip the first, cut-off line.
        let mut start = bound.saturating_sub(400_000);
        if start > 0 {
            if let Ok(mut f) = std::fs::File::open(path) {
                let _ = f.seek(SeekFrom::Start(start));
                let mut buf = vec![0u8; 1 << 20];
                if let Ok(n) = f.read(&mut buf) {
                    match buf[..n].iter().position(|b| *b == b'\n') {
                        Some(nl) => start += nl as u64 + 1,
                        None => continue,
                    }
                }
            }
        }
        read_into(sc, path, start, bound, Mode::Seed, found);
    }
}

fn save_offsets(sc: &mut Scanner, force: bool) {
    if !force && sc.last_save.map_or(false, |t| t.elapsed() < Duration::from_secs(20)) {
        return;
    }
    sc.last_save = Some(Instant::now());
    store::save_offsets(&store::SavedOffsets { offsets: sc.offsets.clone(), turn_count: sc.turn_count });
}

/// Called at quit so the next launch resumes exactly.
pub fn save_offsets_now() {
    if let Some(sc) = SCANNER.lock().as_mut() {
        save_offsets(sc, true);
    }
}

/// Hands what one pass found to the UI state, in one go.
fn apply_found(app: &AppHandle, found: Found, mode: Mode, total_count: i64) {
    if found.turns.is_empty() && found.limit.is_none() {
        return;
    }
    let live = mode == Mode::Live && !found.turns.is_empty();
    let should_fetch;
    {
        let m = app.state::<Monitor>();
        let mut s = m.0.lock();
        if let Some(ev) = found.limit {
            if s.limit_event.as_ref().map_or(true, |l| ev.timestamp >= l.timestamp) {
                s.limit_event = Some(ev);
            }
        }
        if !found.turns.is_empty() {
            s.turn_count = total_count;
            if mode == Mode::Live {
                s.sync.accumulated_weighted_cost += found.turns.iter().map(|t| t.weighted_cost()).sum::<f64>();
            }
            let newest = found.turns.iter().max_by_key(|t| t.timestamp).cloned();
            let mut all = std::mem::take(&mut s.recent);
            all.extend(found.turns);
            all.sort_by(|a, b| b.timestamp.cmp(&a.timestamp));
            all.truncate(10);
            s.recent = all;
            // Only the chronologically newest turn moves lastTurn and its impact.
            if let Some(newest) = newest {
                if s.last_turn.as_ref().map_or(true, |l| newest.timestamp >= l.timestamp) {
                    if mode == Mode::Live || mode == Mode::Seed {
                        if let Some(f) = s.sync.calibration_factor {
                            if f > 0.0 && newest.weighted_cost() > 0.0 {
                                s.last_impact = Some(newest.weighted_cost() * f);
                            }
                        }
                    }
                    s.last_turn = Some(newest);
                }
            }
            if mode == Mode::Live {
                store::save_sync_state(&s.sync);
            }
        }
        should_fetch = live
            && s.is_connected()
            && s.last_fetch_trigger.map_or(true, |t| t.elapsed() >= FETCH_COOLDOWN);
        if should_fetch {
            s.last_fetch_trigger = Some(Instant::now());
        }
    }
    broadcast(app);
    if live {
        tray::pulse(app);
    }
    if should_fetch {
        refresh_now(app.clone());
    }
}

fn scan_pass(app: &AppHandle, only: Option<Vec<PathBuf>>, mode: Mode) {
    let (found, count) = {
        let mut guard = SCANNER.lock();
        let Some(sc) = guard.as_mut() else { return };
        let mut found = Found::default();
        let files = match only {
            Some(p) => p,
            None => {
                let mut f = Vec::new();
                all_transcript_files(&scan::projects_dir(), &mut f);
                f
            }
        };
        for f in &files {
            tail(sc, f, mode, &mut found);
        }
        save_offsets(sc, false);
        (found, sc.turn_count)
    };
    apply_found(app, found, mode, count);
}

fn start_scanning(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        let saved = store::load_offsets();
        let resumed = saved.is_some();
        {
            let saved = saved.unwrap_or_default();
            *SCANNER.lock() = Some(Scanner { offsets: saved.offsets, seen: HashSet::new(), turn_count: saved.turn_count, last_save: None });
            app.state::<Monitor>().0.lock().turn_count = saved.turn_count;
        }
        if resumed {
            let (found, count) = {
                let mut guard = SCANNER.lock();
                let sc = guard.as_mut().unwrap();
                let mut files = Vec::new();
                all_transcript_files(&scan::projects_dir(), &mut files);
                let mut found = Found::default();
                seed_recent(sc, &files, &mut found);
                (found, sc.turn_count)
            };
            apply_found(&app, found, Mode::Seed, count);
            scan_pass(&app, None, Mode::Live);
        } else {
            scan_pass(&app, None, Mode::CatchUp);
            save_offsets_now();
        }

        // Watch for changes; fall back to polling if the folder can't be watched.
        let (tx, rx) = mpsc::channel::<PathBuf>();
        let dir = scan::projects_dir();
        let _ = std::fs::create_dir_all(&dir);
        let watcher = {
            use notify::Watcher;
            let tx = tx.clone();
            notify::recommended_watcher(move |res: notify::Result<notify::Event>| {
                if let Ok(ev) = res {
                    for p in ev.paths {
                        if p.extension().map_or(false, |x| x == "jsonl") {
                            let _ = tx.send(p);
                        }
                    }
                }
            })
            .ok()
            .and_then(|mut w| w.watch(&dir, notify::RecursiveMode::Recursive).ok().map(|_| w))
        };
        let safety_net = if watcher.is_some() { Duration::from_secs(300) } else { Duration::from_secs(2) };
        let mut last_full = Instant::now();
        loop {
            let wait = safety_net.saturating_sub(last_full.elapsed());
            match rx.recv_timeout(wait) {
                Ok(first) => {
                    // Gather the burst: Claude Code writes several lines in quick succession.
                    let mut paths = HashSet::from([first]);
                    let until = Instant::now() + Duration::from_millis(250);
                    while let Ok(p) = rx.recv_timeout(until.saturating_duration_since(Instant::now())) {
                        paths.insert(p);
                    }
                    scan_pass(&app, Some(paths.into_iter().collect()), Mode::Live);
                }
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    scan_pass(&app, None, Mode::Live);
                    last_full = Instant::now();
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => {
                    std::thread::sleep(safety_net);
                    scan_pass(&app, None, Mode::Live);
                }
            }
        }
    });
}

// MARK: - Fetching the real numbers

pub fn refresh_now(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        {
            let m = app.state::<Monitor>();
            m.0.lock().is_fetching = true;
        }
        broadcast(&app);
        let result = api::fetch_raw_usage_json().await;
        {
            let m = app.state::<Monitor>();
            let mut s = m.0.lock();
            s.is_fetching = false;
            match result {
                Err(e) => {
                    let mut entry = Map::new();
                    entry.insert("ok".into(), false.into());
                    entry.insert("error".into(), e.message.clone().into());
                    store::append_fetch_log(entry);
                    s.sync.last_fetch_failed = true;
                    store::save_sync_state(&s.sync);
                    s.status_message = format!("Auto-sync failed: {e}");
                    // The endpoint itself misbehaving for an hour (not a lapsed sign-in, not offline).
                    if e.code == 5 || (e.code >= 300 && e.code != 401 && e.code != 403) {
                        let detail = if e.code == 5 { "not JSON".to_string() } else { format!("HTTP {}", e.code) };
                        sentinel::failing("usage-api-status", &detail);
                    }
                }
                Ok(json) => {
                    sentinel::fine("usage-api-status");
                    apply_usage_json(&mut s, &json);
                }
            }
        }
        broadcast(&app);
    });
}

fn window_values(json: &Map<String, Value>, key: &str) -> (Option<f64>, Option<DateTime<Utc>>) {
    match json.get(key).and_then(Value::as_object) {
        Some(w) => (
            w.get("utilization").and_then(Value::as_f64),
            w.get("resets_at").and_then(Value::as_str).and_then(parse_usage_date),
        ),
        None => (None, None),
    }
}

fn apply_usage_json(s: &mut Inner, json: &Map<String, Value>) {
    let (new_session_percent, new_session_resets) = window_values(json, "five_hour");
    let (new_weekly_percent, new_weekly_resets) = window_values(json, "seven_day");

    // The fields the headline number comes from. If they go, the API changed under us.
    let util = |k: &str| json.get(k).and_then(|w| w.get("utilization")).filter(|v| !v.is_null()).is_some();
    if !util("five_hour") || !util("seven_day") {
        let mut keys: Vec<&String> = json.keys().collect();
        keys.sort();
        sentinel::report("usage-api-shape", &format!("top-level keys: {}", keys.iter().map(|k| k.as_str()).collect::<Vec<_>>().join(", ")));
    }
    let five = json.get("five_hour");
    let mut entry = Map::new();
    entry.insert("ok".into(), true.into());
    entry.insert("session".into(), five.and_then(|f| f.get("utilization")).cloned().unwrap_or(Value::Null));
    entry.insert("precise".into(), five.and_then(|f| f.get("utilization_precise")).cloned().unwrap_or(Value::Null));
    entry.insert("resets".into(), five.and_then(|f| f.get("resets_at")).cloned().unwrap_or(Value::Null));
    entry.insert("weekly".into(), json.get("seven_day").and_then(|f| f.get("utilization")).cloned().unwrap_or(Value::Null));
    store::append_fetch_log(entry);

    let whole = Value::Object(json.clone());
    s.limit_resets = parse_limit_resets(&whole, Utc::now());
    s.credits = parse_usage_credits(&whole);
    if json.get("cedar_ember").is_none() {
        sentinel::report("usage-api-resets", "no cedar_ember block: limit resets can't be shown");
    }

    // Model-scoped weekly limit (the top model's own allowance, e.g. Fable).
    let (mut top_percent, mut top_name) = (None, None);
    if let Some(limits) = json.get("limits").and_then(Value::as_array) {
        if let Some(l) = limits.iter().find(|l| l.get("kind").and_then(Value::as_str) == Some("weekly_scoped")) {
            top_percent = l.get("percent").and_then(Value::as_f64);
            top_name = l.pointer("/scope/model/display_name").and_then(Value::as_str).map(str::to_string);
        }
    }

    let Some(session_percent) = new_session_percent else {
        s.sync.last_fetch_failed = true;
        store::save_sync_state(&s.sync);
        s.status_message = "Connected, but couldn't find usage numbers in the response — Anthropic may have changed the API shape.".into();
        return;
    };

    let delta = turn_percent_impact(s.sync.session_percent, s.sync.session_resets_at, session_percent, new_session_resets);
    match delta {
        Some(d) if d > 0.0 => {
            // The API genuinely ticked up: learn the calibration factor.
            if s.sync.accumulated_weighted_cost > 0.0 {
                s.sync.calibration_factor = Some(d / s.sync.accumulated_weighted_cost);
            }
            s.sync.accumulated_weighted_cost = 0.0;
            s.last_impact = Some(d);
        }
        None => {
            // New window or no previous data: restart calibration.
            s.sync.accumulated_weighted_cost = 0.0;
            s.last_impact = None;
        }
        _ => {} // Same percent as before — keep the calibrated estimate.
    }

    s.sync.session_percent = Some(session_percent);
    s.sync.session_resets_at = new_session_resets;
    s.sync.weekly_percent = new_weekly_percent;
    s.sync.weekly_resets_at = new_weekly_resets;
    s.sync.top_model_percent = top_percent;
    s.sync.top_model_name = top_name;
    s.sync.last_fetch_at = Some(Utc::now());
    s.sync.last_fetch_failed = false;
    s.sync.has_connected_once = true;
    store::save_sync_state(&s.sync);
    s.status_message = "Auto-synced from your account.".into();
}

// MARK: - Background loops

pub fn start(app: &AppHandle) {
    start_scanning(app);

    let connected = app.state::<Monitor>().0.lock().is_connected();
    if connected {
        refresh_now(app.clone());
    }
    // Safety-net re-check even if no turns happen for a while.
    let a = app.clone();
    tauri::async_runtime::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(60));
        interval.tick().await; // first tick fires immediately; skip it
        loop {
            interval.tick().await;
            refresh_now(a.clone());
        }
    });

    // Relative times ("3 min ago") and countdowns ("In 48 min") go stale without a nudge.
    let a = app.clone();
    std::thread::spawn(move || loop {
        std::thread::sleep(Duration::from_secs(30));
        broadcast(&a);
    });
}
