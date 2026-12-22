# KNOWLEDGE — ClaudeUsageMonitor & Claude Code environment

Durable, hard-won notes so the work can be picked up cold. Newest section on top.

---

## 2026-12-02 — ⇧⌘N new Claude window, PARADOX footer, AppKit entry point

### ⇧⌘N → new Claude window (`ClaudeNewWindowShortcut` in `Settings.swift`)
- The Claude desktop app has File → **"New Session in New Window"** with **no shortcut**.
  Usage gives it ⇧⌘N by writing a macOS per-app menu shortcut into *Claude's* defaults:
  `NSUserKeyEquivalents = { "New Session in New Window" = "@$n" }` in
  `com.anthropic.claudefordesktop` (via `CFPreferencesSetAppValue`; Usage isn't sandboxed).
- **Why this and not a Carbon hotkey + menu click:** pressing another app's menu item needs
  Accessibility (TCC), which an ad-hoc-signed build loses on every rebuild. The defaults
  route needs no permission, only fires inside Claude (Chrome keeps ⇧⌘N for incognito,
  Finder for new folder), and the shortcut shows beside the menu item.
- **Gotcha: Claude reads it at launch only.** Toggling the checkbox applies the next time
  Claude opens. Proven to work in Electron by launching a throwaway second Claude copy and
  reading its menu over System Events.
- Applied at every Usage launch from `settings.newClaudeWindowShortcut` (default **on**);
  switching it off only removes our own `@$n`, never a shortcut set by hand.
- **Depends on the exact menu title.** If Anthropic renames the item, it silently stops.
- "New window" here is Claude's pop-out (900×700, no sidebar). The app has **one main
  window by design**; there's no deep link for the pop-out (`claude://code/new` opens in
  the main window). A true second full window = second instance:
  `open -n -a Claude --args --user-data-dir="<folder>"` (own sign-in per folder, shared
  `~/.claude`). Labern: good to know, not wanted yet.

### Correction, same day — the menu shortcut alone does NOT work
- Claude's own interface binds **⇧⌘N to "New incognito chat"** (`new_incognito_chat`,
  `app:"desktop"` in `ion-dist.asar`) and the page gets the key before the menu bar, so
  the `NSUserKeyEquivalents` binding never fires. (Claude has user-editable shortcuts,
  `customShortcuts`, but no new-window action among them.)
- So Usage now **catches ⇧⌘N itself**: a Carbon hotkey (id 2) registered **only while
  Claude is frontmost** (`syncNewClaudeWindowHotKey`, driven by
  `NSWorkspace.didActivateApplicationNotification`), which takes the key before Claude
  sees it, then presses the menu item over the Accessibility API
  (`ClaudeNewWindowShortcut.pressMenuItem`). Other apps keep their own ⇧⌘N.
- **Needs Accessibility for Usage** (System Settings → Privacy & Security). The build is
  ad-hoc signed, so **every rebuild invalidates the grant** until Usage gets a stable
  signing identity (the `setup-signing.sh` pattern from `~/Blueprints/macos-hotkey-agent`).
- The one Carbon handler now reads `EventHotKeyID` to tell ⌘E (id 1) from ⇧⌘N (id 2).
- The menu-shortcut write is kept: it shows ⇧⌘N beside the menu item after a relaunch.

### Window placement and titles (same day)
- After pressing the menu item, Usage finds the new window (AX window list before vs
  after) and sets its frame: the **last frame the user left a placed window at**
  (`settings.newClaudeWindowFrame`, AX coordinates: top-left origin, y down), else the
  right half of the screen. Each extra window takes the first free 30pt step down-right.
  "User moved it" is detected by comparing each placed window's frame with the frame Usage
  gave it, on every front-app change and before each new window.
- **Titles can't be set from outside**: `AXTitle` is not settable on Claude's windows. A
  window's title is its session's name, so renaming the session is the only way.
- Signing: `build_app.sh` signs with a keychain certificate (Developer ID → Apple
  Development → ad-hoc), so the Accessibility grant survives rebuilds. Confirmed: after
  the switch to the certificate, three rebuilds kept the grant.

### Themes (same day)
- `AppTheme` (`paradox` = pure black, default; `legacy` = the purple gradient) in
  `Settings.swift`. Every window's backdrop is `AppBackground()`, which reads
  `sharedMonitor.settings.theme` — add a theme there, not in each view. Settings →
  Appearance switches it live. Text and accent colours are the same in both.
- The phone dashboard (`LocalServer.swift`) has its own HTML colours and is not themed.

### `AppSettings` decoding
- Synthesised `Decodable` **throws on a missing key**, so adding a setting used to reset
  every saved setting to defaults (`loadSettings` falls back on any decode error). There's
  now a hand-written `init(from:)` using `decodeIfPresent` — add each new key there.

### Footer
- "Made by Labern" is now the ★★★★★ × PARADOX lockup (white, 20pt high, links to
  paradoxica.co.uk) over `© <year> PARADOXICA Ltd. · ★★★★★ × PARADOX™`.
  The vector is `Resources/paradox-lockup.svg`, copied into the bundle by `build_app.sh`
  and loaded as a template `NSImage` (uses `currentColor`, so `foregroundStyle` tints it).

### Empty "Usage Settings" window at launch
- The placeholder SwiftUI scene `Settings { EmptyView() }` opened as an empty 900×450
  window at every launch when built with the current SDK. Fixed by dropping the SwiftUI
  `App` entirely: `@main enum UsageMain` creates `NSApplication`, sets the delegate, runs.

---

## 2026-06-25 — Global hotkey toggle + custom Claude Code status line

### What was built
1. A **system-wide hotkey (⌘E)** that toggles the menu-bar app's popover open/closed
   from any app, with no Accessibility permission.
2. A **custom Claude Code status line** rendering
   `[MODEL]/effort  ✝ ● ヨ: EVA-01 |神児|  <session-name>` with per-segment colours.
3. Two environment tweaks: Remote Control auto-start, and notes on token-usage commands.

### Global hotkey — how it works (`Sources/ClaudeUsageMonitor/App.swift`)
- Use **Carbon's `RegisterEventHotKey`** (`import Carbon.HIToolbox`). This is the right
  API for a global hotkey: it registers a proper system hotkey and, unlike a
  `CGEventTap`, needs **no Accessibility (TCC) permission**.
- The handler is a `@convention(c)` C callback, so it **cannot capture `self`**. Pass the
  delegate through `userData`:
  - install with `Unmanaged.passUnretained(self).toOpaque()` as the `userData` arg;
  - inside the callback recover it with
    `Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()`.
- **Gotcha:** the method the callback calls (`toggle()`) must **not be `private`** — the
  C closure is lexically outside the class, so a `private` method is unreachable from it.
  It was `@objc private func toggle()`; dropping `private` (kept `@objc`) fixed the build.
- Marshal work back onto the main thread inside the callback:
  `DispatchQueue.main.async { delegate.toggle() }`.
- **One `InstallEventHandler` serves all hotkeys.** To add a second chord you do NOT
  install another handler — you just call `RegisterEventHotKey` again with its **own
  `EventHotKeyRef`** and a **distinct `EventHotKeyID.id`** (e.g. id 1 and id 2, same
  signature `'CUMO'`). Both fire the same handler → same `toggle()`.
- Key constants: `kVK_ANSI_E` (virtual keycode), `cmdKey` (modifier),
  `kEventClassKeyboard` / `kEventHotKeyPressed` (event spec).
- **Trade-off:** a global hotkey overrides that chord in *every* app while the monitor
  runs (⌘E, ⌘U, etc. are common — view-source, underline…). Scope to app-frontmost only
  if that bites. History this session: added ⌘U, then added ⌘E alongside, then removed
  ⌘U leaving only ⌘E — the "add-second-then-drop-first" order let us confirm ⌘E worked
  before deleting the known-good ⌘U.

Reference shape (final, ⌘E only):
```swift
import Carbon.HIToolbox
// in AppDelegate:
private var hotKeyRefE: EventHotKeyRef?
private var hotKeyHandlerRef: EventHandlerRef?

private func registerToggleHotKey() {
    var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                  eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(),
        { _, _, userData -> OSStatus in
            guard let userData = userData else { return noErr }
            let d = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { d.toggle() }
            return noErr
        }, 1, &eventSpec,
        Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandlerRef)
    RegisterEventHotKey(UInt32(kVK_ANSI_E), UInt32(cmdKey),
        EventHotKeyID(signature: 0x43554D4F /* 'CUMO' */, id: 1),
        GetApplicationEventTarget(), 0, &hotKeyRefE)
}
```
Called once from `applicationDidFinishLaunching`. `toggle()` reuses the existing
popover show/close (`NSApp.activate(ignoringOtherApps: true)` on show).

### Claude Code status line — how it works
- Configured in **`~/.claude/settings.json`**:
  `"statusLine": { "type": "command", "command": "bash /Users/labern/.claude/statusline-command.sh" }`.
- The script gets a **JSON blob on stdin** each render; it `printf`s one line to stdout.
- **Discovering the available fields (the key technique):** don't guess the schema —
  temporarily replace the script with one that tees stdin to a file
  (`printf '%s' "$input" > /tmp/cc-statusline-capture.json`) while still rendering, then
  read that file from a **background poll** (`run_in_background`). The user's *live*
  session invokes the status-line script continuously, so the capture lands within
  seconds even though this (background) session can't trigger a render itself.
- **Real fields on this install (Claude Code v2.1.190)** — more than the public docs list:
  `session_id`, `transcript_path`, `cwd`, `effort.level` ("xhigh"), `session_name`
  ("Creating Usage App"), `model.{id,display_name}`,
  `workspace.{current_dir,project_dir,added_dirs,repo.{host,owner,name}}`, `version`,
  `output_style.name`, `cost.{total_cost_usd,total_duration_ms,...}`,
  `context_window.{used_percentage,remaining_percentage,current_usage,...}`,
  `exceeds_200k_tokens`, `fast_mode`, `thinking.enabled`,
  `rate_limits.{five_hour,seven_day}.{used_percentage,resets_at}`.
  → `effort` and `session_name` ARE available; no need to read them from disk.
- **ANSI colour gotcha:** "bright"/high-intensity colours are codes **90–97**, not 30–37.
  Bright yellow = `\033[1;93m` (normal yellow `1;33m` looked dull → user asked for
  brighter → switched to `1;93m`). Use `printf "%b"` so `\033[` escapes are interpreted.
- Model short tag via `grep -oiE 'opus|sonnet|haiku|fable'` then uppercase for `[OPUS]`.
- Segment colours used: model white `1;37`, effort cyan `0;36`, EVA cross red `0;31`,
  katakana purple `1;35` (was blue `0;34` — user called it "the purple katakana"),
  session name bright yellow `1;93`.

### Environment tweaks learned
- **Remote Control on by default:** add `"remoteControlAtStartup": true` to
  `~/.claude/settings.json` (schema key; "Start Remote Control bridge automatically each
  session"). Takes effect next session start, not the running one. **No token cost** —
  the bridge is just a relay; tokens are spent only on actual turns, same whether driven
  from terminal or phone. Related keys: `isolatePeerMachines`, `autoUploadSessions`.
- **Keeping token usage down:** `/clear` is the bigger lever (wipes context; every turn
  re-sends history as input tokens) — use between unrelated tasks. `/compact` summarises
  and keeps going — use mid-task when the session gets long. Prompt caching already
  absorbs much of the repeated-context cost, so no need to compact constantly.

### Build / iterate workflow (unchanged, but re-confirmed)
- `cd ClaudeUsageMonitor && swift build` to check compilation, then **`./build_app.sh`**
  (installs the bundle to `/Applications/Usage.app`).
- **Must relaunch to pick up changes:** `pkill -f "Usage.app"; sleep 1; open /Applications/Usage.app`.
- Run as the **`.app` bundle**, never the raw binary (WKWebView cookie storage is keyed
  to the bundle id).

## Personal vs production builds (2026-12-03)

- `./build_app.sh` = **personal** (development) build, compiled with `-DPERSONAL_BUILD`, installed to /Applications.
  Only this build has: ~~⇧⌘N new Claude window~~ (moved out of Usage entirely, 2026-12-03, see below) (Accessibility + writing Claude's preferences — forbidden in the
  App Store sandbox), the phone-dashboard server on port 8731 (answers the LAN; its debug routes now answer
  only 127.0.0.1), the `--open-manual/--open-feedback/--open-settings` test switches, and ~~the temporary
  DEBUG · MENU BAR LOOK picker in Settings~~ (replaced by Presets for everyone, 2026-12-03), plus the loopback-only `/api/debug-usage-raw`, `/api/debug-cookies`, `/api/debug-sniff`. Labern: ⇧⌘N must never be removed, and never be in a published build.
- `./build_app.sh --production` = what customers get: none of the above is compiled in (verified with
  `strings` — no "New Session in New Window", no "claudefordesktop"). Signed into `dist/Usage.app`, not
  installed. Ship with `mac-release dist/Usage.app --out dist`.
- Network calls in production: claude.ai usage (the user's own session), Feedback (only when the user sends
  it), Sentinel (a breakage key + app/OS version to paradoxica.co.uk — no usage data). Declare both in the
  privacy policy / App Store labels.
- App Store precedent (checked 2026-12-03): at least seven Claude usage trackers are on the Mac App Store
  (e.g. ClaUse Bar, TokenWatch, Usage for Claude + ChatGPT); several sandboxed; the ones with Claude in the
  name carry "not affiliated with Anthropic". Signing in to claude.ai in a web view is still a grey area under
  Anthropic's Consumer Terms (automated access).

## ⇧⌘N moved out of Usage (2026-12-03)

The Claude "new window" shortcut is no longer part of Usage at all (no setting, no code, no Accessibility use).
Labern: "remove it from the app completely … make it a functionality on my computer personally and privately."
It lives on as a separate personal helper, `~/Desktop/Clean/claude-new-window/` (no UI, starts at login via a
LaunchAgent, bundle id com.labern.claude-new-window). Usage therefore needs no Accessibility permission, which
also simplifies the App Store version. Old settings files with `newClaudeWindowShortcut` still load (unknown
keys are ignored).

## Session 2026-12-03 — settings, CPU, menu bar presets, resets & credits

### How it works now (non-obvious)
- **Scanning is event-driven:** FSEvents (file events, 0.5 s latency) on `~/.claude/projects`, plus a 300 s
  safety-net scan. Read offsets persist in `~/Library/Application Support/ClaudeUsageMonitor/scan-offsets.json`;
  the first scan after launch *seeds* Recent Turns without counting their cost again. Before this, launch
  re-read ~619 MB and idle CPU sat at 3–12%; now idle is 0.0% (measured with `top`). He treats >1% idle as a bug.
- **Menu bar icon is cached** (`cachedIcon`); re-render only when percent/look/colour changes.
- **Settings window sizing:** measure off-screen with
  `NSHostingView(rootView: LiveSettingsView(monitor:, scrolls: false)).fittingSize`, debounced 60 ms on
  `monitor.$settings`; `hosting.sizingOptions = []`, `safeAreaRegions = []`, `window.setFrame` (not
  setContentSize); clamp to the screen and let the page scroll. Measuring *inside* the live window caused a
  resize loop (1028↔1076 pt at 100% CPU). Closes on Esc, ×, and app resign-active. Floating level.
- **Feedback/Manual windows** must be `.floating` too (Settings and the popover are), placed left of Settings
  or centred — otherwise they open underneath.
- **Menu bar looks** (`MenuBarLooks.swift`): every look is built from `menuBarText` split by the separator, so
  the Percentage / Last turn / Next session toggles apply to all looks. Presets = look + sensible toggles
  (`AppSettings.apply(preset:)`): Original, Two Tone, Compact, Two Tone Alternate, Ultra Minimalist.
- **Pie colour:** Legacy (thresholds) | Solid (one colour = `WheelPalette` at the tip, default) | Gradient
  (per-pixel conic via `WheelPalette.fillConic`). The Ring icon always uses the gradient.
  `drawConicGradient` is unavailable on macOS — hence per-pixel bitmaps.
- **Limit resets & credits:** `/api/organizations/{org}/usage?cedar_ember=1` (the query flag is what
  claude.ai/settings/usage sends; without it `cedar_ember` is null). Resets = `cedar_ember.grants[]`
  (`resets_left`, `ends_at`, `paused`, `clears`, `gives_back_weekly`): full reset clears `seven_day`; model
  ("Fable") resets give back weekly instead. Credits = `spend` (`used`/`limit` in minor units + exponent,
  `enabled`, `balance`). Also seen: `/prepaid/credits`, `/prepaid/bundles`, `/overage_credit_grant`. Parsers
  in `UsageCore/ResetsCredits.swift`; Sentinel check `usage-api-resets`. Most other codenamed top-level keys
  (amber_*, tangelo, …) are null for him.
- **Finding hidden endpoints:** personal build `curl 127.0.0.1:8731/api/debug-sniff` loads
  claude.ai/settings/usage in a hidden WKWebView (Usage's own sign-in), wraps `fetch`, returns every `/api/`
  call + 4 KB of each body and the page's reset/credit lines. curl to claude.ai directly gets 403 (Cloudflare).

### Gotchas & fixes
- `parseUsageDate` failed on whole-second times (`2026-12-10T22:00:00+00:00`); now falls back to
  `.withInternetDateTime`. The resets' `ends_at` comes that way.
- `ImageRenderer` (`Usage --render <dir>`) can't draw NSViewRepresentable (renders a yellow ⃠ box — the size
  slider) or ScrollView, hence `LiveSettingsView(scrolls: false)` for renders.
- Build in `$TMPDIR/usage-build`: iCloud xattrs on ~/Desktop break codesign ("resource fork, Finder
  information, or similar detritus").
- UI checks: **never** osascript/AX/screencapture (prompts him). Window bounds without permission:
  `CGWindowListCopyWindowInfo`; CPU: `top`/`sample`; visuals: the renderer.

### Design decisions this session (see DESIGN.md for the full spec)
- Choices are **underline words** (segmented hairline rolled back live: "looks terrible here"); on/off is
  **On | Off** words (capsule switch hated). Controls in one right-hand column.
- Presets: **two-column grid of dot + word cells, full width** ("a column of two, like it was before"); two
  right-aligned lines were "hideous".
- "Predicted token burn at" — exact wording, not "Runs out at".
- "New in Claude Code" watcher removed forever.
- Feedback/Manual live in the Settings title row (right, clear of the ×), not in the popover.
- Every ★★★★★ × PARADOX™ mark is a link (pointing hand + hover dim) — keep/undo still his call.
- Resets N + Credits X/Y under Weekly/Top Model; Settings › Developer › Developer mode (on by default).
- Ideas parked by him: "Time to take a rest?" at 100% (maybe, as a joke); user-picked wheel colours.

### Open items
- Out-of-usage bar doesn't yet mention an available reset. Encrypt local usage history on disk. App Store
  version (sandbox, folder access, listing, "not affiliated" line, real bundle id). Final menu bar look pick.
- Org move to github.com/PARADOXICALtd: plan done in a separate session; first five (Usage, Focus, Combray,
  hub, PARADOX HQ/OS) await his "go"; Combray must stop pulling updates from GitHub before going private.

## Performance pass (2026-12-03)
Measured before → after on 730 MB of transcripts (67 files):
- Launch: 10+ s CPU, 774 MB peak → 0.35 s, 56 MB (no cache: 3.8 s, 272 MB peak, most of it mapped file pages macOS can drop). Idle: 0–2.5% CPU, 22 MB.
- **Cause 1:** Insights read every transcript into a Swift String at every launch, split it, copied every line and searched each with `String.contains` (Unicode-aware, character by character). **Fix:** `UsageCore/LineScan.swift`: files are mapped, lines are found with `memchr`, filters use `memmem` on raw bytes, and only candidate lines (~2%) are decoded. Insights keeps per-file totals in `insights-cache.json` (0600, token counts only), keyed by size and date, so only changed files are read again.
- **Cause 2:** `parseUsageDate` built two or three ICU formatters per call (17k turns). **Fix:** a hand parser for the ISO 8601 shape, with shared formatters as fallback. `FastDateTests` checks it against Foundation to the microsecond.
- **Cause 3:** the tailer sent each turn to the main thread separately and re-sorted the recent list every time. **Fix:** `read(_:from:)` batches per file.
- **Bug fixed along the way:** the tailer used to move its read position to the end of the file even when the last line was half written, so a turn written mid-read was lost. It now stops at the last newline.
- The menu bar button is only set when its image or title actually changes, and refreshes from bursts of changes are merged into one. The turn "pulse" spin runs only when the icon is the pie, and is skipped under Reduce Motion. Before, it flashed a pie even with the Ring or Off chosen.
- Still known: `memmem` is the remaining cold-start cost (~0.7 s); the Legacy popover's teal dot uses a SwiftUI `repeatForever` while the popover is open (Legacy look only).
- Measure with `$TMPDIR/measure-usage.sh cold|warm` (kill, launch, 8 s of RSS + CPU time), then `top -l 6 -s 3 -pid <pid> -stats pid,cpu,mem`.

## Ideas for later
- **Tell me when to /compact** (Labern, 2026-12-05: "I keep running out and no one is telling me to /compact"). Usage already reads every transcript: it could see a conversation's context growing (input + cache tokens per turn) and say "This chat would save tokens with /compact" in the popover or as a notification, per session. Not built yet.

## Plans: Ultra, Max, Pro (2026-12-15)
- The plan comes from `GET /api/organizations/{org}` (same saved cookies as usage): `rate_limit_tier`
  ("default_claude_max_20x"), `analytics_subscription_plan` ("claude_max 20x"), `capabilities`. Fallback:
  the usage response's `cedar_ember.event_props.tier`. Parsed by `UsageCore/Plan.swift`; read at most every
  10 min (`refreshPlanIfDue`), stored in state.json as `plan`. Sentinel key `usage-api-plan`.
- Labern upgraded to Ultra on 2026-12-15 (~17:27Z: every limit reset at once, new weekly reset Mon 11:00,
  next charge 2027-01-15). But claude.ai still reported Max 20x and a live five-hour session (ticking 0→2%)
  afterwards. The app follows the server: any tier containing "ultra" → name "Ultra", no session.
- No-session plan (`hasSession` false: plan says so, or the usage response has no `five_hour`/session limit):
  the wheel and menu bar show the weekly %, labelled THIS WEEK; the column says "Week resets Mon 11:00";
  burn prediction runs over a 7-day window.
- Weekly used up (`weeklyExhausted`: weekly ≥ 100 and reset in the future): the wheel says "Mon 11:00 /
  RESETS", never 0%; the column says "Weekly limit reached" + time left; the menu bar says
  "Resets Mon 11:00"; the white out-of-usage bar appears even without a Claude Code limit event.
- `durationUntil` shows days past 24 h ("2d 4h").
- Renders: `Usage --render <dir>` → `usage-plan-*.png`.

## Work done elsewhere, and the menu bar's length (2026-12-17)

- Turns come only from `~/.claude/projects`. Chats, cloud sessions and the phone write nothing there, so on a plan
  without a session the turns list also shows what the week rose by beyond this Mac's turns (`ElsewhereUse.swift`).
  Source: `seven_day.utilization_precise` (tenths) and `seven_day_breakdown.rows` (whole percents, so the name of
  a stretch can arrive after the stretch: "Claude app" until then).
- **Menu bar: the switches decide** (Labern, 2026-12-17: "The app already has a switch. The user sets what they want to
  see"). "Fable out until …" follows Model Usage; no extra switch. One fixed wording, never smaller type. When macOS has
  no room for it all, parts come off the end (`menuBarCandidates`). `/api/status` → `menuBar`, `build`.
- **Place:** the item has an `autosaveName` and a first preferred position of 0; after that macOS keeps its place.
- **Main screen:** Weekly, then Top Model, always (Labern, 2026-12-17), also on a plan whose wheel is the week.
- **API Credits** (Settings › Developer, off by default; main screen below Credits, never the menu bar):
  `platform.claude.com/api/organizations/{org}/prepaid/credits`, `{org}` being the one with the "api" capability. claude.ai's
  session is refused there, so it has its own sign-in window and `console-cookies.json` (`APICreditsAPI.swift`).

## Sign-in windows (2026-12-18)

- The Console's sign-in page offers Google or email. "Continue with Google" opens a pop-up: `ConnectWindowController`
  must be the web view's `uiDelegate` and return a view from `createWebViewWith`, or the button does nothing.
- A menu bar app has no Edit menu, so ⌘V does nothing in a web view (the emailed code couldn't be pasted).
  `UsageMain.editingMenu()` supplies one; it is never visible.

## Updates without anyone at the Mac (2026-12-21)

- Every push to `feature/new-claude-window-hotkey` makes GitHub test and build Usage on a Mac
  (`.github/workflows/build-mac.yml`); the app is kept as `Usage.app.tgz` on branch `build/usage-app`.
  It is ad-hoc signed (no certificate on GitHub's Mac).
- Installing: unpack it over `/Applications/Usage.app` (rsync in place, keeps the sign-in).
- `UpdateWatcher` restarts Usage by itself within ~40 s of its program being replaced.
- `build_app.sh`: `USAGE_BUNDLE_ONLY=1` stops after building; it no longer fails on a Mac without a
  PARADOXICA certificate.

## The audit of 2026-12-21/22 (what was wrong, what was changed, how it was checked)

Labern: "Usage app has not been working well recently." Later, mid-audit: "STOP TAKING OVER THE SCREEN.
JUST MAKE THE APP WORK." So: **no keystrokes, clicks or screenshots on his Mac** unless he asks again.
Check through `http://127.0.0.1:8731/api/status` (`build`, `menuBar`), `state.json`, `fetch-log.jsonl`,
`swift test`, and `Usage --render`.

- **Menu bar title cut down and left cut down** (the main fault). macOS's purple recording light
  arrives beside Usage 67 pt wide and settles at 34. For those seconds Usage is under the notch, hidden,
  (a hidden item is parked with its left edge at 839…845, whatever hid it: its frame says NOTHING
  about the room). The app took one glimpse of "hidden" as "this width is too wide"
  and kept that until the front app changed: `[Ultra]` gone, or `[Ultra] 26.1%` alone with 120 pt of
  empty bar. Now (`AppDelegate.measure`): a hide is confirmed a second later; `tooWide` is dropped
  when the right edge moves, the front app or Space changes, or the Mac wakes; and it gets ONE second
  try after 8 s still (`tryWiderOnce`), because the light's arrival hides the title for a couple of
  seconds and then it fits again.
  **Do not read a right edge off a hidden frame.** Build 1a65f3d/e0b35c7 did ("a squeeze is measured,
  not remembered"): with a front app whose menus pass the notch the title flapped every 3 s between
  full-and-hidden and short-and-shown, for as long as that app was in front. Caught from
  `/api/status` (`hidden` true with `room` ≥ `needs`) minutes after installing.
- **Other apps' items to the LEFT of Usage** (MuMaster, 36 pt, appeared at about 00:30): the room was
  counted as if Usage were leftmost, so the full title was tried, hidden and cut down again at every
  front-app change. `widthOfItemsToTheLeft` reads the status items' positions from the window list
  (layer 25, positions only) and takes their width out of the room. `/api/status` reports
  `leftNeighbours`. To see the whole bar without a screenshot: CGWindowListCopyWindowInfo, layer 25.
  What is learned is also kept per front app for ten minutes (`learnedByApp`): forgetting it at every
  change of front app retried the full title each time the same app came forward again.
- **Burn prediction weeks out.** A Reset Token zeroed the week at 21:22 on the 21st; the pace was still
  spread over the whole week, so "Predicted token burn at Fri 15:26" meant mid-January while the truth
  was 04:37 the next morning, before the 11:00 reset. `Pace.swift`: `PaceBaseline` (kept in
  `SyncState.weekBaseline` / `sessionBaseline`), set when the figure falls by more than 1.5 within one
  window, found in the fetch log at launch for a week already under way (`adoptLoggedWeekReset`). The
  week's burn uses `weeklyPrecise`. Over six days away it shows a date ("14 Jan 02:18").
  Checked live: popover said 04:37 at 00:09:48 with 38.5% used; by hand, 04:37:49.
- **One clock style.** `.shortened` gives "2:18" in en_GB while `.hour().minute()` gives "02:18":
  every time of day now goes through `clockText`.
- **Settings and the popover.** The Settings window was reused where it first opened, while the menu
  bar item (and the popover hanging from it) moves; at Size 130% the popover covered the slider and
  every switch on the right. Now re-anchored on each open and whenever the popover comes over it.
  NOT watched on screen (he stopped the screen tests first).
- **Legacy on a plan without sessions** said "Session usage" over the week's figure with no reset time:
  now "Weekly usage", "Resets …" and the week's burn. NOT watched on screen.
- Checked and sound on 7153dde: the figures against claude.ai's raw response; every Settings control
  writes the right key and redraws the bar (5 presets, 3 icons, 3 pie colours, 4 separators, the
  everything-off fallback); API Credits opens the Console sign-in; the ⌘E hotkey with Chrome, Finder
  and Claude in front; 3 fetch failures in 2,043, all "offline".
- Left alone on purpose: the per-turn fetch (5 s cooldown; 338 requests in the busiest hour, no 429 in
  the log) because per-turn impacts depend on it; `[Ultra]` dropped first when room is short (his rule).
- macOS 26 notes: status items are hosted by Control Centre (the item's window belongs to its pid);
  a hidden item is parked at left ≈ 840 (its frame is no guide to the room); System Events' `frontmost` is wrong for an accessory app
  (`lsappinfo front` is right); a background Bash task on the Mac cannot post keystrokes.
- Two sessions worked on this branch at once that night (the other added `UpdateWatcher` and the GitHub
  build): fetch and rebase before every push.
