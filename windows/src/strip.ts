// The menu bar item (MenuBarContent), drawn on the taskbar, just left of the
// tray icons. It shows what the user chose in Settings › Menu bar, in the
// first of these that fits the room between the taskbar's last button and
// the tray:
//
// - along a top or bottom taskbar: the whole line, as on the Mac; else the
//   same items on two lines, like the Windows clock; else the icon and the
//   percentage, which always show, whatever the room.
// - on a left or right taskbar (too narrow for a line): the icon over the
//   chosen items, one per line; else the icon over the percentage, always.
//
// Its tooltip always has the whole line.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { appWindow, esc, onState, separatorGlyph, type Piece, type Snapshot } from "./common";

appWindow();
const item = document.getElementById("item")!;
let icon: HTMLImageElement | null = null;
let vertical = false;
let room = 10_000;
/** The taskbar's height (its width on a side), logical px. */
let thickness = 48;
let last: Snapshot | null = null;
let lastSize = "";

const span = (p: Piece) => `<span class="w-${p.weight}${p.secondary ? " secondary" : ""}">${esc(p.text)}</span>`;

/** The user's line split into its items (percentage, last turn, next session…),
 *  each keeping its look, plus how the separator between them looks. */
function items(s: Snapshot): { segments: Piece[][]; sep: Piece } {
  const glyph = separatorGlyph[s.settings.separatorStyle];
  const between = `  ${glyph}  `;
  const segments: Piece[][] = [[]];
  let sep: Piece = { text: between, weight: "system", secondary: false };
  for (const p of s.menuBar.pieces) {
    if (p.text.trim() === glyph) {
      sep = { ...p, text: between };
      segments.push([]);
      continue;
    }
    p.text.split(between).forEach((part, i) => {
      if (i > 0) segments.push([]);
      if (part.trim()) segments[segments.length - 1].push({ ...p, text: part.trim() });
    });
  }
  return { segments: segments.filter((g) => g.length), sep };
}

const join = (segs: Piece[][], sep: Piece) => segs.map((g) => g.map(span).join("")).join(span(sep));

/** The percentage, from the line or, if the user hid it there, from the figures. */
function figure(s: Snapshot): string {
  return s.menuBar.text.match(/<?\d+%/)?.[0] ?? `${Math.round(s.percent)}%`;
}

/** The app's own shorter wordings for an item: 1 is the Two-tone look's
 *  ("New session 23:29"), 2 the Compact look's (values only: "23:29"). */
function shorten(text: string, level: number): string {
  if (level === 0) return text;
  if (level === 1) return text.replace(/^New session at /, "New session ");
  return text.replace(/^(New session at |Out until )/, "").replace(/ last turn$/, "");
}

const shortened = (segs: Piece[][], level: number) => segs.map((g) => g.map((p) => ({ ...p, text: shorten(p.text, level) })));

/** Each way to draw it, richest first, in tiers: the first tier with a form
 *  that fits wins, and within a tier the narrowest that fits. The last
 *  tier (icon and percentage) always shows. */
function forms(s: Snapshot): string[][] {
  const mb = s.menuBar;
  const img = mb.stripIconPng ? `<img class="${mb.icon}" src="${mb.stripIconPng}" alt="">` : "";
  const { segments, sep } = items(s);
  const minimum = [img + `<span class="w-medium figure">${esc(figure(s))}</span>`];
  if (vertical) {
    const lines = (segs: Piece[][]) => segs.map((g) => `<span class="line">${g.map(span).join("")}</span>`).join("");
    if (!segments.length) return [minimum];
    return [0, 1, 2].map((level) => [img + `<span class="lines">${lines(shortened(segments, level))}</span>`]).concat([minimum]);
  }
  const tiers = [[img + `<span>${mb.pieces.map(span).join("")}</span>`]];
  // Two lines, like the clock: the icon beside them, then the icon on the top
  // line, then shorter wordings, at every place the line can break.
  if (segments.length > 1 && thickness >= 30) {
    const line = (segs: Piece[][]) => `<span class="line">${join(segs, sep)}</span>`;
    const breaks = (segs: Piece[][], iconOnTop: boolean) => {
      const out: string[] = [];
      for (let k = 1; k < segs.length; k++) {
        out.push(iconOnTop
          ? `<span class="lines tight"><span class="line">${img}${join(segs.slice(0, k), sep)}</span>${line(segs.slice(k))}</span>`
          : img + `<span class="lines">${line(segs.slice(0, k))}${line(segs.slice(k))}</span>`);
      }
      return out;
    };
    tiers.push(breaks(segments, false));
    for (const level of [0, 1, 2]) tiers.push(breaks(shortened(segments, level), true));
  }
  tiers.push(minimum);
  return tiers;
}

function fits(): boolean {
  const r = item.getBoundingClientRect();
  if (vertical) {
    const lines = [...item.querySelectorAll<HTMLElement>(".line")];
    return r.height + 8 <= room && r.width <= thickness && lines.every((l) => l.scrollWidth <= l.clientWidth + 0.5);
  }
  return r.width + 2 <= room && r.height <= thickness;
}

function render(s: Snapshot) {
  last = s;
  document.body.classList.toggle("light", s.lightTaskbar);
  document.body.classList.toggle("vertical", vertical);
  document.body.style.setProperty("--thickness", `${thickness}px`);
  document.body.classList.toggle("thin", !vertical && thickness < 40);
  item.classList.remove("squeeze");
  const tiers = forms(s);
  let chosen = tiers[tiers.length - 1][0];
  for (const tier of tiers.slice(0, -1)) {
    let best = Infinity;
    for (const h of tier) {
      item.innerHTML = h;
      if (!fits()) continue;
      const w = item.getBoundingClientRect().width;
      if (w < best) { best = w; chosen = h; }
    }
    if (best < Infinity) break;
  }
  item.innerHTML = chosen;
  // Nothing fits: the icon and percentage still show, as small as they go.
  if (!fits()) item.classList.add("squeeze");
  item.style.display = "";
  item.title = s.menuBar.text || "Usage";
  icon = item.querySelector("img");
  report();
}

function report() {
  const r = item.getBoundingClientRect();
  const w = Math.ceil(r.width) + 2;
  const h = Math.ceil(r.height) + (vertical ? 8 : 0);
  const size = `${vertical}:${w}x${h}`;
  if (size === lastSize) return;
  lastSize = size;
  invoke("strip_size", { width: w, height: h });
}

item.addEventListener("mousedown", (e) => {
  if (e.button === 0) invoke("strip_click");
});

// The pie's spin when a turn lands.
listen<string>("strip-pulse", (e) => {
  if (icon) icon.src = e.payload;
});

listen<{ vertical: boolean; room: number; thickness?: number }>("strip-layout", (e) => {
  vertical = e.payload.vertical;
  room = e.payload.room;
  thickness = e.payload.thickness ?? thickness;
  lastSize = "";
  if (last) render(last);
});

onState(render).then(() => invoke("strip_ready"));
document.fonts.ready.then(() => last && render(last));
