#!/bin/bash
# Two kinds of build — the "environments":
#   ./build_app.sh               PERSONAL (development): Labern's own Mac. Compiled with
#                                PERSONAL_BUILD, so it has the personal-only features
#                                (⇧⌘N new Claude window, the phone dashboard server, test
#                                switches, debug pickers). Installed into /Applications.
#   ./build_app.sh --production  PRODUCTION: what customers get (DMG / App Store). Built
#                                WITHOUT PERSONAL_BUILD, so those features are not in the
#                                binary at all. Signed into dist/Usage.app; NOT installed
#                                over your own copy. Ship it with: mac-release dist/Usage.app
set -euo pipefail
cd "$(dirname "$0")"

MODE="personal"
[ "${1:-}" = "--production" ] && MODE="production"

VERSION="1.0.1"   # the one place the version is written

# Ship gate: a production build refuses while SHIP_BLOCKERS.md has an unticked item.
if [ "$MODE" = "production" ] && grep -q '^- \[ \]' SHIP_BLOCKERS.md 2>/dev/null; then
  echo "✗ Not shipping: SHIP_BLOCKERS.md still has open items:" >&2
  grep '^- \[ \]' SHIP_BLOCKERS.md >&2
  echo "  Fix them and tick them off ([x]) first." >&2
  exit 1
fi

if [ "$MODE" = "personal" ]; then
  swift build -c release -Xswiftc -DPERSONAL_BUILD
  BIN=".build/release/Usage"
else
  # Universal: Apple Silicon and Intel Macs in one program.
  swift build -c release --arch arm64 --arch x86_64
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Usage"   # the folder differs between Swift versions
  # Leak gate: a published build has no web server and no test switches in it.
  # 1.0.0 went out as the personal build, answering on port 8731 to anyone on
  # the same network. This stops that ever shipping again.
  LEAKS="$(strings -a "$BIN" | grep -E 'NWListener|/api/debug|/api/status|--open-manual|--open-settings|--open-feedback|--cycle-looks|Access-Control-Allow-Origin' || true)"
  if [ -n "$LEAKS" ]; then
    echo "✗ Not shipping: the production program contains personal-build code:" >&2
    echo "$LEAKS" | sort -u | head -20 >&2
    exit 1
  fi
  ARCHS="$(lipo -archs "$BIN")"
  case "$ARCHS" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "✗ Not shipping: expected a universal program, got: $ARCHS" >&2; exit 1 ;; esac
fi
echo "› $MODE build"

# Assemble the bundle outside the Desktop: iCloud's file provider keeps adding
# Finder attributes to anything in a synced folder, and codesign refuses a
# bundle that has them ("resource fork … detritus not allowed").
APP="${TMPDIR:-/tmp}/usage-build/Usage.app"
rm -rf "$APP"
mkdir -p "$(dirname "$APP")"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/Usage"

if [ -f "icon/AppIcon.icns" ]; then
  cp "icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

cp Resources/paradox-lockup.svg Resources/paradox-horizontal.svg "$APP/Contents/Resources/"
cp MANUAL.md "$APP/Contents/Resources/MANUAL.md"   # the Manual, written by Labern

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Usage</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.claudeusagemonitor</string>
    <key>CFBundleName</key>
    <string>Usage</string>
    <key>CFBundleDisplayName</key>
    <string>Usage</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
# Which commit this is, shown at 127.0.0.1:8731/api/status.
/usr/libexec/PlistBuddy -c "Add :UsageCommit string $(git rev-parse --short HEAD 2>/dev/null || echo unknown)" "$APP/Contents/Info.plist"

# Sign with a real certificate from the keychain when there is one, so the
# app's identity stays the same from build to build. macOS ties permissions
# (Accessibility, for the ⇧⌘N hotkey) to that identity: with ad-hoc signing
# every rebuild is a "new" app and the permission has to be granted again.
# Auto-detected, never hardcoded. Order: Developer ID, then an Apple
# Development certificate (the company's first), then ad-hoc.
BUNDLE_ID="com.local.claudeusagemonitor"
# codesign refuses a bundle whose files carry extended attributes (Finder
# info, provenance) — "resource fork … detritus not allowed". Strip them.
xattr -cr "$APP"
IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null)"
DEV_ID="$(echo "$IDENTITIES" | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)"
APPLE_DEV="$(echo "$IDENTITIES" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | { grep -i paradoxica || true; } | head -1)"
if [ -z "$APPLE_DEV" ]; then
  APPLE_DEV="$(echo "$IDENTITIES" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)"
fi

if [ -n "$DEV_ID" ]; then
  codesign --force --options runtime --timestamp --sign "$DEV_ID" --identifier "$BUNDLE_ID" "$APP"
  echo "› signed with Apple Developer ID — trusted, notarizable"
elif [ -n "$APPLE_DEV" ] && { codesign --force --sign "$APPLE_DEV" --identifier "$BUNDLE_ID" "$APP" \
    || { sleep 2; codesign --force --sign "$APPLE_DEV" --identifier "$BUNDLE_ID" "$APP"; }; }; then
  # Tried twice, errors shown: a busy keychain can fail the first attempt, and
  # silently dropping to ad-hoc would throw away the Accessibility grant.
  echo "› signed with Apple Development certificate — stable identity"
else
  echo "› ad-hoc signing (no certificate found; permissions reset on every build)"
  codesign --force --sign - "$APP"
fi

echo "Built $APP"

# USAGE_BUNDLE_ONLY=1: stop at the built bundle (GitHub's Mac builds it this way; it's
# installed on Labern's Mac from there).
if [ "${USAGE_BUNDLE_ONLY:-}" = "1" ]; then exit 0; fi

if [ "$MODE" = "production" ]; then
  mkdir -p dist
  rm -rf dist/Usage.app
  ditto "$APP" dist/Usage.app
  echo "Production build: dist/Usage.app (not installed). Release it with: mac-release dist/Usage.app --out dist"
  exit 0
fi

# Install into /Applications (falls back to ~/Applications) so Spotlight
# indexes it under the name "Usage" and it can be launched from there.
INSTALL_DIR="/Applications"
if [ ! -w "$INSTALL_DIR" ]; then
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi

# Kill the currently-running installed copy (if any) before replacing it.
pkill -f "$INSTALL_DIR/Usage.app/Contents/MacOS/Usage" 2>/dev/null || true

# Update IN PLACE rather than rm -rf + cp -R. WKWebView's persistent cookie
# storage is sensitive to the bundle directory's on-disk identity, not just
# CFBundleIdentifier — deleting and recreating the .app on every build was
# silently wiping the login session each time. rsync overwrites file
# contents without replacing the top-level directory entry itself.
mkdir -p "$INSTALL_DIR/Usage.app"
rsync -a --delete "$APP/" "$INSTALL_DIR/Usage.app/"

# Nudge Spotlight to re-index it immediately instead of waiting for its own schedule.
mdimport "$INSTALL_DIR/Usage.app" 2>/dev/null || true

# Icon caches are aggressive — force a refresh so the new icon shows up now
# instead of after a reboot.
touch "$INSTALL_DIR/Usage.app"
killall Dock 2>/dev/null || true

echo "Installed to $INSTALL_DIR/Usage.app"

open "$INSTALL_DIR/Usage.app"
