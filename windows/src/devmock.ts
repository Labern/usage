// Development only: in a plain browser (no Tauri), answer the app's calls
// with sample data so the pages can be looked at. Never part of the app.

type Cb = (e: unknown) => void;

if (import.meta.env.DEV && !("__TAURI_INTERNALS__" in window)) {
  const q = new URLSearchParams(location.search);
  const centred = q.get("layout") === "centred";
  const out = q.has("out");
  const settings = {
    theme: "paradox", layout: centred ? "paradoxCentred" : "paradox", textScale: Number(q.get("scale") ?? 1),
    showModelUsage: true, showBurn: true, showResets: true, showCredits: false, pieColour: "modern",
    menuBarLook: "classic", showPercent: true, showLastTurn: true, showNextSession: true, showPieIcon: true,
    useRing: false, separatorStyle: "chevron", launchAtLogin: true, showOnTaskbar: true,
  };
  const snapshot = {
    popover: {
      percent: out ? 100 : 37, newSession: "23:29", sessionIn: "2h 14m", weekly: 41, top: 18,
      turns: [
        { id: "1", model: "Fable 5.2", ago: "just now", impact: "+0.41%" },
        { id: "2", model: "Fable 5.2", ago: "4 min ago", impact: "+0.22%" },
        { id: "3", model: "Opus 5.5", ago: "12 min ago", impact: "+0.08%" },
      ],
      connectTitle: null,
      limit: out ? { newSession: "23:29", refillIn: "2h 14m", wrapping: false, resets: 1 } : null,
      burnAt: out ? null : "22:50", burnIn: null, resets: 1, resetsDetail: "1 full reset, until 20 Dec",
      credits: null, noSession: false, variant: centred ? "centred" : "classic", textScale: settings.textScale,
    },
    settings,
    menuBar: { icon: "pie", iconPng: null, stripIconPng: null, pieces: [{ text: "  ›  37%  ›  +0.41% last turn  ›  New session at 23:29", weight: "system", secondary: false }], text: "37%" },
    activePreset: "classic", percent: 37, isConnected: true, isFetching: false, statusMessage: "",
    lightTaskbar: false, use24h: true,
  };
  const callbacks = new Map<number, Cb>();
  let next = 1;
  (window as any).__TAURI_INTERNALS__ = {
    transformCallback: (cb: Cb) => { const id = next++; callbacks.set(id, cb); return id; },
    unregisterCallback: (id: number) => callbacks.delete(id),
    invoke: async (cmd: string, args: any) => {
      if (cmd === "get_state") return snapshot;
      if (cmd === "manual_text") return (await import("../../MANUAL.md?raw")).default;
      if (cmd === "plugin:event|listen") {
        // ?edge=left|top|right|bottom (&room=) plays the taskbar's side.
        const edge = q.get("edge");
        const payload = !edge ? null
          : args.event === "placement" ? { arrow: Number(q.get("arrow") ?? 200), edge, maxHeight: 2000 }
          : args.event === "strip-layout" ? { edge, vertical: edge === "left" || edge === "right", room: Number(q.get("room") ?? 10000) }
          : null;
        if (payload) setTimeout(() => callbacks.get(args.handler)?.({ event: args.event, id: 0, payload }), 50);
        return next++;
      }
      console.debug("[devmock]", cmd, args);
      return null;
    },
    metadata: { currentWindow: { label: "preview" }, currentWebview: { label: "preview", windowLabel: "preview" } },
  };
  (window as any).__TAURI_EVENT_PLUGIN_INTERNALS__ = { unregisterListener: () => {} };
  document.documentElement.classList.add("devmock");
}

export {};
