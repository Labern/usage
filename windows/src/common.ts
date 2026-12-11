import "./devmock";
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";

export type MenuBarLook = "classic" | "classicTwoTone" | "compact" | "twoTone" | "ringOnly";
export type PieColour = "legacy" | "modern" | "gradient";
export type Separator = "chevron" | "dot" | "bar" | "diamond";

export interface Settings {
  theme: "paradox" | "legacy";
  layout: "full" | "minimalist" | "paradox" | "paradoxCentred";
  textScale: number;
  showModelUsage: boolean;
  showBurn: boolean;
  showResets: boolean;
  showCredits: boolean;
  pieColour: PieColour;
  menuBarLook: MenuBarLook;
  showPercent: boolean;
  showLastTurn: boolean;
  showNextSession: boolean;
  showPieIcon: boolean;
  useRing: boolean;
  separatorStyle: Separator;
  launchAtLogin: boolean;
  showOnTaskbar: boolean;
}

export interface Turn { id: string; model: string; ago: string; impact: string | null }
export interface LimitNotice { newSession: string | null; refillIn: string | null; wrapping: boolean; resets: number | null }

export interface Popover {
  percent: number;
  newSession: string | null;
  sessionIn: string | null;
  weekly: number | null;
  top: number | null;
  turns: Turn[];
  connectTitle: string | null;
  limit: LimitNotice | null;
  burnAt: string | null;
  burnIn: string | null;
  resets: number | null;
  resetsDetail: string | null;
  credits: string | null;
  noSession: boolean;
  variant: "classic" | "centred";
  textScale: number;
}

export interface Piece { text: string; weight: "system" | "regular" | "medium"; secondary: boolean }
export interface MenuBar { icon: "pie" | "ring" | "none"; iconPng: string | null; stripIconPng: string | null; pieces: Piece[]; text: string }

export interface Snapshot {
  popover: Popover;
  settings: Settings;
  menuBar: MenuBar;
  activePreset: MenuBarLook | null;
  percent: number;
  isConnected: boolean;
  isFetching: boolean;
  statusMessage: string;
  lightTaskbar: boolean;
  use24h: boolean;
}

// A page that fails says so in the app's log rather than showing nothing.
const report = (what: string) => invoke("js_error", { page: location.pathname, message: what }).catch(() => {});
window.addEventListener("error", (e) => report(`${e.message} @ ${e.filename}:${e.lineno}:${e.colno}`));
window.addEventListener("unhandledrejection", (e) => report(`rejection: ${e.reason instanceof Error ? e.reason.stack : JSON.stringify(e.reason)}`));

export const getState = () => invoke<Snapshot>("get_state");

/** Calls `render` now and on every change the app broadcasts. */
export async function onState(render: (s: Snapshot) => void) {
  await listen<Snapshot>("state", (e) => render(e.payload));
  render(await getState());
}

export const openLink = (url: string) => invoke("open_link", { url, chrome: false });

export const separatorGlyph: Record<Separator, string> = { chevron: "›", dot: "∙", bar: "│", diamond: "⋄" };

/** HTML-escapes text. */
export const esc = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

/** ★★★★★ × PARADOX™ at a width: the artwork's tight box is 1056 × 93.333. */
export function markHTML(width = 150): string {
  const k = width / 1056;
  return `<span class="mark-wrap" role="img" aria-label="★★★★★ × PARADOX™" style="width:${width}px;height:${93.333 * k}px">` +
    `<span class="mark" style="width:${width}px;height:${93.333 * k}px"></span>` +
    `<span class="mark-tm" style="left:${width + 5 * k}px;top:${8.4 * k}px;font-size:${20 * k}px">TM</span></span>`;
}

/** Small line icons standing in for the Mac's SF Symbols. */
export const icons = {
  bubble: (s: number) =>
    `<svg width="${s}" height="${s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"><path d="M2.5 3.5h11a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1H7l-3 2.5v-2.5H2.5a1 1 0 0 1-1-1v-6a1 1 0 0 1 1-1z"/></svg>`,
  book: (s: number) =>
    `<svg width="${s}" height="${s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"><path d="M8 4.2C6.6 3.2 4.6 2.8 1.8 3v9.4c2.8-.2 4.8.2 6.2 1.2 1.4-1 3.4-1.4 6.2-1.2V3C11.4 2.8 9.4 3.2 8 4.2zM8 4.2v9.4"/></svg>`,
  xmark: (s: number) =>
    `<svg width="${s}" height="${s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3.5 3.5l9 9M12.5 3.5l-9 9"/></svg>`,
  arrowUpRight: (s: number) =>
    `<svg width="${s}" height="${s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 11l6-6M6 5h5v5"/></svg>`,
};

/** Esc closes the window (the Mac's cancelOperation). */
export function escCloses() {
  window.addEventListener("keydown", (e) => {
    if (e.key === "Escape") invoke("close_window");
  });
}

/** No browser context menu or reload keys in an app window. */
export function appWindow() {
  window.addEventListener("contextmenu", (e) => {
    const t = e.target as HTMLElement;
    if (!t.closest("textarea, input, [contenteditable]")) e.preventDefault();
  });
  window.addEventListener("keydown", (e) => {
    if (e.key === "F5" || (e.ctrlKey && (e.key === "r" || e.key === "R" || e.key === "p"))) e.preventDefault();
  });
}
