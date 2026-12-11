// Settings: ParadoxSettingsView (SettingsRedesign.swift).

import { invoke } from "@tauri-apps/api/core";
import { appWindow, esc, escCloses, icons, onState, separatorGlyph, type MenuBarLook, type Settings, type Snapshot } from "./common";

appWindow();
escCloses();

/** The Style row (Legacy | Minimalist). Off on Windows: Minimalist only. */
const SHOW_STYLE_SWITCHER = false;

const page = document.getElementById("page")!;
let snap: Snapshot | null = null;
let settings: Settings | null = null;
let ready = false;

const LOOKS: [MenuBarLook, string][] = [
  ["classic", "Original"],
  ["classicTwoTone", "Two Tone"],
  ["compact", "Compact"],
  ["twoTone", "Two Tone Alternate"],
  ["ringOnly", "Ultra Minimalist"],
];

type Opt = { value: string; label: string };

function segment(id: string, options: Opt[], chosen: string, glyphs = false) {
  const buttons = options
    .map((o) => `<button class="${o.value === chosen ? "on" : ""}" data-seg="${id}" data-value="${esc(o.value)}" aria-pressed="${o.value === chosen}">${esc(o.label)}</button>`)
    .join("");
  return `<div class="segment${glyphs ? " glyphs" : ""}" data-id="${id}">${buttons}<span class="bar"></span></div>`;
}

const showHide = (id: string, on: boolean) =>
  segment(id, [{ value: "true", label: "Show" }, { value: "false", label: "Hide" }], String(on));
const onOff = (id: string, on: boolean) =>
  segment(id, [{ value: "true", label: "On" }, { value: "false", label: "Off" }], String(on));

function row(label: string, control: string, detail?: string) {
  return `<div class="row"><div class="label"><span class="name">${esc(label)}</span>${detail ? `<span class="detail">${esc(detail)}</span>` : ""}</div><span class="spacer"></span>${control}</div>`;
}

const section = (title: string, body: string) =>
  `<div class="section"><div class="section-title">${esc(title)}</div>${body}</div>`;

function slider(scale: number) {
  const f = (scale - 0.85) / (1.3 - 0.85);
  return `<div class="scale" aria-label="Popover size">
    <span class="aa-s">Aa</span>
    <div class="slider" tabindex="0" role="slider" aria-valuemin="85" aria-valuemax="130" aria-valuenow="${Math.round(scale * 100)}">
      <div class="track"></div><div class="fill" style="width:${f * 100}%"></div><div class="knob" style="left:${f * 100}%"></div>
    </div>
    <span class="aa-l">Aa</span>
    <span class="val">${Math.round(scale * 100)}%</span>
  </div>`;
}

function replica(s: Snapshot) {
  const mb = s.menuBar;
  const img = mb.iconPng ? `<img class="${mb.icon}" src="${mb.iconPng}" alt="">` : "";
  const text = mb.pieces.map((p) => `<span class="w-${p.weight}${p.secondary ? " secondary" : ""}">${esc(p.text)}</span>`).join("");
  return `<div class="replica" aria-label="Menu bar preview">${img}<span>${text}</span></div>`;
}

function presets(active: MenuBarLook | null) {
  const cells = LOOKS.map(([look, label]) =>
    `<button class="choice${look === active ? " on" : ""}" data-preset="${look}"><span class="dot"></span>${esc(label)}</button>`).join("");
  // The sixth cell: shown once you've changed an option by hand.
  const custom = active == null
    ? `<div class="choice on custom" title="You've changed an option below. Choose a preset to start again from it."><span class="dot"></span>Custom</div>`
    : "";
  return `<div class="presets"><span class="name">Preset</span><div class="preset-grid">${cells}${custom}</div></div>`;
}

function render() {
  if (!snap || !settings) return;
  const s = settings;
  const minimalist = s.layout === "paradox" || s.layout === "paradoxCentred";
  const centred = s.layout === "paradoxCentred";
  const icon = !s.showPieIcon ? "off" : s.useRing ? "ring" : "pie";
  const sep = separatorGlyph[s.separatorStyle];

  // Remember where each underline was, so it can slide to its new place.
  const before = new Map<string, [string, string]>();
  page.querySelectorAll<HTMLElement>(".segment").forEach((seg) => {
    const bar = seg.querySelector<HTMLElement>(".bar")!;
    before.set(seg.dataset.id!, [bar.style.left, bar.style.width]);
  });

  let appearance = "";
  if (SHOW_STYLE_SWITCHER) {
    appearance += row("Style", segment("style", [{ value: "legacy", label: "Legacy" }, { value: "minimalist", label: "Minimalist" }], minimalist ? "minimalist" : "legacy"));
  }
  if (minimalist) {
    appearance += row("Layout", segment("layout", [{ value: "paradox", label: "Classic" }, { value: "paradoxCentred", label: "Centred" }], s.layout));
  }
  appearance += row("Size", slider(s.textScale));

  let details = "";
  if (minimalist) {
    details = row("Predicted token burn", showHide("showBurn", s.showBurn));
    if (centred) details += row("Model Usage", showHide("showModelUsage", s.showModelUsage));
    details += row("Reset Tokens", showHide("showResets", s.showResets));
  }

  let menuBar = row("Show on taskbar", onOff("showOnTaskbar", s.showOnTaskbar), "To the left of the icons by the clock");
  menuBar += replica(snap) + presets(snap.activePreset);
  menuBar += row("Icon", segment("icon", [{ value: "pie", label: "Pie" }, { value: "ring", label: "Ring" }, { value: "off", label: "Off" }], icon));
  if (icon === "pie") {
    menuBar += row("Pie colour", segment("pieColour", [{ value: "legacy", label: "Legacy" }, { value: "modern", label: "Solid" }, { value: "gradient", label: "Gradient" }], s.pieColour));
  }
  menuBar += row("Percentage", onOff("showPercent", s.showPercent));
  menuBar += row("Last turn", onOff("showLastTurn", s.showLastTurn), `${sep} +0.41% last turn`);
  menuBar += row("Next session", onOff("showNextSession", s.showNextSession), `${sep} New session at 23:29`);
  menuBar += row("Separator", segment("separatorStyle",
    (["chevron", "dot", "bar", "diamond"] as const).map((v) => ({ value: v, label: separatorGlyph[v] })), s.separatorStyle, true));

  page.innerHTML = `
    <div class="head" data-tauri-drag-region>
      <h1 data-tauri-drag-region>Settings</h1>
      <span class="spacer" data-tauri-drag-region></span>
      <div class="quiet">
        <button class="quiet-link" data-open="feedback" title="Report a bug, suggest an idea, or say what's working well">${icons.bubble(12)}Feedback</button>
        <button class="quiet-link" data-open="manual" title="How Usage works">${icons.book(12)}Manual</button>
      </div>
      <button class="close" data-close title="Close" aria-label="Close">${icons.xmark(15)}</button>
    </div>
    ${section("Appearance", appearance)}
    ${details ? section("Details", details) : ""}
    ${section("Menu bar", menuBar)}
    ${section("Developer", row("Developer mode", onOff("showCredits", s.showCredits), "Shows Credits left, e.g. £11.50/£50"))}
    ${section("Startup", row("Open at login", onOff("launchAtLogin", s.launchAtLogin)))}
    <div style="height:4px"></div>`;
  page.querySelectorAll(".section, .row, .presets, .preset-grid, .label").forEach((el) => el.setAttribute("data-tauri-drag-region", ""));

  // Underlines: start where they were, then slide.
  const moves: [HTMLElement, string, string][] = [];
  page.querySelectorAll<HTMLElement>(".segment").forEach((seg) => {
    const bar = seg.querySelector<HTMLElement>(".bar")!;
    const on = seg.querySelector<HTMLElement>("button.on");
    const left = on ? `${on.offsetLeft}px` : "0px";
    const width = on ? `${on.offsetWidth}px` : "0px";
    const was = before.get(seg.dataset.id!);
    if (was && was[0] && (was[0] !== left || was[1] !== width)) {
      bar.style.transition = "none";
      bar.style.left = was[0];
      bar.style.width = was[1];
      moves.push([bar, left, width]);
    } else {
      bar.style.left = left;
      bar.style.width = width;
    }
  });
  if (moves.length) {
    void page.offsetWidth;
    for (const [bar, left, width] of moves) {
      bar.style.transition = "";
      bar.style.left = left;
      bar.style.width = width;
    }
  }
  wireSlider();
  fit();
}

let fitTimer = 0;
function fit() {
  const h = page.getBoundingClientRect().height;
  if (!ready) {
    ready = true;
    invoke("window_ready", { contentHeight: h });
    return;
  }
  clearTimeout(fitTimer);
  // Rapid clicks → one resize.
  fitTimer = window.setTimeout(() => invoke("fit_window", { contentHeight: page.getBoundingClientRect().height }), 60);
}

function save() {
  if (settings) invoke("set_settings", { settings });
}

function set<K extends keyof Settings>(key: K, value: Settings[K]) {
  if (!settings) return;
  settings = { ...settings, [key]: value };
  render();
  save();
}

page.addEventListener("click", (e) => {
  const t = e.target as HTMLElement;
  const seg = t.closest<HTMLElement>("[data-seg]");
  if (seg && settings) {
    const id = seg.dataset.seg!, v = seg.dataset.value!;
    switch (id) {
      case "style":
        settings = v === "legacy" ? { ...settings, theme: "legacy", layout: "full" } : { ...settings, theme: "paradox", layout: "paradox" };
        render(); save(); break;
      case "layout": set("layout", v as Settings["layout"]); break;
      case "icon":
        settings = { ...settings, showPieIcon: v !== "off", useRing: v === "off" ? settings.useRing : v === "ring" };
        render(); save(); break;
      case "pieColour": set("pieColour", v as Settings["pieColour"]); break;
      case "separatorStyle": set("separatorStyle", v as Settings["separatorStyle"]); break;
      default: set(id as keyof Settings, (v === "true") as never);
    }
    return;
  }
  const preset = t.closest<HTMLElement>("[data-preset]");
  if (preset) {
    invoke("apply_preset", { look: preset.dataset.preset });
    return;
  }
  const open = t.closest<HTMLElement>("[data-open]");
  if (open) {
    invoke("open_window", { kind: open.dataset.open });
    return;
  }
  if (t.closest("[data-close]")) invoke("close_window");
});

/** BrandSlider: drag or click anywhere on it; snaps to 5%. Arrow keys work. */
function wireSlider() {
  const el = page.querySelector<HTMLElement>(".slider");
  if (!el) return;
  // While dragging, the slider is moved in place (a re-render would drop the drag).
  const setFrom = (x: number) => {
    const r = el.getBoundingClientRect();
    const f = Math.min(1, Math.max(0, (x - r.left) / Math.max(r.width, 1)));
    const raw = 0.85 + f * (1.3 - 0.85);
    const snapped = Number(Math.min(1.3, Math.max(0.85, Math.round(raw / 0.05) * 0.05)).toFixed(2));
    if (!settings || Math.abs(snapped - settings.textScale) < 0.0001) return;
    settings = { ...settings, textScale: snapped };
    const pos = `${((snapped - 0.85) / (1.3 - 0.85)) * 100}%`;
    el.querySelector<HTMLElement>(".fill")!.style.width = pos;
    el.querySelector<HTMLElement>(".knob")!.style.left = pos;
    el.setAttribute("aria-valuenow", String(Math.round(snapped * 100)));
    page.querySelector<HTMLElement>(".scale .val")!.textContent = `${Math.round(snapped * 100)}%`;
    save();
  };
  el.addEventListener("pointerdown", (e) => {
    e.stopPropagation();
    dragging = true;
    el.setPointerCapture(e.pointerId);
    setFrom(e.clientX);
    const move = (ev: PointerEvent) => setFrom(ev.clientX);
    const up = () => {
      el.removeEventListener("pointermove", move);
      el.removeEventListener("pointerup", up);
      el.removeEventListener("pointercancel", up);
      dragging = false;
      render();
    };
    el.addEventListener("pointermove", move);
    el.addEventListener("pointerup", up);
    el.addEventListener("pointercancel", up);
  });
  el.addEventListener("keydown", (e) => {
    if (!settings) return;
    const step = e.key === "ArrowRight" || e.key === "ArrowUp" ? 0.05 : e.key === "ArrowLeft" || e.key === "ArrowDown" ? -0.05 : 0;
    if (!step) return;
    e.preventDefault();
    set("textScale", Number(Math.min(1.3, Math.max(0.85, settings.textScale + step)).toFixed(2)));
    page.querySelector<HTMLElement>(".slider")?.focus();
  });
}

let dragging = false;

onState((s) => {
  snap = s;
  if (dragging) return;
  settings = s.settings;
  render();
});
document.fonts.ready.then(render);
