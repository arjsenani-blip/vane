#!/bin/zsh
# Assembles build/Vane.app from the SwiftPM executable and ad-hoc signs it.
# Incremental: if the binary, resources, plist and identity are unchanged since
# the last run, the existing signed app is kept. Prints one line; the full build
# log is in build/bundle.log (VERBOSE=1 streams it).
# Usage: scripts/bundle.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
APP=build/Vane.app
LOG=build/bundle.log
STAMP=build/.Vane.app.stamp
mkdir -p build
: > "$LOG"

quiet() {
  if [ "${VERBOSE:-0}" = "1" ]; then "$@" 2>&1 | tee -a "$LOG"; return ${pipestatus[1]}; fi
  "$@" >>"$LOG" 2>&1
}
if ! quiet swift build -c "$CONFIG" --product Vane; then
  grep -E "error:" "$LOG" | sort -u | head -20
  echo "Build failed (full log: $LOG)"; exit 1
fi
BIN_DIR=$(swift build -c "$CONFIG" --show-bin-path)
BUNDLES=("$BIN_DIR"/*.bundle(N))

# Everything that goes into the app, plus which identity it gets.
stamp=$( {
  echo "release=${VANE_RELEASE:-0}"
  shasum "$BIN_DIR/Vane" Resources/Info.plist Resources/Vane.entitlements Resources/AppIcon.icns(N) Resources/launch.m4a(N) | cut -d' ' -f1
  if (( ${#BUNDLES} )); then find "${BUNDLES[@]}" -type f -print0 | sort -z | xargs -0 shasum; fi
} | shasum | cut -d' ' -f1 )

if [ -d "$APP" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$stamp" ] && codesign --verify --strict "$APP" 2>/dev/null; then
  echo "Up to date $APP"; exit 0
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Vane" "$APP/Contents/MacOS/Vane"
# SwiftPM resource bundles (WebEngine js, ContentBlocking lists, …)
for b in "${BUNDLES[@]}"; do cp -R "$b" "$APP/Contents/Resources/"; done
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Development builds get their own identity (bundle ID, data folder, WebKit
# stores, Keychain items) so they can run beside the installed app safely.
# scripts/install.sh builds with VANE_RELEASE=1 for the real identity.
if [ "${VANE_RELEASE:-0}" != "1" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier app.aegis.browser.dev" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName Vane Dev" "$APP/Contents/Info.plist"
fi
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
[ -f Resources/launch.m4a ] && cp Resources/launch.m4a "$APP/Contents/Resources/"

# Sign with a real certificate when there is one: its designated requirement stays the same
# across builds, so Keychain access (the Vane Pass vault key) is approved once, not per build.
# Ad-hoc signatures pin to the cdhash, which changes every build. VANE_SIGN_IDENTITY overrides.
IDENTITY="${VANE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
quiet codesign --force --sign "${IDENTITY:--}" --timestamp=none --entitlements Resources/Vane.entitlements --options runtime "$APP"
echo "$stamp" > "$STAMP"
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
