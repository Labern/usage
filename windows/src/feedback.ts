// Send feedback (FeedbackCard): written in the app and sent from it.

import { invoke } from "@tauri-apps/api/core";
import { appWindow, esc, escCloses, icons } from "./common";

appWindow();
escCloses();
const card = document.getElementById("card")!;
type State = "writing" | "sending" | "sent" | "emailed";
let state: State = "writing";
let text = "";

const close = () => invoke("close_window");

function head() {
  return `<div class="card-head" data-tauri-drag-region><h1 data-tauri-drag-region>Send feedback</h1>
    <button class="x" data-act="close" aria-label="Close">${icons.xmark(14)}</button></div>`;
}

function render() {
  if (state === "sent" || state === "emailed") {
    const msg = state === "sent"
      ? "Sent. Thank you."
      : "Usage couldn't send it directly, so your message is in a new email to help@paradoxica.co.uk. Send that and it will reach us.";
    card.innerHTML = `${head()}<div class="done">${esc(msg)}</div>
      <div class="buttons"><button class="site-button" data-act="close">Close</button></div>`;
    return;
  }
  card.innerHTML = `${head()}
    <div class="lede" data-tauri-drag-region>Report a bug, suggest an idea, or share what's working well.</div>
    <div class="editor"><textarea spellcheck="true" placeholder="“The wheel stayed at 0% after I signed in.”"></textarea></div>
    <div class="buttons" data-tauri-drag-region>
      <button class="site-button" data-act="close">Cancel</button>
      <button class="send" data-act="send">Send</button>
    </div>`;
  const ta = card.querySelector("textarea")!;
  ta.value = text;
  ta.focus();
  ta.addEventListener("input", () => { text = ta.value; update(); });
  update();
}

function update() {
  const send = card.querySelector<HTMLButtonElement>(".send");
  if (!send) return;
  send.disabled = !text.trim() || state === "sending";
  send.textContent = state === "sending" ? "Sending…" : "Send";
}

card.addEventListener("click", async (e) => {
  const act = (e.target as HTMLElement).closest<HTMLElement>("[data-act]")?.dataset.act;
  if (act === "close") close();
  if (act === "send" && text.trim() && state === "writing") {
    state = "sending";
    update();
    state = (await invoke<string>("send_feedback", { text })) === "sent" ? "sent" : "emailed";
    if (state === "sent") text = "";
    render();
  }
});

render();
invoke("window_ready", {});
