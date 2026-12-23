<h1 align="center">Vane</h1>

<p align="center">
  A Mac browser that keeps your tabs down the side, blocks ads and trackers,<br>
  and has no telemetry.
</p>

<p align="center">
  <a href="https://github.com/arjsenani-blip/vane/releases/latest"><b>Download for macOS 15.4 or later</b></a>
</p>

<p align="center">
  <img alt="A Vane window: folders and tabs in a peach and lilac sidebar on the left, a Wikipedia article about rose windows on the right" src="docs/marketing/hero.png">
</p>

Vane is written in Swift and uses WebKit, the engine already on your Mac, so there is no second copy of Chrome to run. Its own process sits at about 40 MB when idle. With the same five sites open, all of Vane used about half the memory of Microsoft Edge ([measurements](docs/benchmarks.md)).

<table>
<tr>
<td width="50%" valign="top">
<img alt="Sidebar with an open folder, a closed folder and three grouped Wikipedia tabs" src="docs/marketing/folders.png">
<h3>Tabs that sort themselves</h3>
Tabs about the same thing gather into a folder. Links you open from a page line up under it, so you can see where each one came from. Tabs you leave alone go to sleep and give their memory back.
</td>
<td width="50%" valign="top">
<img alt="Command palette listing tab actions with their keyboard shortcuts" src="docs/marketing/palette.png">
<h3>One box for everything</h3>
<kbd>⌘</kbd><kbd>T</kbd> finds a tab, a page you visited or a search. <kbd>⌘</kbd><kbd>K</kbd> runs any command and shows its shortcut.
</td>
</tr>
<tr>
<td width="50%" valign="top">
<img alt="The Shelf at the bottom of the sidebar holding two pictures, a quote and a link" src="docs/marketing/shelf.png">
<h3>The Shelf <sub>coming in the next release</sub></h3>
Drag pictures, quotes, links and files off a page and keep them at the bottom of the sidebar until you need them. When it is empty, it is gone.
</td>
<td width="50%" valign="top">
<img alt="Reader mode showing an article title and pictures on a plain page" src="docs/marketing/reader.png">
<h3>Just the article</h3>
Reader mode removes everything except the words and pictures, and runs none of the page's scripts.
</td>
</tr>
</table>

### A colour for each space

Keep work, school and home in separate spaces, each with its own colours, cookies and logins. Swipe with two fingers to move between them.

<img alt="The same window in the dark Midnight theme" src="docs/marketing/dark.png">

### Private by default

- Ads and trackers are blocked from the first request, using EasyList and EasyPrivacy.
- Site lookups are encrypted, through Quad9 unless you pick another service.
- Passwords live in Vane Pass, an encrypted KeePass vault on your Mac that opens with Touch ID.
- There is no telemetry. Vane itself connects only for filter lists, site lookups, site icons, updates, extensions you install, and search suggestions, which you can turn off.

## Build and run

```sh
swift test                      # about 280 tests
scripts/bundle.sh release       # → build/Vane.app as "Vane Dev" (own data folder)
scripts/install.sh              # → /Applications/Vane.app (real identity)
scripts/bench-memory.sh         # idle footprint vs the 150 MB budget
scripts/bench-compare.sh        # Vane vs Chromium (Edge, throwaway profile)
```

Requires macOS 15.4+, Xcode 26+ (Swift 6).

## Faster and lighter than Chromium

Measured with the same 5 sites open (`docs/benchmarks.md`):

| | Vane | Microsoft Edge |
|---|---|---|
| Launch to first window | **0.6 s** | 1.0–1.3 s |
| Total memory, all processes | **666–752 MB** | 1,301–1,335 MB |
| Idle app process | **40 MB** | n/a |

## What works today

<details>
<summary>The full list, with how each part was checked (2026-11-11 and later)</summary>

| Area | Status | Evidence |
|---|---|---|
| Sidebar: favorites grid, pinned, Today, sleeping tabs, spaces | ✅ | Light and dark screenshots |
| Command palette (⌘K / ⌘T / ⌘L): tabs, history, favorites, commands, inline completion | ✅ | fzf V2 port; 20k candidates in 3–6 ms (release) |
| Local history: SQLite, frecency, FTS5 | ✅ | 23 tests |
| Ad and tracker blocking: EasyList + EasyPrivacy → 119,970 WebKit rules | ✅ | The Verge: third-party hosts went from 42 to 11, with no doubleclick, Amazon ads, Criteo, GTM or Facebook |
| Blocking from the first request at launch | ✅ | Compiled lists looked up by ID before tabs restore |
| Cosmetic filtering, tracking-parameter stripping | ✅ | Tests |
| Fingerprinting defenses (canvas/audio/WebGL noise, normalized hardware hints) | ✅ | Canvas hash stable within a site, different across sites and sessions |
| Tab hibernation (idle, memory pressure, manual) | ✅ | WebKit memory went from 751 MB to 300 MB when 4 of 5 tabs slept |
| App process memory | ✅ | 40 MB idle; 54–57 MB with 5 sites (budget 150 MB) |
| Spaces with separate cookies and logins | ✅ | httpbin: a cookie set in one space is absent in another |
| Two-finger swipe between spaces: live pages, velocity-matched spring, gradient cross-fade | ✅ | 0 dropped frames at 120 Hz; <0.5 ms main-thread per frame (`--swipe-benchmark`) |
| Per-space gradient themes with grain, 10 presets, automatic light/dark text | ✅ | Light and dark screenshots |
| Folders in Pinned (inline rename, line icons, collapse, drag in, context menu) | ✅ | Tests + screenshot |
| Graphing calculator: ⌘K → "desmos" opens Desmos in a split beside the page | ✅ | Plotted y=x² in a split next to Hacker News |
| Settings dashboard (Appearance live preview, Spaces gradient editor, Privacy, Tabs, Passwords, Extensions, Downloads) | ✅ | All panes rendered in light and dark |
| Vertical sidebar or Tabs on Top (View menu, ⌘K, or Settings) | ✅ | Screenshot |
| Rename / theme / icon / delete spaces (right-click a space chip, Settings, or ⌘K) | ✅ | |
| Library: downloads and media (⌥⌘J, or the tray button) | ✅ | Real downloads listed; media grid with thumbnails |
| Now playing: background audio/video mini player with play/pause and PiP | ✅ | Background track detected and controllable |
| Private windows (own space, non-persistent, never saved, reopened or listed elsewhere) | ✅ | `--private-test` |
| Reader mode (Readability + DOMPurify, script-free view with CSP) | ✅ | Screenshot |
| Find on page, downloads, session restore, archive of stale tabs | ✅ | |
| Vane Pass: encrypted KeePass (KDBX 4) vault, Touch ID to fill, show or copy, CSV import/export from Passwords, Safari, Chrome | ✅ | Vault, unlock and fill tests |
| Trails (links line up under their source tab) and automatic folders by subject | ✅ | Tests + screenshots |
| Autofill banner (fill / save / update) | ✅ | Live login form: detected, submitted, offered to save in < 1 ms |
| Strong password suggestions on sign-up forms; guided import from Apple Passwords | ✅ | Banner offered and filled password + confirm |
| Passkeys with Touch ID (Vane's own authenticator, ES256) | ✅ | webauthn.io: created a passkey after Touch ID |
| Automatic updates (daily check of GitHub releases, installs in place) | ✅ | Updater accepted a CI-built DMG |
| Passkeys from iCloud Keychain or your phone | ⏳ Needs Apple's entitlement; Vane's own passkeys work meanwhile | See below |
| DNS-over-HTTPS (Quad9 by default; Cloudflare, Mullvad) | ✅ | Connection reports show `dnsProtocol=https`; pages load through the proxy |
| Import everything from Arc: spaces with themes, emoji and nested folders, Today tabs, history, passwords, cookies, Web Store extensions; bookmarks from Chromium browsers and Safari | ✅ Tested on sample files | Arc isn't installed here, so it hasn't been tried on real Arc data. Split views come in as plain tabs; archived tabs and easels are skipped |
| Chrome Web Store extensions ("Add to Vane" on store pages, ⌘K → Add Extension) | ✅ MV3 via WebKit | uBlock Origin Lite installed from the store, loaded with no errors, popup works; Dark Reader loads; Bitwarden's background script fails |

</details>

## Apple Passwords: what's possible

- **Passkeys:** Vane has its own passkey authenticator: sites can create and use passkeys after Touch ID, stored on this Mac. Passkeys already in iCloud Keychain or on your phone work once Apple grants the `com.apple.developer.web-browser.public-key-credential` entitlement. Only the Account Holder of a paid Apple Developer organization can request it, at https://developer.apple.com/contact/request/macos-browsers-passkeys/. After approval, sign with Developer ID plus the provisioning profile, and WebKit handles WebAuthn natively. The Settings window shows the current status.
- **Saved iCloud Keychain passwords:** Apple offers no API for third-party browsers to read or write them. Chrome and Arc only get them through Apple's extension, which Apple allow-lists per browser. Vane keeps its own passwords in an encrypted vault on this Mac instead (the key is in the macOS Keychain), and imports them from the Passwords app (File → Import Passwords).
- **Verification codes from Messages and Mail:** macOS fills these system-wide. This hasn't been checked on a live site yet.

## How it was built

Research notes behind each decision are in `docs/research/`, design mockups (made with the stageshow skill) in `docs/design/` and `design/stageshow/examples/vane-*`. Two adversarial QA agents and a critical checker reviewed the app; their joint list is in `docs/qa-round1.md`.

## Architecture

See `CLAUDE.md` for the module map and rules. Every decision is backed by a research note in `docs/research/`.

## Known limits

- Extensions: WebKit's runtime supports MV3 and declarativeNetRequest, but not blocking `webRequest`, `offscreen`, `sidePanel`, `identity` or native messaging, so some extensions (e.g. Bitwarden) don't work yet. Extensions don't auto-update yet.

- WebKit can't intercept http/https requests, so blocking is declarative. 696 of 134k filters, such as procedural cosmetics and scriptlets, can't be expressed.
- Fingerprint defenses run in the page world and can be detected by scripts like CreepJS.
- Sites behave as they do in Safari, quirks included. A few sites misbehave when a non-Safari app identifies as Safari (Google Docs rendered its canvas at half resolution), so `SiteQuirks` adjusts the user agent for them.
- Ad-hoc builds change their code signature on every rebuild, so macOS may ask again for Keychain access.

> This repository previously held a Chromium/Helium-based prototype. It is preserved on the [`helium-archive`](../../tree/helium-archive) branch.

## Licenses

Readability (Apache-2.0), DOMPurify (Apache-2.0/MPL-2.0), and EasyList/EasyPrivacy (GPLv3 / CC BY-SA 3.0, shipped as data). See `Sources/ContentBlocking/Resources/lists/LICENSE-filter-lists.txt`.
