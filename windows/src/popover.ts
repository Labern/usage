// The popover: ParadoxPopoverContent (ParadoxPopover.swift), Minimalist
// "Classic" (variant .classicRight) and "Centred" (variant .centredStack).

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { appWindow, esc, escCloses, markHTML, onState, openLink, type Popover } from "./common";
import { Gauge } from "./gauge";

appWindow();
escCloses();

const frame = document.getElementById("frame")!;
const panel = document.getElementById("panel")!;
const content = document.getElementById("content")!;
const gauge = new Gauge();
const year = new Date().getFullYear();
let last: Popover | null = null;

const fact = (label: string, value: string) =>
  `<span class="muted">${esc(label)} </span><span class="ink">${esc(value)}</span>`;
const pct = (v: number) => `${Math.round(v)}%`;

function controls() {
  // Brand.controlsStyle = .words: "Settings  Quit" in Graphik 12.
  return `<div class="controls">
    <button class="hover-ink" data-act="settings" title="Settings" aria-label="Settings">Settings</button>
    <button class="hover-ink" data-act="quit" title="Quit Usage" aria-label="Quit Usage">Quit</button>
  </div>`;
}

function turnsHTML(d: Popover) {
  if (!d.turns.length) return "";
  // A grid, so every time starts on the same edge whatever the model's name is.
  const rows = d.turns
    .map(
      (t) => `<span class="f13 ink">${esc(t.model)}</span>
        <span class="f12 muted tnum ago">${esc(t.ago)}</span>
        <span class="f13 ink tnum impact">${esc(t.impact ?? "—")}</span>`,
    )
    .join("");
  return `<div class="rule" style="margin-top:28px"></div>
    <div class="f12 muted" style="margin-top:20px">Usage per turn</div>
    <div class="turns">${rows}</div>`;
}

function noticeHTML(d: Popover) {
  const n = d.limit;
  if (!n) return "";
  const resets = n.resets ?? 0;
  const reset = resets > 0
    ? `<div class="divider"></div>
       <div class="line reset" data-act="use-reset" title="Opens claude.ai ▸ Settings ▸ Usage, where you can spend a reset">
         <span class="medium">${resets} Reset Token${resets === 1 ? "" : "s"} available</span><span class="gap"></span><span>Use one on claude.ai ↗</span>
       </div>`
    : "";
  return `<div class="notice">
    <div class="line">
      <span class="medium">Tokens &lt; 0</span>
      ${n.wrapping ? `<span class="gap"></span><span>Wrapping up…</span>` : ""}
      <span class="gap"></span>
      ${n.refillIn ? `<span class="tnum">Refill in ${esc(n.refillIn)}</span>` : ""}
    </div>${reset}
  </div>`;
}

function connectHTML(d: Popover) {
  return d.connectTitle ? `<button class="connect" data-act="connect">${esc(d.connectTitle)}</button>` : "";
}

const hasModelUsage = (d: Popover) => d.weekly != null || d.top != null;

function classicFacts(d: Popover) {
  let h = "";
  if (d.noSession) {
    h += `<div class="f13 muted">No session running</div>
      <div class="f13 ink nowrap" style="margin-top:5px">Starts with your next message</div>`;
  } else if (d.newSession) {
    h += `<div class="f13 muted">New session</div>
      <div class="time ink" style="margin-top:5px">${esc(d.newSession)}</div>`;
    if (d.sessionIn) h += `<div class="f13" style="margin-top:5px">${fact("In", d.sessionIn)}</div>`;
    if (d.burnAt) {
      // Two lines, right-aligned, like New session.
      h += `<div class="nowrap" style="margin-top:12px;display:flex;flex-direction:column;align-items:flex-end;gap:3px">
        <span class="f13 muted">Predicted token burn at</span><span class="f13 ink tnum">${esc(d.burnAt)}</span></div>`;
    }
  }
  if (d.weekly != null) h += `<div class="f13" style="margin-top:20px">${fact("Weekly", pct(d.weekly))}</div>`;
  if (d.top != null) h += `<div class="f13" style="margin-top:7px">${fact("Top Model", pct(d.top))}</div>`;
  if (d.resets != null) {
    h += `<div class="f13" style="margin-top:${hasModelUsage(d) ? 7 : 20}px" title="${esc(d.resetsDetail ?? "")}">${fact("Reset Tokens", String(d.resets))}</div>`;
  }
  if (d.credits != null) {
    h += `<div class="f13" style="margin-top:${hasModelUsage(d) || d.resets != null ? 7 : 20}px">${fact("Credits", d.credits)}</div>`;
  }
  return h;
}

function sessionBlock(d: Popover) {
  if (d.noSession) {
    return `<div class="session-block"><span class="f13 muted">No session running</span><span class="f13 ink">Starts with your next message</span></div>`;
  }
  if (!d.newSession) return "";
  return `<div class="session-block">
    <span class="f13 muted">New session</span>
    <span class="time ink">${esc(d.newSession)}</span>
    ${d.sessionIn ? `<span class="f13">${fact("In", d.sessionIn)}</span>` : ""}
    ${d.burnAt ? `<span class="f13" style="margin-top:7px">${fact("Predicted token burn at", d.burnAt)}</span>` : ""}
  </div>`;
}

function weekBlock(d: Popover) {
  const row = (label: string, value: string, help = "") =>
    `<span class="muted"${help ? ` title="${esc(help)}"` : ""}>${esc(label)}</span><span class="ink tnum value"${help ? ` title="${esc(help)}"` : ""}>${esc(value)}</span>`;
  let rows = "";
  if (d.weekly != null) rows += row("Weekly", pct(d.weekly));
  if (d.top != null) rows += row("Top Model", pct(d.top));
  if (d.resets != null) rows += row("Reset Tokens", String(d.resets), d.resetsDetail ?? "");
  if (d.credits != null) rows += row("Credits", d.credits);
  // Model Usage off: no block and no gap, as if it were never there.
  return rows ? `<div class="week-block">${rows}</div>` : "";
}

const legal = () => `<span class="legal">© ${year} PARADOXICA Ltd.</span>`;

function render(d: Popover, scale: number, animate: boolean) {
  const centred = d.variant === "centred";
  const header = centred
    ? `<div class="header"><span class="spacer"></span><span class="title">Usage</span></div>`
    : `<div class="header"><span class="title">Usage</span><span class="spacer"></span>${controls()}</div>`;

  const body = centred
    ? `<div class="centred-details"><div id="gauge-slot"></div>
        <div style="display:flex;flex-direction:column;align-items:center;margin-top:26px">${sessionBlock(d)}${weekBlock(d)}</div></div>`
    : `<div class="top"><div id="gauge-slot"></div><span class="spacer"></span><div class="facts">${classicFacts(d)}</div></div>`;

  const footer = centred
    ? `<div class="footer"><div class="footer-stack mark-link" data-act="mark" title="paradoxica.co.uk">${markHTML(150)}${legal()}</div>
        <span class="spacer"></span>${controls()}</div>`
    : `<div class="footer mark-link" data-act="mark" title="paradoxica.co.uk">${markHTML(150)}<span class="spacer"></span>${legal()}</div>`;

  content.innerHTML = `${header}${body}${connectHTML(d)}${turnsHTML(d)}${noticeHTML(d)}
    <div class="rule" style="margin-top:24px"></div>${footer}`;
  content.querySelector("#gauge-slot")!.replaceWith(gauge.el);
  gauge.set(d.percent, scale, animate);
  content.style.zoom = String(scale);
  reportSize();
}

function reportSize() {
  const r = panel.getBoundingClientRect();
  invoke("popover_content_height", { width: Math.ceil(r.width), height: Math.ceil(content.getBoundingClientRect().height) });
}

content.addEventListener("click", (e) => {
  const act = (e.target as HTMLElement).closest<HTMLElement>("[data-act]")?.dataset.act;
  switch (act) {
    case "settings": invoke("open_window", { kind: "settings" }); break;
    case "quit": invoke("quit"); break;
    case "connect": invoke("open_window", { kind: "connect" }); break;
    case "mark": openLink("https://paradoxica.co.uk"); break;
    case "use-reset": openLink("https://claude.ai/settings/usage"); break;
  }
});

type Edge = "left" | "top" | "right" | "bottom";
listen<{ arrow: number; edge: Edge; maxHeight: number }>("placement", (e) => {
  const { arrow, edge, maxHeight } = e.payload;
  frame.className = `edge-${edge}`;
  // Keep the arrow off the panel's rounded corners.
  const along = edge === "left" || edge === "right" ? frame.offsetHeight || window.innerHeight : frame.offsetWidth || window.innerWidth;
  const at = Math.max(14 + 18, Math.min(along - 14 - 18, arrow));
  document.getElementById("arrow")!.style.setProperty("--at", `${at}px`);
  panel.style.maxHeight = `${maxHeight}px`;
});
listen("popover-shown", () => {
  // A short fade in, as NSPopover does.
  panel.classList.add("hidden");
  requestAnimationFrame(() => requestAnimationFrame(() => panel.classList.remove("hidden")));
  if (last) render(last, last.textScale, false);
});

onState((s) => {
  const first = last == null;
  last = s.popover;
  render(s.popover, s.popover.textScale, !first);
});

document.fonts.ready.then(() => last && render(last, last.textScale, false));
