// The Manual (ManualPage): MANUAL.md as the app shows it. # title, the first
// paragraph as the introduction, ## sections, paragraphs, "- " lists, and a
// link alone on its line as a link button. <!-- comments --> are skipped.

import { invoke } from "@tauri-apps/api/core";
import { appWindow, esc, escCloses, icons, openLink } from "./common";

appWindow();
escCloses();

type Block = { kind: "heading" | "text"; text: string } | { kind: "bullets"; items: string[] } | { kind: "link"; text: string; url: string };

function parse(md: string) {
  const text = md.replace(/<!--[\s\S]*?-->/g, "");
  let title = "Manual", intro = "";
  const blocks: Block[] = [];
  let para: string[] = [], bullets: string[] = [];
  const flush = () => {
    if (bullets.length) { blocks.push({ kind: "bullets", items: bullets }); bullets = []; }
    if (!para.length) return;
    const t = para.join(" "); para = [];
    if (!blocks.length && !intro) { intro = t; return; }
    const m = t.match(/^\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)$/);
    blocks.push(m ? { kind: "link", text: m[1], url: m[2] } : { kind: "text", text: t });
  };
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) flush();
    else if (line.startsWith("## ")) { flush(); blocks.push({ kind: "heading", text: line.slice(3) }); }
    else if (line.startsWith("# ")) { flush(); title = line.slice(2); }
    else if (line.startsWith("- ") || line.startsWith("* ")) { if (para.length) flush(); bullets.push(line.slice(2)); }
    else { if (bullets.length) flush(); para.push(line); }
  }
  flush();
  return { title, intro, blocks };
}

/** **bold**, *italic* and [links](https://…). */
function inline(s: string) {
  return esc(s)
    .replace(/\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/g, (_m, t, u) => `<a data-url="${u}">${t}</a>`)
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
    .replace(/\*([^*]+)\*/g, "<em>$1</em>");
}

async function main() {
  const doc = parse(await invoke<string>("manual_text"));
  const sections = doc.blocks.filter((b) => b.kind === "heading").map((b) => (b as { text: string }).text);
  const half = Math.ceil(sections.length / 2);
  const line = (t: string, i: number) =>
    `<button class="contents-line" data-go="${i}"><span class="n">${i + 1}</span><span class="t">${esc(t)}</span></button>`;
  const contents = `<div class="contents"><div class="contents-title">Contents</div><div class="contents-cols">
    <div class="contents-col">${sections.slice(0, half).map((t, i) => line(t, i)).join("")}</div>
    <div class="contents-col">${sections.slice(half).map((t, i) => line(t, i + half)).join("")}</div></div></div>`;
  let h = 0;
  const body = doc.blocks.map((b) => {
    switch (b.kind) {
      case "heading":
        return `<div class="m-heading" id="s${h++}"><h2>${esc(b.text)}</h2><button data-top title="Back to the contents">Contents ↑</button></div><div class="heading-rule"></div>`;
      case "text": return `<div class="m-text">${inline(b.text)}</div>`;
      case "bullets": return `<div class="m-bullets">${b.items.map((i) => `<div class="m-bullet"><span class="dash">—</span><span>${inline(i)}</span></div>`).join("")}</div>`;
      case "link": return `<div><a class="m-link" data-url="${esc(b.url)}" title="${esc(b.url)}">${esc(b.text)}${icons.arrowUpRight(12)}</a></div>`;
    }
  }).join("");
  const page = document.getElementById("page")!;
  page.innerHTML = `<div class="m-title" id="top">${esc(doc.title)}</div><div class="panel-rule"></div>
    <div class="m-intro">${inline(doc.intro)}</div>${contents}${body}`;
  page.addEventListener("click", (e) => {
    const t = e.target as HTMLElement;
    const url = t.closest<HTMLElement>("[data-url]")?.dataset.url;
    if (url) return openLink(url);
    const go = t.closest<HTMLElement>("[data-go]")?.dataset.go;
    if (go) return document.getElementById(`s${go}`)?.scrollIntoView({ behavior: "smooth" });
    if (t.closest("[data-top]")) window.scrollTo({ top: 0, behavior: "smooth" });
  });
  const close = document.getElementById("close")!;
  close.innerHTML = icons.xmark(14);
  close.addEventListener("click", () => invoke("close_window"));
  invoke("window_ready", {});
}

main();
