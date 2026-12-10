//! Port of the Swift `UsageCore` module: pure logic, no I/O, no UI.
//! Every function mirrors its Swift counterpart; the tests at the bottom are
//! the Swift `UsageTests` suite, case for case.

use chrono::{DateTime, Duration, Local, Utc};
use serde::Serialize;
use serde_json::Value;

// MARK: - Per-model pricing (per million tokens)

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ModelPricing {
    pub input: f64,
    pub output: f64,
}

pub fn pricing_for(model: &str) -> ModelPricing {
    match model {
        "claude-sonnet-4-6" => ModelPricing { input: 3.00, output: 15.00 },
        "claude-opus-4-8" => ModelPricing { input: 5.00, output: 25.00 },
        "claude-haiku-4-5" => ModelPricing { input: 1.00, output: 5.00 },
        "claude-fable-5" => ModelPricing { input: 10.00, output: 50.00 },
        _ => {
            // Fallback by family, for versions not yet listed (e.g. a new
            // "claude-opus-4-9"); no recognisable family (or "<synthetic>") is free.
            let lower = model.to_lowercase();
            for (family, p) in [
                ("opus", ModelPricing { input: 5.00, output: 25.00 }),
                ("sonnet", ModelPricing { input: 3.00, output: 15.00 }),
                ("haiku", ModelPricing { input: 1.00, output: 5.00 }),
                ("fable", ModelPricing { input: 10.00, output: 50.00 }),
            ] {
                if lower.contains(family) {
                    return p;
                }
            }
            ModelPricing { input: 0.0, output: 0.0 }
        }
    }
}
pub const CACHE_WRITE_5M_MULTIPLIER: f64 = 1.25;
pub const CACHE_WRITE_1H_MULTIPLIER: f64 = 2.0;
pub const CACHE_READ_MULTIPLIER: f64 = 0.1;

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TurnUsage {
    pub id: String,
    pub session_path: String,
    pub model: String,
    pub input_tokens: i64,
    pub output_tokens: i64,
    pub cache_write_5m: i64,
    pub cache_write_1h: i64,
    pub cache_read: i64,
    pub timestamp: DateTime<Utc>,
}

impl TurnUsage {
    pub fn pricing(&self) -> ModelPricing {
        pricing_for(&self.model)
    }

    pub fn weighted_cost(&self) -> f64 {
        let p = self.pricing();
        let i = self.input_tokens as f64 * p.input;
        let o = self.output_tokens as f64 * p.output;
        let w5 = self.cache_write_5m as f64 * p.input * CACHE_WRITE_5M_MULTIPLIER;
        let w1 = self.cache_write_1h as f64 * p.input * CACHE_WRITE_1H_MULTIPLIER;
        let r = self.cache_read as f64 * p.input * CACHE_READ_MULTIPLIER;
        (i + o + w5 + w1 + r) / 1_000_000.0
    }

    pub fn fresh_tokens(&self) -> i64 {
        self.input_tokens + self.cache_write_5m + self.cache_write_1h
    }
}

fn int_field(obj: &Value, key: &str) -> i64 {
    obj.get(key).and_then(Value::as_i64).unwrap_or(0)
}

/// Parses one JSONL transcript line into a TurnUsage, if it's an assistant
/// message carrying a `usage` block.
pub fn parse_turn_usage(line: &str, session_path: &str) -> Option<TurnUsage> {
    // Cheap test first: only assistant lines with a usage block can be a turn.
    if !line.contains("\"usage\"") || !line.contains("\"assistant\"") {
        return None;
    }
    let obj: Value = serde_json::from_str(line).ok()?;
    if obj.get("type")?.as_str()? != "assistant" {
        return None;
    }
    let message = obj.get("message")?;
    let usage = message.get("usage").filter(|v| v.is_object())?;
    let id = message.get("id")?.as_str()?.to_string();
    let model = message.get("model")?.as_str()?.to_string();

    let input_tokens = int_field(usage, "input_tokens");
    let output_tokens = int_field(usage, "output_tokens");
    let cache_read = int_field(usage, "cache_read_input_tokens");
    let (cache_write_5m, cache_write_1h) = match usage.get("cache_creation").filter(|v| v.is_object()) {
        Some(creation) => (
            int_field(creation, "ephemeral_5m_input_tokens"),
            int_field(creation, "ephemeral_1h_input_tokens"),
        ),
        None => (int_field(usage, "cache_creation_input_tokens"), 0),
    };

    // Claude Code writes millisecond timestamps ("…T10:00:00.123Z"); accept
    // RFC 3339 with or without fractional seconds, falling back to now.
    let timestamp = obj
        .get("timestamp")
        .and_then(Value::as_str)
        .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
        .map(|d| d.with_timezone(&Utc))
        .unwrap_or_else(Utc::now);

    Some(TurnUsage {
        id,
        session_path: session_path.to_string(),
        model,
        input_tokens,
        output_tokens,
        cache_write_5m,
        cache_write_1h,
        cache_read,
        timestamp,
    })
}

/// % delta between two consecutive usage fetches, only within the same
/// 5-hour window (resets_at within 120 s) and only if percent didn't drop.
pub fn turn_percent_impact(
    previous_percent: Option<f64>,
    previous_resets_at: Option<DateTime<Utc>>,
    new_percent: f64,
    new_resets_at: Option<DateTime<Utc>>,
) -> Option<f64> {
    let same_window = match (previous_resets_at, new_resets_at) {
        (Some(a), Some(b)) => (a - b).num_milliseconds().abs() < 120_000,
        _ => false,
    };
    let previous = previous_percent?;
    if !same_window || new_percent < previous {
        return None;
    }
    Some(new_percent - previous)
}

/// Parses the API's timestamps, e.g. "2026-06-18T03:39:59.404516+00:00".
pub fn parse_usage_date(s: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(s).ok().map(|d| d.with_timezone(&Utc))
}

// MARK: - Per-session data

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionSummary {
    pub id: String,
    pub label: String,
    pub turn_count: i64,
    pub total_weighted_cost: f64,
    pub fresh_tokens: i64,
    pub cache_read_tokens: i64,
    pub first_timestamp: DateTime<Utc>,
    pub last_timestamp: DateTime<Utc>,
}

impl SessionSummary {
    pub fn cache_read_ratio(&self) -> f64 {
        let total = self.fresh_tokens + self.cache_read_tokens;
        if total <= 0 {
            return 0.0;
        }
        self.cache_read_tokens as f64 / total as f64
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum InsightTone {
    Info,
    Warning,
    Good,
}

#[derive(Clone, Debug, Serialize)]
pub struct Insight {
    pub id: String,
    pub icon: String,
    pub title: String,
    pub detail: String,
    pub tone: InsightTone,
}

impl Insight {
    fn new(icon: &str, title: String, detail: String, tone: InsightTone) -> Self {
        Insight { id: uuid::Uuid::new_v4().to_string(), icon: icon.into(), title, detail, tone }
    }
}

// MARK: - Label helpers

/// Turns a Claude Code project-directory name back into a readable path.
/// macOS: "-Users-labern-Desktop-Clean" → "~/Desktop/Clean".
/// Windows: "C--Users-labern-Desktop-Clean" → "~/Desktop/Clean",
///          "D--src-Labern-usage" → "D:/src/Labern/usage".
pub fn humanize_project_label(name: &str, home: &str) -> String {
    let bytes = name.as_bytes();
    let joined = if bytes.len() >= 3 && bytes[0].is_ascii_alphabetic() && &name[1..3] == "--" {
        let rest: Vec<&str> = name[3..].split('-').filter(|s| !s.is_empty()).collect();
        format!("{}:/{}", &name[..1].to_ascii_uppercase(), rest.join("/"))
    } else {
        let trimmed = name.strip_prefix('-').unwrap_or(name);
        let parts: Vec<&str> = trimmed.split('-').filter(|s| !s.is_empty()).collect();
        format!("/{}", parts.join("/"))
    };
    let home_norm = home.replace('\\', "/");
    let home_norm = home_norm.trim_end_matches('/');
    if !home_norm.is_empty() && joined.to_lowercase().starts_with(&home_norm.to_lowercase()) {
        return format!("~{}", &joined[home_norm.len()..]);
    }
    joined
}

// MARK: - Pure insight generation

/// Linear projection of when the current 5-hour session hits 100%.
/// None once you're on track to reach the reset without running out.
pub fn session_run_out_estimate(
    percent: Option<f64>,
    resets_at: Option<DateTime<Utc>>,
    now: DateTime<Utc>,
) -> Option<DateTime<Utc>> {
    session_run_out_estimate_capped(percent, resets_at, now, true)
}

/// `cap_at_reset`: None when the projection lands after the session resets.
/// Pass false to get the projected time regardless (the popover's burn line).
pub fn session_run_out_estimate_capped(
    percent: Option<f64>,
    resets_at: Option<DateTime<Utc>>,
    now: DateTime<Utc>,
    cap_at_reset: bool,
) -> Option<DateTime<Utc>> {
    let percent = percent.filter(|p| *p > 0.0)?;
    let resets_at = resets_at?;
    let session_start = resets_at - Duration::hours(5);
    let elapsed = (now - session_start).num_milliseconds() as f64 / 1000.0;
    if elapsed <= 1.0 {
        return None;
    }
    let remaining = 100.0 - percent;
    if remaining <= 0.0 {
        return Some(now);
    }
    let rate_per_second = percent / elapsed;
    if rate_per_second <= 0.0 {
        return None;
    }
    let projected = now + Duration::milliseconds((remaining / rate_per_second * 1000.0) as i64);
    if cap_at_reset && projected >= resets_at {
        return None;
    }
    Some(projected)
}

// MARK: - Formatting for the popover (ParadoxPopover.swift / App.swift)

/// "claude-fable-5-2" → "Fable 5.2". Date stamps on the end are dropped.
pub fn pretty_model_name(raw: &str) -> String {
    let stripped = raw.replace("claude-", "");
    let is_num = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_digit());
    let parts: Vec<&str> = stripped.split('-').filter(|p| !p.is_empty()).filter(|p| !(p.len() >= 8 && is_num(p))).collect();
    let mut words: Vec<String> = parts
        .iter()
        .filter(|p| !is_num(p))
        .map(|p| {
            let mut c = p.chars();
            match c.next() {
                Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
                None => String::new(),
            }
        })
        .collect();
    let numbers: Vec<&str> = parts.iter().copied().filter(|p| is_num(p)).collect();
    if !numbers.is_empty() {
        words.push(numbers.join("."));
    }
    words.join(" ")
}

pub fn relative_time(date: DateTime<Utc>, now: DateTime<Utc>) -> String {
    let seconds = (now - date).num_seconds();
    if seconds < 5 {
        return "just now".into();
    }
    if seconds < 60 {
        return format!("{seconds}s ago");
    }
    let minutes = seconds / 60;
    if minutes < 60 {
        return if minutes == 1 { "1 min ago".into() } else { format!("{minutes} min ago") };
    }
    let hours = minutes / 60;
    if hours < 24 {
        return if hours == 1 { "1 hr ago".into() } else { format!("{hours} hr ago") };
    }
    let days = hours / 24;
    if days == 1 { "1 day ago".into() } else { format!("{days} days ago") }
}

pub fn duration_until(date: DateTime<Utc>, now: DateTime<Utc>) -> String {
    let secs = (date - now).num_milliseconds() as f64 / 1000.0;
    if secs <= 0.0 {
        return "now".into();
    }
    let mins = (secs / 60.0) as i64;
    if mins < 1 {
        return "<1 min".into();
    }
    if mins < 60 {
        return format!("{mins} min");
    }
    let (hrs, rem) = (mins / 60, mins % 60);
    if rem == 0 { format!("{hrs}h") } else { format!("{hrs}h {rem}m") }
}

fn is_today(d: DateTime<Utc>, now: DateTime<Utc>) -> bool {
    d.with_timezone(&Local).date_naive() == now.with_timezone(&Local).date_naive()
}

/// "21:40" today; "Wed 11:50" on another day, so a time past midnight can't read as tonight.
pub fn burn_time_text(d: DateTime<Utc>, now: DateTime<Utc>) -> String {
    if is_today(d, now) {
        short_time(d)
    } else {
        format!("{} {}", d.with_timezone(&Local).format("%a"), short_time(d))
    }
}

/// What a turn cost, as a share of the plan. The newest turn uses the live figure.
pub fn turn_impact_text(turn: &TurnUsage, calibration_factor: Option<f64>, is_latest: bool, latest_impact: Option<f64>) -> Option<String> {
    let value = match (is_latest, latest_impact) {
        (true, Some(live)) => Some(live),
        _ => match calibration_factor {
            Some(f) if f > 0.0 && turn.weighted_cost() > 0.0 => Some(turn.weighted_cost() * f),
            _ => None,
        },
    }?;
    Some(if value < 0.005 { "<0.01%".into() } else { format!("+{:.2}%", value) })
}

// MARK: - Usage-limit events in Claude Code transcripts (LimitEvents.swift)

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub enum LimitKind {
    WrapUp,
    Reached,
    Release,
}

#[derive(Clone, Debug, PartialEq)]
pub struct LimitEvent {
    pub kind: LimitKind,
    pub timestamp: DateTime<Utc>,
    pub resets_at: Option<DateTime<Utc>>,
    pub limit_type: Option<String>,
}

pub fn parse_limit_event(line: &str) -> Option<LimitEvent> {
    // Cheap test first: the launch scan reads hundreds of MB of history.
    if !line.contains("usageLimitNote") && !line.contains("usage_limit_reached") {
        return None;
    }
    let obj: Value = serde_json::from_str(line).ok()?;
    let timestamp = obj.get("timestamp").and_then(Value::as_str).and_then(parse_usage_date).unwrap_or_else(Utc::now);
    match obj.get("usageLimitNote").and_then(Value::as_str) {
        Some("release") => return Some(LimitEvent { kind: LimitKind::Release, timestamp, resets_at: None, limit_type: None }),
        Some("wrap_up") => return Some(LimitEvent { kind: LimitKind::WrapUp, timestamp, resets_at: None, limit_type: None }),
        _ => {}
    }
    if obj.get("apiError").and_then(Value::as_str) == Some("usage_limit_reached") {
        let quota = obj
            .get("quotaLimits")
            .filter(|v| v.is_object())
            .or_else(|| obj.get("apiErrorParams").and_then(|p| p.get("rate_limit_info")).filter(|v| v.is_object()));
        let resets_at = quota
            .and_then(|q| q.get("resetsAt"))
            .and_then(Value::as_f64)
            .and_then(|s| DateTime::from_timestamp_millis((s * 1000.0) as i64));
        let limit_type = quota.and_then(|q| q.get("rateLimitType")).and_then(Value::as_str).map(str::to_string);
        return Some(LimitEvent { kind: LimitKind::Reached, timestamp, resets_at, limit_type });
    }
    None
}

/// "five_hour" → "session", "seven_day" → "weekly"; anything new reads as-is.
pub fn limit_type_name(raw: Option<&str>) -> String {
    match raw {
        Some("five_hour") | None => "session".into(),
        Some("seven_day") => "weekly".into(),
        Some(other) => other.replace('_', " "),
    }
}

// MARK: - Limit resets and usage credits (ResetsCredits.swift)

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ResetKind {
    Full,
    Model,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ResetGroup {
    pub kind: ResetKind,
    pub count: i64,
    /// The soonest a reset in this group expires.
    pub ends_at: Option<DateTime<Utc>>,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct LimitResets {
    pub groups: Vec<ResetGroup>,
}

impl LimitResets {
    pub fn total(&self) -> i64 {
        self.groups.iter().map(|g| g.count).sum()
    }
}

/// None when the response has no resets block at all; a value with total 0 when none are left.
pub fn parse_limit_resets(json: &Value, now: DateTime<Utc>) -> Option<LimitResets> {
    let ce = json.get("cedar_ember")?.as_object()?;
    let grants = ce.get("grants").and_then(Value::as_array).cloned().unwrap_or_default();
    let (mut full, mut model): ((i64, Vec<DateTime<Utc>>), (i64, Vec<DateTime<Utc>>)) = ((0, vec![]), (0, vec![]));
    for g in &grants {
        let left = g.get("resets_left").and_then(Value::as_f64).unwrap_or(0.0) as i64;
        if left <= 0 || g.get("paused").and_then(Value::as_bool) == Some(true) {
            continue;
        }
        let ends = g.get("ends_at").and_then(Value::as_str).and_then(parse_usage_date);
        if let Some(e) = ends {
            if e <= now {
                continue;
            }
        }
        // A full reset clears the weekly limit; a model reset gives back only what that model used.
        let clears: Vec<&str> = g.get("clears").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).collect()).unwrap_or_default();
        let is_full = clears.contains(&"seven_day") && g.get("gives_back_weekly").and_then(Value::as_bool) != Some(true);
        let bucket = if is_full { &mut full } else { &mut model };
        bucket.0 += left;
        if let Some(e) = ends {
            bucket.1.push(e);
        }
    }
    let mut groups = vec![];
    if full.0 > 0 {
        groups.push(ResetGroup { kind: ResetKind::Full, count: full.0, ends_at: full.1.iter().min().copied() });
    }
    if model.0 > 0 {
        groups.push(ResetGroup { kind: ResetKind::Model, count: model.0, ends_at: model.1.iter().min().copied() });
    }
    Some(LimitResets { groups })
}

/// "1 full reset, until 10 Dec · 2 Fable resets, until 9 Mar" (the hover on Reset Tokens).
pub fn resets_description(r: &LimitResets, top_model: Option<&str>) -> String {
    r.groups
        .iter()
        .map(|g| {
            let what = match g.kind {
                ResetKind::Full => "full reset".to_string(),
                ResetKind::Model => format!("{} reset", top_model.unwrap_or("model")),
            };
            let until = g.ends_at.map(|e| format!(", until {}", e.with_timezone(&Local).format("%-d %b"))).unwrap_or_default();
            format!("{} {}{}{}", g.count, what, if g.count == 1 { "" } else { "s" }, until)
        })
        .collect::<Vec<_>>()
        .join(" · ")
}

#[derive(Clone, Debug, PartialEq)]
pub struct UsageCredits {
    pub enabled: bool,
    pub currency: String,
    pub exponent: i32,
    pub used_minor: i64,
    pub limit_minor: i64,
    pub balance_minor: Option<i64>,
}

impl UsageCredits {
    pub fn remaining_minor(&self) -> i64 {
        (self.limit_minor - self.used_minor).max(0)
    }

    pub fn format(&self, minor: i64) -> String {
        let value = minor as f64 / 10f64.powi(self.exponent);
        let symbol = match self.currency.as_str() {
            "GBP" => "£",
            "EUR" => "€",
            "USD" => "$",
            _ => "",
        };
        let digits = if value == value.round() { 0 } else { self.exponent.max(0) as usize };
        let num = format!("{:.*}", digits, value);
        if symbol.is_empty() { format!("{num} {}", self.currency) } else { format!("{symbol}{num}") }
    }

    /// "£12/£50", "£8.50" (balance only), or "Off".
    pub fn summary(&self) -> String {
        if self.limit_minor > 0 {
            return format!("{}/{}", self.format(self.remaining_minor()), self.format(self.limit_minor));
        }
        if let Some(b) = self.balance_minor {
            return self.format(b);
        }
        if self.enabled { self.format(0) } else { "Off".into() }
    }
}

pub fn parse_usage_credits(json: &Value) -> Option<UsageCredits> {
    let spend = json.get("spend")?.as_object()?;
    let money = |v: Option<&Value>| -> Option<(i64, String, i32)> {
        let m = v?.as_object()?;
        let minor = m.get("amount_minor")?.as_f64()? as i64;
        Some((
            minor,
            m.get("currency").and_then(Value::as_str).unwrap_or("USD").to_string(),
            m.get("exponent").and_then(Value::as_i64).unwrap_or(2) as i32,
        ))
    };
    let used = money(spend.get("used"));
    let limit = money(spend.get("limit"));
    let balance = money(spend.get("balance").and_then(|b| b.get("money"))).or_else(|| money(spend.get("balance")));
    let reference = used.clone().or_else(|| limit.clone()).or_else(|| balance.clone());
    Some(UsageCredits {
        enabled: spend.get("enabled").and_then(Value::as_bool).unwrap_or(false),
        currency: reference.as_ref().map(|r| r.1.clone()).unwrap_or_else(|| "USD".into()),
        exponent: reference.as_ref().map(|r| r.2).unwrap_or(2),
        used_minor: used.map(|u| u.0).unwrap_or(0),
        limit_minor: limit.map(|l| l.0).unwrap_or(0),
        balance_minor: balance.map(|b| b.0),
    })
}

/// Whether the user's regional settings use a 24-hour clock (set at startup).
pub static USE_24H: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(true);

/// Short local time, like Swift's `.formatted(date: .omitted, time: .shortened)`:
/// follows the system's 12/24-hour preference.
pub fn short_time(d: DateTime<Utc>) -> String {
    let local = d.with_timezone(&Local);
    if USE_24H.load(std::sync::atomic::Ordering::Relaxed) {
        local.format("%H:%M").to_string()
    } else {
        local.format("%-I:%M %p").to_string().to_lowercase()
    }
}

pub fn generate_insights(
    sessions: &[SessionSummary],
    weekly_percent: Option<f64>,
    session_percent: Option<f64>,
    session_resets_at: Option<DateTime<Utc>>,
    now: DateTime<Utc>,
) -> Vec<Insight> {
    let mut result = Vec::new();

    if let Some(run_out) = session_run_out_estimate(session_percent, session_resets_at, now) {
        result.push(Insight::new(
            "⏳",
            "Predicted end of session".into(),
            format!("Based on current usage, you will run out at {}.", short_time(run_out)),
            InsightTone::Warning,
        ));
    }

    if sessions.is_empty() {
        return result;
    }

    let recent: Vec<&SessionSummary> = sessions.iter().take(10).collect();
    let avg_turns = recent.iter().map(|s| s.turn_count).sum::<i64>() as f64 / recent.len() as f64;

    // 1. Busiest conversation (Swift's max(by:) returns the LAST max on ties)
    let busiest = recent.iter().copied().reduce(|a, b| if b.turn_count >= a.turn_count { b } else { a });
    if let Some(b) = busiest {
        if b.turn_count as f64 > avg_turns * 1.6 && b.turn_count > 8 {
            result.push(Insight::new(
                "💬",
                format!("{} is running long", b.label),
                format!(
                    "{} turns vs an average of {} across your last {} sessions. Long-running conversations accumulate context that gets re-sent every turn — consider starting a fresh session for the next unrelated task.",
                    b.turn_count, avg_turns as i64, recent.len()
                ),
                InsightTone::Warning,
            ));
        }
    }

    // 2. Cost concentration
    let total_recent_cost: f64 = recent.iter().map(|s| s.total_weighted_cost).sum();
    let costliest = recent
        .iter()
        .copied()
        .reduce(|a, b| if b.total_weighted_cost >= a.total_weighted_cost { b } else { a });
    if let Some(c) = costliest {
        if total_recent_cost > 0.0 {
            let share = c.total_weighted_cost / total_recent_cost;
            if share > 0.35 {
                result.push(Insight::new(
                    "📊",
                    format!("{} dominates recent usage", c.label),
                    format!(
                        "It accounts for ~{}% of your tracked activity across the last {} sessions.",
                        (share * 100.0) as i64,
                        recent.len()
                    ),
                    InsightTone::Info,
                ));
            }
        }
    }

    // 3. Cache inefficiency (Swift's min(by:) returns the FIRST min on ties)
    let worst = recent
        .iter()
        .copied()
        .filter(|s| s.turn_count >= 5)
        .reduce(|a, b| if b.cache_read_ratio() < a.cache_read_ratio() { b } else { a });
    if let Some(w) = worst {
        if w.cache_read_ratio() < 0.25 {
            result.push(Insight::new(
                "♻️",
                format!("Low cache reuse in {}", w.label),
                format!(
                    "Only ~{}% of its tokens were served from cache. Big gaps between turns, or editing very early context, can force expensive cache rewrites — keep related work close together in time when you can.",
                    (w.cache_read_ratio() * 100.0) as i64
                ),
                InsightTone::Warning,
            ));
        }
    }

    // 4. Real weekly usage
    if let Some(weekly) = weekly_percent.filter(|w| *w > 1.0) {
        result.push(Insight::new(
            "📈",
            format!("Weekly usage: {:.0}%", weekly),
            "Real number from your account's 7-day window — not estimated from local activity.".into(),
            if weekly > 75.0 { InsightTone::Warning } else { InsightTone::Info },
        ));
    }

    // 5. Trend: cost-per-turn rising
    if sessions.len() >= 6 {
        let per_turn = |s: &SessionSummary| s.total_weighted_cost / (s.turn_count.max(1) as f64);
        let recent_half: Vec<&SessionSummary> = sessions.iter().take(3).collect();
        let prior_half: Vec<&SessionSummary> = sessions.iter().skip(3).take(3).collect();
        let recent_avg = recent_half.iter().map(|s| per_turn(s)).sum::<f64>() / recent_half.len() as f64;
        let prior_avg = prior_half.iter().map(|s| per_turn(s)).sum::<f64>() / prior_half.len() as f64;
        if prior_avg > 0.0 && recent_avg > prior_avg * 1.3 {
            let pct_up = (((recent_avg / prior_avg) - 1.0) * 100.0) as i64;
            result.push(Insight::new(
                "⚠️",
                "Turns are getting more expensive".into(),
                format!(
                    "Average cost per turn is up ~{}% over your last 3 sessions vs the 3 before that — often a sign of context bloat. Consider trimming unused files from context or starting fresh.",
                    pct_up
                ),
                InsightTone::Warning,
            ));
        }
    }

    if result.is_empty() {
        result.push(Insight::new(
            "✅",
            "Nothing unusual".into(),
            "Your recent sessions look evenly balanced — no single conversation or pattern is driving disproportionate usage.".into(),
            InsightTone::Good,
        ));
    }
    result
}

// MARK: - Window placement geometry

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}
impl Rect {
    pub fn min_x(&self) -> f64 { self.x }
    pub fn max_x(&self) -> f64 { self.x + self.width }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum WindowSide {
    Left,
    #[allow(dead_code)]
    Right,
}

/// x-coordinate for an auxiliary window beside the anchor, clamped on-screen.
pub fn target_window_x(window_width: f64, anchor: Rect, side: WindowSide, screen: Rect) -> f64 {
    let gap = 14.0;
    let x = match side {
        WindowSide::Left => anchor.min_x() - window_width - gap,
        WindowSide::Right => anchor.max_x() + gap,
    };
    x.max(screen.min_x()).min(screen.max_x() - window_width)
}

// MARK: - Tests (port of Tests/UsageTests/UsageTests.swift)

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{Datelike, TimeZone};

    // parseTurnUsage
    #[test]
    fn well_formed_line_returns_turn_usage() {
        let line = r#"{"type":"assistant","timestamp":"2026-06-18T10:00:00Z","message":{"id":"msg_abc","model":"claude-sonnet-4-6","usage":{"input_tokens":100,"output_tokens":50,"cache_read_input_tokens":20,"cache_creation_input_tokens":0}}}"#;
        let r = parse_turn_usage(line, "/some/path.jsonl").unwrap();
        assert_eq!(r.id, "msg_abc");
        assert_eq!(r.model, "claude-sonnet-4-6");
        assert_eq!(r.input_tokens, 100);
        assert_eq!(r.output_tokens, 50);
        assert_eq!(r.cache_read, 20);
        assert_eq!(r.cache_write_5m, 0);
        assert_eq!(r.session_path, "/some/path.jsonl");
    }
    #[test]
    fn non_assistant_type_returns_none() {
        let line = r#"{"type":"user","message":{"id":"msg_xyz","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0}}}"#;
        assert!(parse_turn_usage(line, "").is_none());
    }
    #[test]
    fn malformed_json_returns_none() {
        assert!(parse_turn_usage("not json at all", "").is_none());
        assert!(parse_turn_usage("", "").is_none());
        assert!(parse_turn_usage("{", "").is_none());
    }
    #[test]
    fn missing_usage_block_returns_none() {
        let line = r#"{"type":"assistant","message":{"id":"msg_abc","model":"claude-sonnet-4-6"}}"#;
        assert!(parse_turn_usage(line, "").is_none());
    }
    #[test]
    fn nested_cache_creation_shape() {
        let line = r#"{"type":"assistant","message":{"id":"msg_new","model":"claude-haiku-4-5","usage":{"input_tokens":200,"output_tokens":80,"cache_read_input_tokens":0,"cache_creation":{"ephemeral_5m_input_tokens":500,"ephemeral_1h_input_tokens":300}}}}"#;
        let r = parse_turn_usage(line, "").unwrap();
        assert_eq!(r.cache_write_5m, 500);
        assert_eq!(r.cache_write_1h, 300);
    }
    #[test]
    fn legacy_flat_cache_creation_shape() {
        let line = r#"{"type":"assistant","message":{"id":"msg_old","model":"claude-opus-4-8","usage":{"input_tokens":300,"output_tokens":120,"cache_read_input_tokens":0,"cache_creation_input_tokens":400}}}"#;
        let r = parse_turn_usage(line, "").unwrap();
        assert_eq!(r.cache_write_5m, 400);
        assert_eq!(r.cache_write_1h, 0);
    }
    #[test]
    fn missing_timestamp_falls_back_to_now() {
        let before = Utc::now();
        let line = r#"{"type":"assistant","message":{"id":"msg_no_ts","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0}}}"#;
        let r = parse_turn_usage(line, "").unwrap();
        let after = Utc::now();
        assert!(r.timestamp >= before - Duration::seconds(1));
        assert!(r.timestamp <= after + Duration::seconds(1));
    }
    #[test]
    fn millisecond_timestamp_is_parsed() {
        let line = r#"{"type":"assistant","timestamp":"2026-06-18T10:00:00.123Z","message":{"id":"m","model":"claude-sonnet-4-6","usage":{"input_tokens":1}}}"#;
        let r = parse_turn_usage(line, "").unwrap();
        assert_eq!(r.timestamp, Utc.with_ymd_and_hms(2026, 6, 18, 10, 0, 0).unwrap() + Duration::milliseconds(123));
    }

    // weightedCost / freshTokens
    fn make_turn(model: &str, input: i64, output: i64, w5: i64, w1: i64, cr: i64) -> TurnUsage {
        TurnUsage {
            id: "x".into(), session_path: "".into(), model: model.into(),
            input_tokens: input, output_tokens: output, cache_write_5m: w5,
            cache_write_1h: w1, cache_read: cr, timestamp: Utc::now(),
        }
    }
    #[test]
    fn weighted_cost_sonnet_known_values() {
        assert!((make_turn("claude-sonnet-4-6", 1_000_000, 1_000_000, 0, 0, 0).weighted_cost() - 18.0).abs() < 0.001);
    }
    #[test]
    fn weighted_cost_unknown_model_is_zero() {
        assert_eq!(make_turn("claude-unknown-99", 1_000_000, 1_000_000, 0, 0, 0).weighted_cost(), 0.0);
    }
    #[test]
    fn weighted_cost_cache_read_is_charged() {
        assert!((make_turn("claude-sonnet-4-6", 0, 0, 0, 0, 1_000_000).weighted_cost() - 0.3).abs() < 0.001);
    }
    #[test]
    fn fresh_tokens_includes_input_and_both_cache_writes() {
        assert_eq!(make_turn("claude-sonnet-4-6", 100, 50, 200, 300, 999).fresh_tokens(), 600);
    }
    #[test]
    fn fresh_tokens_excludes_cache_read() {
        assert_eq!(make_turn("claude-sonnet-4-6", 0, 0, 0, 0, 1000).fresh_tokens(), 0);
    }

    // turnPercentImpact
    fn base() -> DateTime<Utc> { Utc.with_ymd_and_hms(2026, 5, 9, 0, 0, 0).unwrap() }
    #[test]
    fn same_window_percent_increased_returns_delta() {
        let r = turn_percent_impact(Some(50.0), Some(base()), 51.5, Some(base() + Duration::seconds(2))).unwrap();
        assert!((r - 1.5).abs() < 0.0001);
    }
    #[test]
    fn different_window_large_jump_returns_none() {
        assert!(turn_percent_impact(Some(80.0), Some(base()), 5.0, Some(base() + Duration::hours(5))).is_none());
    }
    #[test]
    fn percent_decreased_same_window_returns_none() {
        assert!(turn_percent_impact(Some(60.0), Some(base()), 59.0, Some(base() + Duration::seconds(1))).is_none());
    }
    #[test]
    fn no_previous_percent_returns_none() {
        assert!(turn_percent_impact(None, Some(base()), 10.0, Some(base())).is_none());
    }
    #[test]
    fn both_resets_nil_returns_none() {
        assert!(turn_percent_impact(Some(20.0), None, 21.0, None).is_none());
    }
    #[test]
    fn exact_same_percent_returns_zero() {
        assert!((turn_percent_impact(Some(30.0), Some(base()), 30.0, Some(base())).unwrap()).abs() < 0.0001);
    }

    // parseUsageDate
    #[test]
    fn microsecond_precision_parses() {
        let r = parse_usage_date("2026-06-18T03:39:59.404516+00:00").unwrap();
        assert_eq!((r.year(), r.month(), r.day()), (2026, 6, 18));
    }
    #[test]
    fn standard_iso8601_with_fractional_seconds_parses() {
        assert!(parse_usage_date("2026-06-18T12:00:00.000Z").is_some());
    }
    #[test]
    fn garbage_string_returns_none() {
        assert!(parse_usage_date("not a date").is_none());
        assert!(parse_usage_date("").is_none());
        assert!(parse_usage_date("2026-99-99").is_none());
    }

    // sessionRunOutEstimate
    #[test]
    fn run_out_nil_percent() {
        let now = Utc::now();
        assert!(session_run_out_estimate(None, Some(now + Duration::hours(1)), now).is_none());
    }
    #[test]
    fn run_out_zero_percent() {
        let now = Utc::now();
        assert!(session_run_out_estimate(Some(0.0), Some(now + Duration::hours(1)), now).is_none());
    }
    #[test]
    fn run_out_nil_resets_at() {
        assert!(session_run_out_estimate(Some(50.0), None, Utc::now()).is_none());
    }
    #[test]
    fn run_out_pace_outlasts_reset() {
        let now = Utc::now();
        assert!(session_run_out_estimate(Some(1.0), Some(now + Duration::hours(1)), now).is_none());
    }
    #[test]
    fn run_out_pace_runs_out_before_reset() {
        let now = Utc::now();
        let resets = now + Duration::hours(1);
        let r = session_run_out_estimate(Some(95.0), Some(resets), now).unwrap();
        assert!(r < resets && r > now);
    }

    // generateInsights
    fn make_session(label: &str, turns: i64, cost: f64, fresh: i64, cache_read: i64, days_ago: f64) -> SessionSummary {
        let last = Utc::now() - Duration::milliseconds((days_ago * 86_400_000.0) as i64);
        SessionSummary {
            id: label.into(), label: label.into(), turn_count: turns, total_weighted_cost: cost,
            fresh_tokens: fresh, cache_read_tokens: cache_read,
            first_timestamp: last - Duration::hours(1), last_timestamp: last,
        }
    }
    fn insights(s: &[SessionSummary], weekly: Option<f64>) -> Vec<Insight> {
        generate_insights(s, weekly, None, None, Utc::now())
    }
    #[test]
    fn nothing_unusual_returns_good_fallback() {
        let s: Vec<_> = (0..5).map(|i| make_session(&format!("proj{i}"), 5, 0.01, 1000, 3000, i as f64)).collect();
        let r = insights(&s, None);
        assert_eq!(r.len(), 1);
        assert_eq!(r[0].tone, InsightTone::Good);
    }
    #[test]
    fn busiest_conversation_fires() {
        let mut s = vec![make_session("heavy", 50, 0.05, 5000, 1000, 0.0)];
        s.extend((0..9).map(|i| make_session(&format!("light{i}"), 5, 0.01, 500, 500, (i + 1) as f64)));
        assert!(insights(&s, None).iter().any(|i| i.icon == "💬"));
    }
    #[test]
    fn cost_concentration_fires() {
        let s = vec![
            make_session("expensive", 5, 1.0, 1000, 1000, 0.0),
            make_session("cheap", 5, 0.01, 100, 100, 1.0),
        ];
        assert!(insights(&s, None).iter().any(|i| i.icon == "📊"));
    }
    #[test]
    fn low_cache_reuse_fires() {
        let s = vec![make_session("proj", 10, 0.1, 10000, 100, 0.0)];
        assert!(insights(&s, None).iter().any(|i| i.icon == "♻️"));
    }
    #[test]
    fn rising_cost_per_turn_fires() {
        let mut s: Vec<_> = (0..3).map(|i| make_session(&format!("r{i}"), 5, 1.0, 1000, 1000, i as f64)).collect();
        s.extend((0..3).map(|i| make_session(&format!("p{i}"), 5, 0.1, 100, 100, (i + 3) as f64)));
        assert!(insights(&s, None).iter().any(|i| i.icon == "⚠️"));
    }
    #[test]
    fn weekly_percent_appears() {
        let s = vec![make_session("proj", 5, 0.01, 1000, 3000, 0.0)];
        assert!(insights(&s, Some(42.0)).iter().any(|i| i.icon == "📈"));
    }
    #[test]
    fn weekly_percent_is_warning_above_75() {
        let s = vec![make_session("proj", 5, 0.01, 1000, 3000, 0.0)];
        let r = insights(&s, Some(80.0));
        assert_eq!(r.iter().find(|i| i.icon == "📈").unwrap().tone, InsightTone::Warning);
    }

    // humanizeProjectLabel
    #[test]
    fn windows_home_directory_collapses_to_tilde() {
        let r = humanize_project_label("C--Users-labern-Desktop-Clean", r"C:\Users\labern");
        assert_eq!(r, "~/Desktop/Clean");
    }
    #[test]
    fn windows_other_drive_keeps_drive() {
        assert_eq!(humanize_project_label("D--src-Labern-usage", r"C:\Users\labern"), "D:/src/Labern/usage");
    }
    #[test]
    fn mac_home_directory_collapses_to_tilde() {
        let r = humanize_project_label("-Users-labern-Desktop-Clean", "/Users/labern");
        assert!(r.starts_with("~/") && r.contains("Desktop/Clean"), "{r}");
    }
    #[test]
    fn non_home_path_expands_to_slash() {
        assert_eq!(humanize_project_label("-tmp-myproject", "/Users/labern"), "/tmp/myproject");
    }

    // targetWindowX
    const ANCHOR: Rect = Rect { x: 1200.0, y: 800.0, width: 400.0, height: 600.0 };
    const SCREEN: Rect = Rect { x: 0.0, y: 0.0, width: 1800.0, height: 1200.0 };
    #[test]
    fn left_side_places_window_left_of_anchor() {
        assert!((target_window_x(300.0, ANCHOR, WindowSide::Left, SCREEN) - 886.0).abs() < 0.5);
    }
    #[test]
    fn right_side_places_window_right_of_anchor() {
        let wide = Rect { width: 3000.0, ..SCREEN };
        assert!((target_window_x(300.0, ANCHOR, WindowSide::Right, wide) - 1614.0).abs() < 0.5);
    }
    #[test]
    fn clamps_to_screen_right() {
        assert!((target_window_x(500.0, ANCHOR, WindowSide::Right, SCREEN) - 1300.0).abs() < 0.5);
    }
    #[test]
    fn clamps_to_screen_left() {
        let left = Rect { x: 50.0, y: 800.0, width: 100.0, height: 200.0 };
        assert!(target_window_x(300.0, left, WindowSide::Left, SCREEN).abs() < 0.5);
    }
}

#[cfg(test)]
mod popover_tests {
    use super::*;
    use chrono::TimeZone;
    use serde_json::json;

    fn t(h: u32, m: u32, s: u32) -> DateTime<Utc> {
        Utc.with_ymd_and_hms(2026, 12, 10, h, m, s).unwrap()
    }

    #[test]
    fn model_names() {
        assert_eq!(pretty_model_name("claude-fable-5-2"), "Fable 5.2");
        assert_eq!(pretty_model_name("claude-opus-4-8-20260101"), "Opus 4.8");
        assert_eq!(pretty_model_name("claude-sonnet-5-5"), "Sonnet 5.5");
    }
    #[test]
    fn family_pricing_fallback() {
        let p = pricing_for("claude-opus-9-9");
        assert_eq!((p.input, p.output), (5.0, 25.0));
        assert_eq!(pricing_for("claude-haiku-7").output, 5.0);
    }
    #[test]
    fn relative_times() {
        let now = t(12, 0, 0);
        assert_eq!(relative_time(t(11, 59, 58), now), "just now");
        assert_eq!(relative_time(t(11, 59, 30), now), "30s ago");
        assert_eq!(relative_time(t(11, 59, 0), now), "1 min ago");
        assert_eq!(relative_time(t(11, 15, 0), now), "45 min ago");
        assert_eq!(relative_time(t(9, 0, 0), now), "3 hr ago");
    }
    #[test]
    fn durations() {
        let now = t(12, 0, 0);
        assert_eq!(duration_until(t(11, 0, 0), now), "now");
        assert_eq!(duration_until(t(12, 0, 30), now), "<1 min");
        assert_eq!(duration_until(t(12, 42, 0), now), "42 min");
        assert_eq!(duration_until(t(15, 0, 0), now), "3h");
        assert_eq!(duration_until(t(14, 5, 0), now), "2h 5m");
    }
    #[test]
    fn impact_text() {
        let turn = TurnUsage {
            id: "a".into(), session_path: String::new(), model: "claude-sonnet-4-6".into(),
            input_tokens: 1_000_000, output_tokens: 0, cache_write_5m: 0, cache_write_1h: 0, cache_read: 0,
            timestamp: t(12, 0, 0),
        };
        assert_eq!(turn_impact_text(&turn, Some(0.1), false, None).as_deref(), Some("+0.30%"));
        assert_eq!(turn_impact_text(&turn, Some(0.1), true, Some(0.41)).as_deref(), Some("+0.41%"));
        assert_eq!(turn_impact_text(&turn, Some(0.0001), false, None).as_deref(), Some("<0.01%"));
        assert_eq!(turn_impact_text(&turn, None, false, None), None);
    }
    #[test]
    fn limit_events() {
        let reached = r#"{"timestamp":"2026-12-10T12:00:00Z","apiError":"usage_limit_reached","quotaLimits":{"resetsAt":1796990400,"rateLimitType":"seven_day"}}"#;
        let e = parse_limit_event(reached).unwrap();
        assert_eq!(e.kind, LimitKind::Reached);
        assert_eq!(e.resets_at.unwrap().timestamp(), 1796990400);
        assert_eq!(limit_type_name(e.limit_type.as_deref()), "weekly");
        let wrap = r#"{"timestamp":"2026-12-10T12:00:00Z","usageLimitNote":"wrap_up"}"#;
        assert_eq!(parse_limit_event(wrap).unwrap().kind, LimitKind::WrapUp);
        assert!(parse_limit_event(r#"{"type":"assistant"}"#).is_none());
    }
    #[test]
    fn resets() {
        let now = t(12, 0, 0);
        let v = json!({"cedar_ember": {"grants": [
            {"resets_left": 1, "clears": ["seven_day"], "ends_at": "2026-12-20T00:00:00Z"},
            {"resets_left": 2, "clears": ["seven_day_fable"], "ends_at": "2027-03-09T00:00:00Z"},
            {"resets_left": 5, "clears": ["seven_day"], "paused": true},
            {"resets_left": 3, "clears": ["seven_day"], "ends_at": "2026-12-01T00:00:00Z"}
        ]}});
        let r = parse_limit_resets(&v, now).unwrap();
        assert_eq!(r.total(), 3);
        assert_eq!(r.groups[0].kind, ResetKind::Full);
        assert_eq!(resets_description(&r, Some("Fable")), "1 full reset, until 20 Dec · 2 Fable resets, until 9 Mar");
        assert!(parse_limit_resets(&json!({}), now).is_none());
    }
    #[test]
    fn credits() {
        let v = json!({"spend": {"enabled": true,
            "used": {"amount_minor": 3850, "currency": "GBP", "exponent": 2},
            "limit": {"amount_minor": 5000, "currency": "GBP", "exponent": 2}}});
        assert_eq!(parse_usage_credits(&v).unwrap().summary(), "£11.50/£50");
        let off = json!({"spend": {"enabled": false}});
        assert_eq!(parse_usage_credits(&off).unwrap().summary(), "Off");
    }
}
