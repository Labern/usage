//! Full transcript scans for Insights (per session) and Turn History (per
//! turn) — ports of InsightsAnalyzer.scanAllSessions and TurnHistoryAnalyzer.scan.

use crate::core::{humanize_project_label, parse_turn_usage, SessionSummary};
use chrono::{DateTime, Utc};
use serde::Serialize;
use std::collections::HashSet;
use std::path::{Path, PathBuf};

pub fn projects_dir() -> PathBuf {
    if let Ok(custom) = std::env::var("CLAUDE_CONFIG_DIR") {
        if !custom.is_empty() {
            return PathBuf::from(custom).join("projects");
        }
    }
    dirs::home_dir().unwrap_or_default().join(".claude").join("projects")
}

pub fn home_string() -> String {
    dirs::home_dir().map(|h| h.to_string_lossy().to_string()).unwrap_or_default()
}

fn project_dirs() -> Vec<PathBuf> {
    std::fs::read_dir(projects_dir())
        .map(|rd| rd.flatten().map(|e| e.path()).filter(|p| p.is_dir()).collect())
        .unwrap_or_default()
}

fn jsonl_files(dir: &Path) -> Vec<PathBuf> {
    std::fs::read_dir(dir)
        .map(|rd| {
            rd.flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().map(|x| x == "jsonl").unwrap_or(false))
                .collect()
        })
        .unwrap_or_default()
}

fn dir_label(dir: &Path, home: &str) -> String {
    humanize_project_label(&dir.file_name().unwrap_or_default().to_string_lossy(), home)
}

pub fn scan_all_sessions() -> Vec<SessionSummary> {
    let home = home_string();
    let mut summaries = Vec::new();
    for dir in project_dirs() {
        let label = dir_label(&dir, &home);
        for file in jsonl_files(&dir) {
            let Ok(content) = std::fs::read_to_string(&file) else { continue };
            let path = file.to_string_lossy().to_string();
            let (mut count, mut cost, mut fresh, mut cache) = (0i64, 0.0f64, 0i64, 0i64);
            let mut first: Option<DateTime<Utc>> = None;
            let mut last: Option<DateTime<Utc>> = None;
            let mut seen = HashSet::new();
            for line in content.split('\n') {
                let Some(turn) = parse_turn_usage(line, &path) else { continue };
                if !seen.insert(turn.id.clone()) {
                    continue;
                }
                count += 1;
                cost += turn.weighted_cost();
                fresh += turn.fresh_tokens();
                cache += turn.cache_read;
                first = Some(first.map_or(turn.timestamp, |f| f.min(turn.timestamp)));
                last = Some(last.map_or(turn.timestamp, |l| l.max(turn.timestamp)));
            }
            if count == 0 {
                continue;
            }
            summaries.push(SessionSummary {
                id: path,
                label: label.clone(),
                turn_count: count,
                total_weighted_cost: cost,
                fresh_tokens: fresh,
                cache_read_tokens: cache,
                first_timestamp: first.unwrap(),
                last_timestamp: last.unwrap(),
            });
        }
    }
    summaries.sort_by(|a, b| b.last_timestamp.cmp(&a.last_timestamp));
    summaries
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TurnHistoryEntry {
    pub id: String,
    pub timestamp: DateTime<Utc>,
    pub project_label: String,
    pub model: String,
    pub weighted_cost: f64,
    pub fresh_tokens: i64,
    pub cache_read_tokens: i64,
    pub output_tokens: i64,
}

pub fn scan_turn_history(hours: f64) -> Vec<TurnHistoryEntry> {
    let home = home_string();
    let cutoff = Utc::now() - chrono::Duration::milliseconds((hours * 3_600_000.0) as i64);
    let cutoff_sys: std::time::SystemTime = cutoff.into();
    let mut results = Vec::new();
    for dir in project_dirs() {
        let label = dir_label(&dir, &home);
        for file in jsonl_files(&dir) {
            // Quick skip: untouched since the cutoff → nothing in range.
            if let Ok(modified) = std::fs::metadata(&file).and_then(|m| m.modified()) {
                if modified < cutoff_sys {
                    continue;
                }
            }
            let Ok(content) = std::fs::read_to_string(&file) else { continue };
            let path = file.to_string_lossy().to_string();
            let mut seen = HashSet::new();
            for line in content.split('\n') {
                let Some(turn) = parse_turn_usage(line, &path) else { continue };
                if turn.timestamp < cutoff || !seen.insert(turn.id.clone()) {
                    continue;
                }
                results.push(TurnHistoryEntry {
                    id: turn.id.clone(),
                    timestamp: turn.timestamp,
                    project_label: label.clone(),
                    model: turn.model.clone(),
                    weighted_cost: turn.weighted_cost(),
                    fresh_tokens: turn.fresh_tokens(),
                    cache_read_tokens: turn.cache_read,
                    output_tokens: turn.output_tokens,
                });
            }
        }
    }
    results.sort_by(|a, b| b.timestamp.cmp(&a.timestamp));
    results
}
