# Usage on Windows: how it was ported, and how to port the next apps faster

Written 10 December 2026, at the first working Windows version (commit `6eed5f0` on `windows/port`).
This file is the hand-over point: read it on any machine to pick the work up.

## Where things stand

**Working on Windows 11, checked on screen**

- The popover: Minimalist style, Classic and Centred layouts, the Size slider, live data from claude.ai, the per-turn list, the reset tokens, and the footer.
- Opening it: Ctrl+E (the Mac's ⌘E), the tray icon, or a click on the taskbar text.
- The taskbar text (the Mac's menu bar item). It shows as much as fits: the whole line, then the pie and figure, then the pie, then nothing. It follows an auto-hiding taskbar and steps aside for full-screen video and games.
- Settings beside the popover, the Manual, Feedback, and the one-time claude.ai sign-in window.
- Open at login. One copy at a time. The black-and-white app icon, as on the Mac.
- 58 automated tests: the Mac's own logic tests, case for case, plus placement tests for a taskbar on every edge.

**Not yet done**

- **Open bug:** the user saw Usage signed out of Claude, about 22:15 on 10 December. The logs don't show it: every fetch since sign-in at 21:48 succeeded, the saved session is intact, and no fetch failed. Next time, note exactly what shows (a Connect or Reconnect button in the popover, or the sign-in window) and the time. The app was being restarted for testing around then.

- Watch the taskbar text slide in with the auto-hidden taskbar on the latest build, and try Ctrl+E on a real keyboard. Both are for the user to check.
- A taskbar on the top, left or right, seen on screen. Windows 11 25H2 can only put the taskbar at the bottom, so these are covered by tests and previews; seeing them for real needs a shell add-on such as ExplorerPatcher.
- Shipping: an installer, code signing, and a download page (see the last section).
- Fonts: Graphik and Canela need Windows licences/files. Until then the app uses Inter, Georgia and JetBrains Mono.

**Build it** (in `windows/`): `npm install`, then `npx tauri build --debug --no-bundle` for a test build, or `npx tauri build` for an installer. Tests: `cargo test --lib` in `windows/src-tauri`. Look at a page in a browser without building: `npm run dev`, then `http://localhost:1420/popover.html` (add `?layout=centred`, `?edge=left` and so on).

## How the port was built

The Mac app is SwiftUI. Windows has no SwiftUI, so the port uses **Tauri**: the logic is in Rust, and the windows are web pages drawn by Windows' own WebView2 (the Edge engine, already on every Windows 11 PC). The result is one small exe that uses the browser engine Windows already has, rather than an Electron app that ships its own.

It was built in three layers, each copied from the Mac rather than redesigned:

1. **The logic, translated function by function.** The Mac keeps its rules in one module with no screen code: usage maths, model prices, reset times, "in 1h 27m", and so on. That module was translated into Rust (`core.rs`), and the Mac's tests were translated with it, case for case. When those tests pass, the Windows app computes exactly what the Mac does. This was the fastest and safest part.
2. **The plumbing, swapped for Windows equivalents.** The table below has every swap.
3. **The look, rebuilt by eye against the Mac.** The popover, gauge and settings were rebuilt in HTML and CSS from the SwiftUI code's own numbers: sizes, colours, spacing, spring timings. They were then compared side by side at real size.

| On the Mac | On Windows |
|---|---|
| Menu bar item (text and pie) | A small see-through window placed on the taskbar, just before the tray, plus a tray icon |
| Menu bar item shrinks when the notch or a busy bar would hide it | Reads where the taskbar's buttons end (UI Automation) and shows only what fits |
| NSPopover with its arrow | A borderless window that opens away from the taskbar, with the arrow drawn on the side the taskbar is on |
| ⌘E global shortcut | Ctrl+E (global-shortcut plugin) |
| Login item | Run-at-login entry (autostart plugin) |
| UserDefaults, Application Support | JSON files in `%APPDATA%\ClaudeUsageMonitor`, with the same field names, so settings mean the same thing |
| WKWebView sign-in to claude.ai | A WebView2 window; its cookies are kept for the app's requests |
| Template images (menu bar picks black or white) | The app reads whether the taskbar is light or dark and draws to match |
| SF Pro, Graphik, Canela | Inter, Georgia, JetBrains Mono until the brand fonts are licensed for Windows |
| MANUAL.md | The same file, built straight into the Windows app |

## What made it fast, and what slowed it down

**Fast**

- **The Mac code was a good specification.** Logic in one module, with tests, meant translating rather than reinventing. Wherever the Mac code had a clear comment explaining why (for example "at 0.35 alpha it was essentially invisible"), Windows inherited the decision for free.
- **Browser previews.** A stand-in for the app's back end lets every window open in an ordinary browser with sample data. Look and layout changes took seconds, not a two-minute rebuild.
- **Checking the real screen directly.** Pixel grabs of the screen, Windows' accessibility tree (UI Automation) and a placement log showed exactly what Windows was doing. That beat guessing from screenshots.
- **Tests for the awkward cases.** The edge-of-screen maths became plain functions with tests, so a taskbar on the left was proved without needing one.

**Slow**

- **Starting from an out-of-date branch.** The first pass was built from stale code and had to be redone. Always port from the newest Mac branch, and check it first.
- **Windows quirks no document mentions.** Each cost an hour or more; they are listed below so the next ports don't pay again.
- **Reaching the machine while it was in use.** Locked screen, the mouse moving, keyboard shortcuts landing in the wrong app. Checks that need no mouse or keyboard (logs, pixel grabs, tests) worked better.

## Windows quirks worth knowing before the next port

- **Nothing can live inside the taskbar.** Windows offers no API for a menu-bar-style item. The workable answer is a small always-on-top window sitting on the taskbar, re-asserted above it a few times a second, and moved when the taskbar or its buttons move.
- **Auto-hide changes the screen's "work area".** With auto-hide on, Windows says the whole screen is free. Windows must still stop where the taskbar will appear, or the taskbar slides over them.
- **Windows 11 25H2:** the taskbar can only be at the bottom. "Smaller taskbar buttons" shrinks the icons, not the bar. Neither can be set from the registry any more, only through Settings.
- **Windows' "busy" signal can't be trusted.** It reports full screen when an invisible overlay covers the screen, so the app checks the front window's size itself.
- **Explorer restarts** (after updates or crashes) briefly report the tray at the wrong place. Wait until it has a real size.
- **WebView2 windows must be created from asynchronous code.** Created from the wrong place, they hang forever without an error.
- **High-DPI screens** (this one is 225%): keep physical and logical pixels apart everywhere. Glows drawn with CSS filters get clipped, so draw them in the canvas.
- **See-through windows don't show in some screenshot tools.** Verify with a real pixel grab.
- **MacType** (the font smoother in use here) must exclude each app's exe, or text renders wrongly.
- **Smart App Control and SmartScreen** block or warn on unsigned apps. Shipping needs code signing (see below).
- **Build caching:** a changed app icon isn't picked up until the build's resource step reruns.

## Playbook for Focus, Combray and Visualiser

1. **Start from the newest Mac branch.** Confirm it with the user, and note the commit at the top of the port's own PORTING.md.
2. **Inventory the Mac app's platform features** before writing code: menu bar, Dock, global shortcuts, notifications, file access, sign-ins, audio/video, GPU, login items. Each needs a Windows answer from the table above or a new one. Visualiser (GPU drawing) and anything using audio will have their own rows.
3. **Pick the stack per app.** Tauri suits apps whose UI is panels, forms and text. A GPU-heavy app such as Visualiser may be better as native code (clang++, CMake, Direct3D or Vulkan) with the logic shared. Decide this up front, not halfway.
4. **Translate the logic module and its tests first.** Get them green before any UI.
5. **Build the screens in browser previews** with sample data, compare them with the Mac at real size, then wire them to the real back end.
6. **Then the platform layer**, checked on screen with logs and pixel grabs.
7. **User testing on SAL**, fixes, then a PR into the app's main branch.

## Keeping the Mac as the origin

Each of these makes the next port faster and keeps the two versions from drifting:

- **Keep the rules in a module of their own, with tests.** Anything the user sees as a number, date or word belongs there, not inside a view. This was the biggest time-saver.
- **Keep design numbers in one place:** colours, sizes, spacing, font choices, animation timings. A single file of these values that Windows mirrors means a design change is one edit on each side.
- **Keep words in files, not in code.** The manual already works this way: MANUAL.md is read by both apps unchanged. Do the same for longer UI text.
- **Keep saved data plain and forgiving.** The Mac's settings decode leniently (an unknown value falls back to the default), so both apps can read each other's settings. Keep that.
- **Say when a decision is about the Mac itself.** A comment such as "menu bar", "notch", "Dock" or "template image" marks the places where Windows needs its own answer. The port then finds them by search.
- **Write down behaviour changes as you make them.** A line in the commit message such as "Port: popover now shows X" tells the Windows side what to follow. Windows merges the Mac branch regularly and catches up on those lines.
- **Decide early what is Mac-only.** Some features may not be worth porting, or may not have a Windows equivalent. Saying so up front saves building half of one.

## Shipping, and the download page

The plan: one website with downloads side by side (Mac `.dmg`, Windows installer, and so on), the visitor's own system highlighted as the recommended one. The page will be built on the Mac.

What the Windows side provides for it:

- **The installer:** `npx tauri build` in `windows/` makes a standard Windows setup `.exe` (and can make an `.msi`). It installs per user without admin rights, and adds a Start menu entry and the run-at-login option.
- **Signing:** an unsigned installer is blocked by Smart App Control on machines that have it on, and warned about by SmartScreen elsewhere. Signing needs a code-signing certificate; Microsoft's own Trusted Signing service is the usual low-cost route. Do it before public release. It's the equivalent of Mac notarisation.
- **Detecting the visitor's system** on the page: the browser reports Windows, macOS, Linux, iOS or Android. Highlight the match, keep the others visible, and fall back to showing all equally if it can't tell. Windows on ARM machines can run the x64 build.
- **Version numbers:** keep the Mac and Windows versions in step (both say 1.x.y) so the page can show one version.
