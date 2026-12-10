import { defineConfig } from "vite";
import { resolve } from "node:path";

const pages = ["popover", "settings", "feedback", "manual", "strip", "connect"];

export default defineConfig({
  clearScreen: false,
  // The repo root too: the browser preview reads ../MANUAL.md.
  server: { port: 1420, strictPort: true, fs: { allow: [".."] } },
  build: {
    target: "es2022",
    rollupOptions: {
      input: Object.fromEntries(pages.map((p) => [p, resolve(import.meta.dirname, `${p}.html`)])),
    },
  },
});
