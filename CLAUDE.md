# Vane Browser

A privacy-first, keyboard-driven macOS browser with an original sidebar design (vertical tabs, spaces, command palette). Research behind every decision is in `docs/research/`; the design direction is in `docs/design/` (built with the `stageshow` skill, sources in `design/stageshow/examples/vane-*`).

## Stack (decided, see docs/research/02-stack.md)
- Swift 6 (strict concurrency), AppKit shell, SwiftUI only for leaf views (palette, settings, onboarding). Stock `WKWebView`. Deployment target **macOS 15.4**.
- SwiftPM is the source of truth. No checked-in `.xcodeproj`.
- No third-party Swift dependencies unless a module's spec says so. SQLite via the system `SQLite3` module.
- Bundled JS (Readability, DOMPurify) lives in `Sources/*/Resources/js/`, with licenses in `ThirdPartyNotices.md`.

## Layout
```
Package.swift
Sources/
  VaneApp/          executable: AppDelegate, menus, window controller, wiring
  BrowserCore/       models: Tab, Space, Profile; session store; hibernation policy (pure Swift, unit-tested)
  WebEngine/         WKWebView factory, per-profile WKWebsiteDataStore, navigation policy, hibernation executor
  ContentBlocking/   filter lists -> WKContentRuleList compile/cache, cosmetic scripts, tracking-param stripping
  Persistence/       SQLite wrapper, history + frecency + FTS5, bookmarks, encrypted-at-rest key handling
  Search/            fuzzy matcher (fzf V2 port), omnibox ranking
  Credentials/       Keychain password store, passkey authorization (entitlement-gated)
  ChromeUI/          Motion (one-shot animations, tab ripple), LineIcons, SpaceDots, sidebar (tabs, swipe between spaces, now playing), top tab bar, palette (SwiftUI), library, reader, tokens
  WebEngine/Extensions/  Chrome Web Store install (CRX verify/unpack), WKWebExtension host, tab/window adapters
Tests/<Module>Tests/ Swift Testing
scripts/             bundle.sh (assemble + codesign .app), bench-memory.sh, update-filters.sh
```

## Build & test
- `swift build` / `swift test` — must stay green.
- `scripts/bundle.sh [debug|release]` → `build/Vane.app` as **Vane Dev** (bundle ID `app.aegis.browser.dev`, data in `~/Library/Application Support/Vane Dev`): safe to run beside the installed app. Never run harness tests against the real identity.
- `scripts/install.sh` → real identity into /Applications; never quits a running copy.
- `scripts/release.sh [patch|minor|major|X.Y.Z] [--dry-run]` → cut a release when a few changes have landed: bumps `Info.plist`, tests, builds the DMG, commits, tags `vX.Y.Z`, pushes main + tag, `gh release create` with the DMG. Run from a clean `main`; `--dry-run` does everything but commit/tag/push/publish. Never run it for real without the user asking. `.github/workflows/release.yml` runs it (`patch --if-changed`) every 5 days and on manual dispatch; it skips when main has nothing new since the last tag, and skips the live Mullvad DoH test (`VANE_TEST_SKIP`). Output is a few lines; logs in `build/release.log` / `build/bundle.log`. `bundle.sh` / `make-dmg.sh` skip re-assembling, re-signing and re-imaging when nothing changed.
- Installed copies check `api.github.com/.../releases/latest` daily and offer Install and Relaunch (DMG verified for bundle ID, version and signature, swapped after quit) or the release page.
- `--swipe-benchmark` measures drag/release/keyboard paths (frame pacing needs the window visible; otherwise main-thread cost only).
- `scripts/bench-memory.sh` → idle footprint of the app process after launch + 10 s. **Budget: < 150 MB app process idle** (WebKit child processes reported separately).

## Rules
- **Zero telemetry.** The only network requests the app itself makes: filter-list updates (easylist.to, secure.fanboy.co.uk), DoH lookups to the chosen resolver, site favicons, and `clients2.google.com` / `clients2.googleusercontent.com` **only when the user installs an extension**, and the update check: `api.github.com/repos/arjsenani-blip/vane/releases/latest` once a day (toggle in Settings → About, skipped for Vane Dev unless `--force-update-check`), plus the release DMG from `github.com` / GitHub's asset CDN only when the user clicks Install. No analytics. Search suggestions (what's typed in the palette, sent cookieless to the chosen engine's OpenSearch endpoint) are on by default at the user's request (2026-11-12), toggle in Settings → Search, never in private windows. Default engine: Google.
- Glass (`NSGlassEffectView` / visual effect) only on palette and HUDs — never on tab rows or page content. The window frame and sidebar are solid space colours (the see-through frame was removed at the user's request, 2026-12-23). Respect Reduce Transparency / Reduce Motion / Increase Contrast.
- Design tokens in `ChromeUI/Tokens.swift` match `docs/research/05-design-language.md`; don't hard-code window radii.
- Anything requiring a restricted entitlement (passkeys) is behind a runtime availability check and degrades gracefully in ad-hoc builds.
- Keep hot paths (palette keystroke → results) under 16 ms; ranking work off the main thread except the in-memory pass.
- Commit locally per phase with descriptive messages; never push without the user asking.

## Known platform limits (don't fight them)
- iCloud Keychain passwords are not available to third-party browsers → own Keychain-backed manager + CSV import.
- No http/https request interception in WKWebView → blocking is declarative (`WKContentRuleList`, 150k rules/list).
- DoH goes through the in-app CONNECT proxy (`EncryptedDNSProxy`) set via `WKWebsiteDataStore.proxyConfigurations`; no HTTP/3 under a proxy, WebRTC UDP bypasses it.
- Extensions: WKWebExtension supports MV3 + declarativeNetRequest; no blocking webRequest, offscreen, sidePanel, identity, native messaging. Extensions are off in private windows unless granted.
- Debug harness: `Vane --snapshot out.png [--open URLs] [--eval JS] [--palette q] [--library] …` (see DebugSnapshot.swift) renders windows without screen-recording permission.
