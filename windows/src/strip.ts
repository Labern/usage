// The menu bar item (MenuBarContent), drawn on the taskbar. Along a top or
// bottom taskbar it reads across, as on the Mac. A left or right taskbar is
// too narrow for a line of text, so there it stacks: the icon, and the
// figure beneath. Its tooltip always has the whole line.
//
// It never covers the taskbar's buttons: given the room between them and the
// tray, it shows the richest form that fits (the whole line; the icon and
// figure; the icon) or nothing, as the Mac hides a menu bar item that doesn't fit.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { appWindow, esc, onState, type Snapshot } from "./common";

appWindow();
const item = document.getElementById("item")!;
let icon: HTMLImageElement | null = null;
let vertical = false;
let room = 10_000;
let last: Snapshot | null = null;
let lastSize = "";

type Form = "full" | "figure" | "icon";

function html(s: Snapshot, form: Form): string {
  const mb = s.menuBar;
  const img = mb.stripIconPng ? `<img class="${mb.icon}" src="${mb.stripIconPng}" alt="">` : "";
  if (form === "full") {
    return img + `<span>${mb.pieces
      .map((p) => `<span class="w-${p.weight}${p.secondary ? " secondary" : ""}">${esc(p.text)}</span>`)
      .join("")}</span>`;
  }
  const figure = mb.text.match(/\d+%/)?.[0] ?? "";
  if (form === "figure") {
    return figure ? img + `<span class="w-medium figure">${esc(figure)}</span>` : "";
  }
  return img;
}

function render(s: Snapshot) {
  last = s;
  document.body.classList.toggle("light", s.lightTaskbar);
  document.body.classList.toggle("vertical", vertical);
  const forms: Form[] = vertical ? ["figure", "icon"] : ["full", "figure", "icon"];
  let shown = false;
  for (const form of forms) {
    const h = html(s, form);
    if (!h) continue;
    item.innerHTML = h;
    item.style.display = "";
    const r = item.getBoundingClientRect();
    if ((vertical ? r.height + 8 : r.width + 2) <= room) {
      shown = true;
      break;
    }
  }
  if (!shown) {
    item.innerHTML = "";
    item.style.display = "none";
  }
  item.title = s.menuBar.text || "Usage";
  icon = item.querySelector("img");
  report();
}

function report() {
  const r = item.getBoundingClientRect();
  const empty = item.style.display === "none";
  const w = empty ? 0 : Math.ceil(r.width) + 2;
  const h = empty ? 0 : Math.ceil(r.height) + (vertical ? 8 : 0);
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

listen<{ vertical: boolean; room: number }>("strip-layout", (e) => {
  vertical = e.payload.vertical;
  room = e.payload.room;
  lastSize = "";
  if (last) render(last);
});

onState(render).then(() => invoke("strip_ready"));
document.fonts.ready.then(() => last && render(last));