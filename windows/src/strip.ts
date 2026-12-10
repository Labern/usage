// The menu bar item (MenuBarContent), drawn on the taskbar.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { appWindow, esc, onState, type Snapshot } from "./common";

appWindow();
const item = document.getElementById("item")!;
let icon: HTMLImageElement | null = null;
let lastSize = "";

function render(s: Snapshot) {
  const mb = s.menuBar;
  document.body.classList.toggle("light", s.lightTaskbar);
  const img = mb.stripIconPng ? `<img class="${mb.icon}" src="${mb.stripIconPng}" alt="">` : "";
  const text = mb.pieces
    .map((p) => `<span class="w-${p.weight}${p.secondary ? " secondary" : ""}">${esc(p.text)}</span>`)
    .join("");
  item.innerHTML = `${img}<span>${text}</span>`;
  item.title = mb.text || "Usage";
  icon = item.querySelector("img");
  report();
}

function report() {
  const r = item.getBoundingClientRect();
  const size = `${Math.ceil(r.width)}x${Math.ceil(r.height)}`;
  if (size === lastSize) return;
  lastSize = size;
  invoke("strip_size", { width: Math.ceil(r.width) + 2, height: Math.ceil(r.height) });
}

item.addEventListener("mousedown", (e) => {
  if (e.button === 0) invoke("strip_click");
});

// The pie's spin when a turn lands.
listen<string>("strip-pulse", (e) => {
  if (icon) icon.src = e.payload;
});

onState(render);
document.fonts.ready.then(report);
