# Weather Wallpaper (Electron)

An always-on live desktop background: looping video, a live local weather
overlay, and an optional 5-panel browser wall that auto-runs search
queries — all sitting on the desktop layer, behind your icons, never
stealing focus or responding to input by disappearing (this is a
wallpaper, not a screensaver — it's visible continuously, not just when
the machine goes idle).

## The honest caveat, up front

There is no single "Linux desktop wallpaper API." What actually happens
depends heavily on your window manager and whether you're on X11 or
Wayland:

- **Lighter X11 window managers** (Openbox, XFCE, many i3/tiling setups)
  generally honor Electron's `type: 'desktop'` window hint out of the box
  — this is what `main.js` uses, and it's the first thing to try.
- **GNOME and KDE Plasma** manage their own desktop/icon layer more
  tightly and don't reliably let an arbitrary app claim the background,
  even with that hint set. If the window shows up on top of everything
  instead of behind your icons, this is why.
- **Wayland** (increasingly the default on GNOME/Fedora/Ubuntu) has no
  standard protocol letting an ordinary client claim the background layer
  at all. Only a couple of compositors (Sway, Hyprland) support a
  background-layer protocol (`wlr-layer-shell`), and Electron doesn't
  implement it. A from-scratch Electron wallpaper is realistically an X11
  (or XWayland-tolerant) thing today.

If the native approach doesn't sit correctly on your setup, use
`linux/xwinwrap-launch.sh` instead (below) — that's the trick most
existing Linux "live wallpaper" tools actually rely on.

## Running it

```bash
npm install
npm start
```

No separate Electron install is needed — `npm install` downloads the exact
Electron binary this project needs straight into `node_modules`, and
`npm start` runs it (via `scripts/launch-both.js`, which spawns the
wallpaper and the kiosk cluster as two separate processes — see "Kiosk
browsers" below for why). The Linux launch scripts
(`linux/xwinwrap-launch.sh`, `linux/native-launch.sh`,
`linux/install-autostart.sh`) reference that same local copy's real
binary directly (`node_modules/electron/dist/electron`) rather than
assuming a global `electron` command is on your `PATH` — a plain `npm
install` never puts one there, so don't try to `apt install electron` or
similar; it isn't needed and isn't how this is meant to run.

The wallpaper automatically selects one of four weather-matched looping
videos from `assets/weather/` based on the current local weather
(see **Weather videos** below). The screen is never black: on startup the
last-known condition is restored from localStorage (falling back to
`cloudy.mp4`) before any network call is made.

**Emergency exit: `Ctrl+Alt+Q` always quits the app immediately**, no
matter what's on screen or which window (if any) has focus. This matters
because, especially via `xwinwrap`, it's possible for this app to end up
genuinely covering the entire screen with nothing else reachable —
keyboard shortcuts registered through Electron's `globalShortcut` API are
caught before any window gets them, so this works even then. Not
something a customer would stumble into by accident, but worth knowing
about while testing placement on a new machine, and worth reconsidering
(or changing the combo) before this goes into real unattended production
use, if a "hidden exit" isn't something you want customers to ever be
able to find.

If you eventually want this running on a machine without Node/npm
installed at all — a real deployment rather than a dev/test setup —
`npm run build:linux` (via `electron-builder`, already configured in
`package.json`) bundles Electron and the app together into a single
self-contained AppImage. That file runs on its own; nothing needs
installing on the target machine beforehand.

## Font

The weather overlay (temperature, condition, city) uses Apercu,
loaded from `assets/fonts/Apercu.otf` via an `@font-face` rule in
`index.html`. It only applies to text this app directly controls — the
overlay text, not the browser wall's four search panels, since those load
actual DuckDuckGo pages (someone else's HTML/CSS) rather than content this
project renders itself. There's no way to force a font onto a separate
website's own page content.

## Location and weather

- Location comes from IP geolocation (`ip-api.com`), not the browser's
  `navigator.geolocation` — a background app has no user present to grant
  a location permission prompt. The result is cached in memory and only
  refreshed every 6 hours; weather itself still refreshes every 15 minutes.
- Weather comes from Open-Meteo (`api.open-meteo.com`), free and no API
  key needed. Refreshes every 15 minutes (`renderer.js`).

## Weather videos

Four looping 1920×1080 videos live in `wallpaper/assets/weather/`:

| File | WMO code range | Notes |
|---|---|---|
| `sunny.mp4` | 0, 1, 2 | Clear / mostly clear / partly cloudy |
| `cloudy.mp4` | 3, 45, 48 | Overcast, fog; also night fallback and unknown codes |
| `rain.mp4` | 51–67, 80–82, 95–99 | Drizzle, freezing drizzle, rain, freezing rain, showers, thunderstorms |
| `snow.mp4` | 71–77, 85, 86 | Snow, snow grains, snow showers |

**Night rule:** WMO codes 0–2 (sunny bucket) revert to `cloudy.mp4` when
`is_day === 0` in the Open-Meteo response. The function `applyNightRule()`
in `renderer.js` is isolated so a dedicated night video can replace it later.

**Anti-flapping:** after the first successful fetch, the video only switches
when two consecutive 15-minute polls agree on a new condition that differs
from the current one.

**Startup:** the last condition is persisted in `localStorage` and restored
immediately on load, before any network call. The fallback when nothing is
cached is `cloudy`.

**Testing overrides (env vars passed via `main.js` → `loadFile` query):**

| Variable | Effect |
|---|---|
| `WALLPAPER_FORCE_WEATHER=sunny\|cloudy\|rain\|snow` | Skip the weather decision; always show that video |
| `WALLPAPER_LOCATION="lat\|lon"` | Use these coordinates instead of ip-api |

```bash
WALLPAPER_FORCE_WEATHER=snow bash linux/relaunch.sh
WALLPAPER_LOCATION="35.6762|139.6503" bash linux/relaunch.sh  # Tokyo
```

**Re-encoding future videos** — to match the encoding of the existing files:

```bash
ffmpeg -i input.mp4 -an -c:v libx264 -profile:v high -pix_fmt yuv420p \
  -preset slow -crf 23 -maxrate 3M -bufsize 6M -g 48 -r 24 \
  -movflags +faststart wallpaper/assets/weather/<condition>.mp4
```

Requirements: 1920×1080, H.264 High, 24 fps, no audio, loop-clean
(first and last frames should match; verify with `ffmpeg -lavfi psnr`
— target ≥ 38 dB). Average bitrate will typically land around 1 Mbps.

## Getting it to actually sit behind your icons

**Try first — native (`main.js` does this already):** `type: 'desktop'`,
`focusable: false`, and an always-on-top level of `'desktop'` (the lowest
level, not the highest — the opposite of what you'd want for something
meant to float on top). Just run `npm start` and see where it lands.

**If that doesn't work — `xwinwrap`:** run `bash linux/xwinwrap-launch.sh`.
It launches Electron wrapped by `xwinwrap`, a small X11 utility that
creates a placeholder window pinned to the desktop layer and reparents
your app's window into it. It isn't packaged in every distro's repos —
the script's comments have the build-from-source steps if `apt`/your
package manager doesn't have it. This is X11-only in practice; under
Wayland it depends on XWayland tolerance and isn't guaranteed.

**Autostart at login:** `bash linux/install-autostart.sh` installs an XDG
autostart entry (`~/.config/autostart/weather-wallpaper.desktop`), which
works the same across GNOME, KDE, XFCE, etc. Pass `--xwinwrap` to have it
launch through `xwinwrap-launch.sh` instead of Electron directly:

```bash
bash linux/install-autostart.sh --xwinwrap
```

**On Mint Cinnamon with X11** (confirmed via `grep EDITION
/etc/linuxmint/info` and `echo $XDG_SESSION_TYPE`): use the `--xwinwrap`
flag above. Cinnamon's compositor generally ignores the native `type:
'desktop'` hint, but X11 means `xwinwrap` itself is fully usable. Install
its build dependencies and `xdotool` first — see the comments at the top
of `linux/xwinwrap-launch.sh` for the exact `apt` packages and the
build-from-source steps.

**Known xwinwrap crash on Mutter/Muffin-family compositors (GNOME,
Cinnamon):** `xwinwrap -ov -fs ...` can fail with `X Error of failed
request: BadMatch (invalid parameter attributes)`. This happens because
these compositors run an invisible, full-screen `InputOnly` "guard
window" that xwinwrap's desktop-window detection can mistake for a real
window to reparent into — and creating a normal window as a child of an
`InputOnly` one is always a `BadMatch` per the X11 protocol, no exceptions.
`linux/xwinwrap-launch.sh` already omits `-fs` (redundant with the
explicit `-g` geometry it passes) since that combination is what tends to
trigger it, but if you still hit this crash, the real fix is patching
xwinwrap itself to skip `InputOnly` windows while searching:

```bash
cd ~/xwinwrap   # wherever you built it from source
sed -i 's/if (attrs.map_state != 0 && ((attrs.width == display_width/if (attrs.map_state != 0 \&\& attrs.class != InputOnly \&\& ((attrs.width == display_width/' xwinwrap.c
make && sudo make install
```

## Restarting after you change the code

Two ways to (re)launch, depending on whether the app is already running:

- **A double-clickable launcher** — run `bash linux/install-desktop-launcher.sh`
  once to add an icon to the Cinnamon menu (and your Desktop, if you have
  one). Clicking it kills any already-running instance and starts fresh
  with whatever code currently exists in the folder — so the flow after
  every `git pull` is just: pull, then click the icon. No terminal needed
  for routine updates once this is installed. (Nemo may treat a
  newly-placed Desktop icon as untrusted the first time — if double-clicking
  does nothing, right-click it once and choose "Allow Launching".)
- **Manually from a terminal** — `bash linux/relaunch.sh` does the same
  kill-then-relaunch, or `bash linux/xwinwrap-launch.sh` directly if you
  know nothing else is currently running.

Either way, `git pull` only updates the files on disk — it does not
restart whatever's already running. You always need one of the two
relaunch steps above afterward to actually see the new code, visuals, or
animations on screen. (`npm install` is also needed again, but only if the
update changed `package.json` — a new dependency or an Electron version
bump — not for ordinary code/asset changes.)

**Safety exit while testing:** `Ctrl+Alt+Q` always force-quits the app
immediately, regardless of what's on screen or what has focus — useful
since a placement/layering issue can otherwise leave the app genuinely
covering the entire display with nothing else reachable.

## Kiosk browsers (5-panel interactive cluster)

`kiosk-browsers.js` creates five independent, movable browser windows arranged
in a pinwheel cluster on the primary display: one larger hub panel and four
corner panels. **These are separate, ordinary, focusable windows from the
wallpaper** — not embedded in it — because a true wallpaper window (`main.js`,
`type: 'desktop'`, `focusable: false`) fundamentally cannot receive clicks or
keyboard input; that's not a limitation of this code, it's how window managers
treat that layer.

Each panel window is **opaque** (`backgroundColor: '#1a1a1a'`) rather than
transparent, so no compositor is required on the host. Each one has a 28 px
drag strip (`kiosk-handle.html`) across the top: customers can grab it to
reposition any panel anywhere on screen. An 18 × 18 px **resize grip**
(`kiosk-resize-grip.html`) sits in each panel's bottom-right corner: customers
can drag it to make a panel larger or smaller. A **Reset** button in the drag
strip snaps the panel back to its home position **and** restores its original
size. If `RETURN_HOME_WHEN_IDLE` is true (the default), panels also return home
(size and position) automatically when their inactivity timer expires. After
any drag, each panel is clamped so at least `MIN_VISIBLE_PX` (120 px by
default) of the strip remains horizontally visible and the strip stays fully on
screen vertically — so a customer can always grab it again.

**It's also a separate *process*, not just a separate window** —
`kiosk-main.js` is its own Electron entry point, launched alongside
`main.js` rather than from inside it. This isn't just tidiness: on a
Mint Cinnamon test machine (a NucBox5), running the kiosk window and the
wallpaper window out of one Electron process, then wrapping that whole
process with `xwinwrap` (see the Cinnamon section below), reliably killed
the entire process — silently, exit status 0 — the instant the kiosk
window was created alongside the wallpaper window. `xwinwrap` was built
around single-window apps like `mpv`; handing it a process that opens a
second, differently-sized top-level window right after the first isn't
something it tolerates. Splitting the kiosk cluster into its own process
(`kiosk-main.js`) sidesteps this: `xwinwrap` only ever wraps `main.js`
(wallpaper, one window), and the kiosk process launches normally,
unwrapped, alongside it — see `linux/xwinwrap-launch.sh` and
`linux/native-launch.sh`, which start both. `npm start` does the same via
`scripts/launch-both.js` for Mac/dev. Set `ENABLE_KIOSK=0` before any of
these to skip the kiosk process (handy for isolating wallpaper-only
issues, which is how this crash was originally tracked down). Since the
two are separate OS processes, the `Ctrl+Alt+Q` safety-quit (below) is
coordinated between them via small PID files (`process-pair.js`) so it
still quits both together.

**All 5 panels behave identically, and the behavior is idle vs. active,
not decorative vs. interactive.** Left alone, each panel cycles through
kid-friendly DuckDuckGo search results pages.  The moment a customer
clicks, types, drags, or resizes a panel, it stops and becomes their
browser until they've been idle for `INACTIVITY_TIMEOUT_MS` (120 s by
default), at which point auto mode resumes.

**Auto mode — search → result → search loop** (`kiosk-browsers.js` — `startBrowsingLoop`):

Auto mode alternates between DuckDuckGo results pages and individual result
pages.  Audio is muted while a panel is in auto mode and unmuted the moment a
customer takes over.

1. `doSearch` navigates the panel to `buildSearchUrl(term)` — DuckDuckGo's
   plain HTML endpoint with `&kp=1` (strict SafeSearch).  If a cached copy of
   the previous results page exists for this panel it is shown immediately while
   the live search loads.
2. Once loaded (`onSearchPageReady`), the panel auto-scrolls via
   `window.scrollBy` (no wheel events fired — cannot trigger the customer-
   activity detector).  The scroll speed is picked randomly between
   `SCROLL_SPEED_MIN_PX_S` (200 px/s) and `SCROLL_SPEED_MAX_PX_S` (450 px/s)
   for each page.  The safety-net ceiling is randomized between
   `SEARCH_INTERVAL_MIN_MS` (35 s) and `SEARCH_INTERVAL_MAX_MS` (60 s) so
   panels drift apart and avoid hitting DDG in sync.
3. When scrolling reaches the bottom (or the dwell cap fires), `onSearchBottom`
   runs.  It collects links via `a.result__a`, `.result__title a`, and
   `a.result-link` (de-duplicated), skips any inside `.result--ad` or
   `.badge--ad`, unwraps DDG `/l/` redirects, and applies `AUTO_LINK_POLICY`.
   With the default `'allowlist'` policy, only links from `ALLOWED_DOMAINS`
   are eligible.  After also dropping any URL already in `ps.recentResultUrls`
   (max 20), one link is picked at random.  If DDG returns a bot-challenge page
   (detected by absence of `.result` elements plus a form or challenge text),
   `scheduleRetry` is called with reason `'ddg-challenge'` instead of hammering
   DDG again immediately.
4. The chosen anchor is briefly highlighted with an orange outline and scrolled
   into view (`RESULT_HIGHLIGHT_MS` ≈ 600 ms), then the panel loads the target
   URL directly via `webContents.loadURL` (bypassing will-navigate).
5. Once the result page loads (`onResultPageReady`), the panel scrolls it the
   same way.  The dwell ceiling is randomized between `RESULT_DWELL_MIN_MS`
   (15 s) and `RESULT_DWELL_MAX_MS` (35 s).  When scrolling reaches the
   bottom, the panel calls `doSearch` with the next keyword and the cycle
   repeats.
6. If no eligible links are found (all filtered by policy, ads, or
   `recentResultUrls`), or if `FOLLOW_RESULT_PROBABILITY` causes a skip, the
   panel goes straight to `doSearch`.
7. Result pages are **never** written to the DDG cache.  Load failures and
   timeouts on result pages skip `scheduleRetry` entirely — a broken
   third-party site does not slow down DDG searches.

**Navigation guard in auto mode** (`will-navigate`): behaviour depends on the
current `ps.autoPhase`.

- **Search phase** (`autoPhase === 'search'`): any page-initiated navigation
  whose hostname is not `duckduckgo.com` or a subdomain is blocked.  This
  covers meta-refresh, JavaScript `window.location` assignments, and any
  script the results page might trigger.
- **Result phase** (`autoPhase === 'result'`): page-initiated navigations
  (redirects, http→https upgrades, meta-refresh) are allowed only if they
  pass `AUTO_LINK_POLICY`; everything else is blocked.
- `webContents.loadURL()` calls from the main process are always exempt —
  `will-navigate` does not fire for programmatic main-process loads.

A first-click race exists where `will-navigate` fires in the main process
before the renderer's `panel-activity` IPC arrives (async channel vs.
synchronous navigation dispatch).  The guard rescues this: if a trusted input
was recorded within `FIRST_CLICK_GRACE_MS` (1500 ms), the panel is treated as
already active.  This only affects genuine user clicks -- page-initiated
navigations with no recent input are still blocked.

**Customer (active) mode** -- `BROWSING_POLICY` controls what customers can
reach:

- `'open'` (default): any `http`/`https` URL is allowed **except** hosts in
  `BLOCKED_DOMAINS`.  Customers can click search results and browse freely.
- `'allowlist'`: only hostnames in `ALLOWED_DOMAINS` are permitted.

Non-`http(s)` schemes (`file:`, `javascript:`, `chrome:`, etc.) are always
blocked regardless of policy.

**SafeSearch enforcement**: any navigation to a DuckDuckGo search URL (whether
triggered by auto mode or a customer typing a query) must carry `kp=1`.  If
`kp=1` is absent or different, the navigation is cancelled and reloaded with
`kp=1` added.

**New-tab links** (`window.open`, `target="_blank"`): new windows are never
opened.  In active mode the requested URL is loaded in the same panel if it
passes the browsing policy; in auto mode the link is silently ignored.

**Back button**: the handle strip shows a Back button (left of Reset) that is
enabled whenever the panel's navigation history has an entry to go back to.
Clicking Back counts as customer activity (resets the idle timer) and uses
`webContents.navigationHistory.goBack()` (Electron 31 API).

**Blocked navigation**: when a navigation in active mode targets a blocked host
(in `BLOCKED_DOMAINS`) or a non-http scheme, it is silently cancelled: the
panel stays on its current page, no blocked-site page is shown, and the attempt
is only logged to the console.  The same applies to `window.open` and
`target="_blank"` links that do not pass `BROWSING_POLICY`, and to URLs typed
into the address bar that do not pass policy.

**Error pages**: in active mode (a customer is using the panel), three events
cause the panel to replace its content with a simple friendly page (white
background, one line of text, a hint to use the Back button):

- `did-fail-load` on the main frame: "This page couldn't be loaded."
- `render-process-gone` on the panel BrowserView: "This page stopped working."
- `will-download` (a link triggers a file download): "Downloads aren't
  available on this computer."

In auto mode these events are handled silently (the loop retries or skips the
URL), so the error page is never shown to customers browsing in auto mode.
Downloads blocked in auto mode are silently logged and the URL is blacklisted
for the rest of the session.

**Activity detection:** `kiosk-preload.js` checks `event.isTrusted` before
sending `panel-activity` IPC, so programmatic scroll via `executeJavaScript`
can never look like customer activity.  Real customer clicks/typing still
stop the loop instantly.

**Tunables** (`kiosk-browsers.js` top section):

| Constant | Default | Effect |
|---|---|---|
| `SEARCH_INTERVAL_MIN_MS` | 35 s | Minimum random safety-net cap per search results page |
| `SEARCH_INTERVAL_MAX_MS` | 60 s | Maximum random safety-net cap per search results page; bottom detection usually fires first |
| `MIN_SEARCH_INTERVAL_MS` | 5 s | Per-panel floor between consecutive searches; prevents hammering DDG when a page is very short |
| `BOTTOM_HOLD_MS` | 300 ms | Brief pause after reaching page bottom before the next search |
| `FOLLOW_RESULT_PROBABILITY` | 1.0 | Chance of clicking a result after each search scroll; set < 1 to mix in plain search-only cycles |
| `RESULT_DWELL_MIN_MS` | 15 s | Minimum random dwell cap per result page |
| `RESULT_DWELL_MAX_MS` | 35 s | Maximum random dwell cap per result page; bottom detection usually fires first |
| `RESULT_LOAD_TIMEOUT_MS` | 12 s | Watchdog for result page loads; on expiry skips to the next search without backoff |
| `RESULT_HIGHLIGHT_MS` | 600 ms | How long the chosen result anchor is highlighted before navigation begins |
| `AUTO_LINK_POLICY` | `'allowlist'` | `'allowlist'` = only `ALLOWED_DOMAINS` (default, strictest); `'allowlist-preferred'` = prefer `ALLOWED_DOMAINS`, fall back to `isPassesPolicy`; `'browsing'` = `isPassesPolicy` only |
| `SCROLL_SPEED_MIN_PX_S` / `SCROLL_SPEED_MAX_PX_S` | 200 / 450 px/s | Random scroll speed picked fresh for each page |
| `SCROLL_STEP_MS` | 250 ms | Main-process bottom-check interval; `SCROLL_STEP_PX` (80 px) is the per-tick accumulator cap used when in-page measurement is unavailable |
| `INACTIVITY_TIMEOUT_MS` | 120 s | Idle time before auto mode resumes after a customer |
| `INITIAL_LOAD_STAGGER_MS` | 300 ms | Delay between each panel's first search at launch |
| `ACTIVE_SCALE` | 1.25 | How much larger an active panel grows (fraction of its home size) |
| `ACTIVE_ANIM_MS` | 220 ms | Duration of the enlarge/shrink tween |
| `BROWSING_POLICY` | `'open'` | Controls active (customer) mode: `'open'` allows all http/https except `BLOCKED_DOMAINS`; `'allowlist'` restricts to `ALLOWED_DOMAINS` |
| `BLOCKED_DOMAINS` | (10 sites) | Hosts blocked in active `'open'` mode |
| `ALLOWED_DOMAINS` | (34 sites) | Hosts allowed in active `'allowlist'` mode and the only tier for `AUTO_LINK_POLICY = 'allowlist'` |
| `AD_BLOCKING_ENABLED` | `false` | Set to `true` to enable the ad/tracker request blocker on all panels |
| `COOKIE_AUTO_ACCEPT_ENABLED` | `true` | Auto-dismiss cookie consent banners via `kiosk-cookie-consent.js` in every panel |
| `AUTO_ERROR_BLOCK_ENABLED` | `true` | Skip domains that repeatedly serve error/gate pages in auto mode; set to `false` to disable |
| `BUSY_CURSOR_DELAY_MS` | 3000 ms | How long a panel must keep loading in active mode before the busy spoon cursor appears |
| `FIRST_CLICK_GRACE_MS` | 1500 ms | Grace window for rescuing first-click IPC race in auto mode |
| `SEARCH_TERM_GROUPS` | 9 groups (138 terms) | Topic groups cycled during auto mode; each group carries approved domains for site: query filtering |

**Known bug (fixed): kiosk windows silently garbage-collected — process
alive, nothing on screen.** After the process split above, `kiosk-main.js`
still called `createKioskWindow()` without keeping its return value:
`createKioskWindow();`. That return value (the `BrowserWindow` instance, or
now the array of five instances) was the *only* thing in the whole JS object
graph pointing at those windows — the `BrowserView` panels attached to each
stay alive separately via the idle-rotation timers and the `ipcMain` activity
listener, but nothing kept the window objects themselves referenced.
Electron's docs are explicit that a `BrowserWindow` with no surviving JS
reference gets destroyed automatically by V8's garbage collector, with no
error and no crash. Once that happened (empirically, anywhere from a couple
seconds to under a minute after launch — inconsistent, since GC timing isn't
deterministic), the kiosk windows vanished. It didn't take the process down
with it, though: `window-all-closed` in `kiosk-main.js` is a deliberate
no-op (the app is meant to run indefinitely), so the process just sat there
alive and idle forever afterward. That combination — confirmed via `ps aux`
that both processes were genuinely running, yet the kiosk cluster was never
visible on screen, on a NucBox5 running Mint Cinnamon — is what made this
one hard to pin down. Fixed by keeping all five windows in a module-level
`panelWindows` Map inside `kiosk-browsers.js` (entries removed only on each
window's own `'closed'` event), so the fix holds regardless of whether
callers remember to keep the return value too — `kiosk-main.js` also keeps
the returned array in `kioskWindows`, belt-and-suspenders. If a future
rewrite drops the module-level Map, this exact symptom — processes alive in
`ps aux`, nothing rendered, no errors anywhere — is what will come back.

**Known bug (fixed): grip.loadFile crash — one empty dark panel, four
missing.** `BrowserView` has no `loadFile` method; that method lives on its
`webContents`.  Calling `grip.loadFile(...)` instead of
`grip.webContents.loadFile(...)` in the `createKioskWindow()` loop threw
"grip.loadFile is not a function" on the very first panel (hub).  Because the
loop ran inside `app.whenReady()` without a `try/catch`, the error was
swallowed as an unhandled promise rejection — nothing printed to the console —
so hub got a `BrowserWindow` (hence one empty dark box on screen) but its grip
content never loaded, the loop never reached the other four panels, and
`startAllIdleRotation()` was never called.  Fixed by using
`grip.webContents.loadFile(...)`.  `kiosk-main.js` and `main.js` now also
install `uncaughtException` and `unhandledRejection` handlers at process
startup with a clear `[kiosk]` / `[wallpaper]` prefix, and both
`app.whenReady()` callbacks wrap their body in `try/catch` and chain a
`.catch()`, so future errors of this class are immediately visible in the
terminal rather than silently aborting mid-loop.

Other things worth knowing:

- **Panels are movable and resizable.** The 28 px drag strip
  (`kiosk-handle.html`) at the top lets customers reposition any panel freely.
  An 18 × 18 px resize grip (`kiosk-resize-grip.html`) in the bottom-right
  corner lets them resize it. The grip uses `setPointerCapture` so dragging
  works even if the cursor leaves the grip area. Resizing is driven entirely by
  this custom grip; native window-manager edge resizing is not relied on (it is
  unreliable for frameless windows on Cinnamon, and the `BrowserView` covers
  the window edges anyway). `resizable: true` is set on the window so that
  programmatic `setBounds()` calls are honoured on all platforms.
- **Minimum sizes.** Each panel's minimum is `Math.min(MIN_PANEL_WIDTH,
  homeWidth)` × `Math.min(MIN_PANEL_HEIGHT, homeHeight)` — capped at the home
  size so that panels narrower than `MIN_PANEL_WIDTH` on small screens (e.g.
  the bottomRight panel on 1366 × 768) can still be reset to their original
  dimensions.
- **Screen-edge limit while resizing.** The right and bottom edges of a panel
  cannot be dragged beyond the display's work area.
- **Reset restores size too.** The **Reset** button in the drag strip and the
  idle return-home both call `sendPanelHome()`, which sets the full home bounds
  (position + original size).
- **Off-screen clamping.** After any drag, the panel is clamped so at least
  `MIN_VISIBLE_PX` (120 px) of the strip stays horizontally on screen, and
  the strip remains fully visible vertically — so there's always something to
  grab. `HANDLE_HEIGHT`, `MIN_VISIBLE_PX`, `RETURN_HOME_WHEN_IDLE`,
  `GRIP_SIZE`, `MIN_PANEL_WIDTH`, and `MIN_PANEL_HEIGHT` are all tunables
  near the top of `kiosk-browsers.js`.
- **Compositor required on Linux.** Each panel window uses `transparent:
  true` so the orange hinge/frame overlay in `kiosk-handle.html` floats
  around the browser content in the transparent margin. On X11/Cinnamon,
  Chromium only requests an ARGB visual when
  `app.commandLine.appendSwitch('enable-transparent-visuals')` is set
  before `app.whenReady()` (done in `kiosk-main.js`). Without Cinnamon's
  Mutter-based compositor running, transparent windows render as a solid
  black rectangle instead of showing the wallpaper through the margin.
  If you need to run without a compositor, set `HARDWARE_MARGIN = 0` and
  `transparent: false` (add `backgroundColor: '#1a1a1a'`) in
  `kiosk-browsers.js` to revert to opaque panels.
- **Multi-display kiosk.** The cluster lands on the primary display by default.
  Set `KIOSK_DISPLAY=N` (a 0-based index into `screen.getAllDisplays()`) before
  launching to place it on a different monitor — e.g.
  `KIOSK_DISPLAY=1 npm start`.  Drag-clamping and resize limits use
  `screen.getDisplayMatching()` on each panel's current bounds, so a panel
  dragged between monitors clamps to whichever screen it occupies at the time.
- **Panel sizes scale with the display** — `computeClusterLayout()` in
  `kiosk-browsers.js` sizes each panel as a fraction of 88 % × 82 % of the
  work area, so the cluster fits any resolution with margin.
- **Address bar for the hub panel** — a floating 311 × 44 px bar
  (`kiosk-addressbar.html` / `kiosk-addressbar-preload.js`) sits near the
  bottom-left of the hub, overhanging its left edge.  It shows the hub's
  live URL; customers can click it, type a URL or search query, and press
  Enter to navigate.  The bar follows the hub through drag, resize, enlarge,
  and shrink.  Dragging the left pad undocks it; double-clicking the pad or
  pressing Reset re-docks it.
- **Guardrail: all windows and views must stay referenced.** Every
  `BrowserWindow` and `BrowserView` must remain in the module-level Maps
  (`panelWindows`, `panelViews`, `gripViews`).  V8 silently destroys any
  `BrowserWindow` with no surviving JS reference -- the process keeps
  running, nothing renders, no errors.  See the GC bug writeup below.
- **Guardrail: programmatic moves go through `setPanelBoundsIgnored(key, bounds)`.** 
  This arms a 400 ms flag checked by the `move` event handler so the
  programmatic call is not treated as a customer drag.
- **IPC routing via `webContentsIdToKey`.** All IPC from panel renderers
  (activity, reset, resize) is dispatched to the correct panel by a
  module-level `Map<webContents.id, key>` populated in
  `attachActivityHandling()`.  If views are ever rebuilt, this Map must be
  updated.
- **Dev helper: `Ctrl+Alt+D` layout dump.** Prints the current window
  positions as a paste-ready `defs` block for `computeClusterLayout()`.
  Useful after manually dragging panels to a preferred arrangement.
- **Network load.** Idle panels each run one DuckDuckGo search per
  scroll-through.  At the default scroll speed, a typical results page
  takes roughly 20-40 seconds to scroll, so expect on the order of 1-3
  requests per panel per minute while auto mode is running.  To reduce
  load, raise `SCROLL_STEP_MS` (slower scroll) or lower `SCROLL_STEP_PX`.
- **Carbon indicator** — a 90 × 90 px draggable circle (`kiosk-carbon.html` /
  `kiosk-carbon-preload.js`) docked to the middle (hub) panel. It uses [CO2.js](https://developers.thegreenwebfoundation.org/co2js/)
  (Sustainable Web Design model) to estimate the carbon cost of each page view
  from the bytes transferred, and shifts its gradient from blue (low) to orange
  (high) accordingly. The circle always shows the reading for whichever kiosk is
  currently active, regardless of where the circle sits. Dragging it undocks it
  so it floats freely; it re-docks to the hub automatically when all kiosks go
  idle, or immediately on double-click. `CARBON_ANCHOR` is relative to the hub
  panel's top-left corner. A few things to keep in mind:
  - **This is an estimate**, not a measurement. CO2.js assumes an average energy
    mix for the internet; real-world values vary by ISP, CDN, and data centre.
  - **Repeat visits read greener** because browser caching reduces transferred
    bytes. That accurately reflects the real saving — less data = less energy.
  - Tunables: `CARBON_ANCHOR` (offset from the hub panel top-left), `CARBON_CLEAN_G`
    and `CARBON_DIRTY_G` (gram thresholds for blue and orange), all in
    `kiosk-browsers.js`.
  - **Linux after `git pull`:** `relaunch.sh` now runs `npm install --prefer-offline`
    automatically if `package.json` is newer than `node_modules`, so the
    `@tgwf/co2` dependency is picked up without a manual step. If you install
    manually, run `npm install` in the `wallpaper/` directory.
- **Ad blocking**: the ad/tracker request blocker is off by default
  (`AD_BLOCKING_ENABLED = false`).  The blocker code is still present and can
  be turned back on with that one flag.  It was disabled because blocking
  dozens of ad processes per page reduced load but also caused some sites to
  gate their content behind a check.  With blocking off, idle panels generate
  ad and tracker traffic along with their normal browsing, so it is worth
  keeping in mind on a metered connection.
- **Busy cursor**: when a panel in active mode is still loading after
  `BUSY_CURSOR_DELAY_MS` (3 s), the cursor switches to `cursor: progress`.
  On Linux with the system spoon theme installed (see **Spoon cursor** below),
  `progress` maps to `spoon-busy.cursor`, an animated 24-frame spinner.
  Without the theme (dev Mac, or Linux before running
  `linux/install-spoon-cursor.sh`), the cursor stays a static spoon and the
  state change is only logged.  Set `KIOSK_BUSY_TEST=1` in the environment
  to force the busy cursor permanently on all panels for visual testing.
- **Cookie consent auto-acceptance** — `kiosk-cookie-consent.js` runs in
  **every frame** (not just the top frame), so consent popups that live inside
  cross-origin iframes (Sourcepoint, TrustArc, Google Funding Choices, YouTube)
  are handled automatically.  Frames that look like ads or videos are ignored;
  only frames whose URL, title, or DOM signal a consent dialog are acted on.
  The script knows 25 consent platforms by name (OneTrust, Cookiebot, Didomi,
  Quantcast, Sourcepoint, Usercentrics, TrustArc, Google, Osano, CookieYes,
  Complianz, Iubenda, HubSpot, Axeptio, Civic, Klaro, Termly, Shopify, Amazon,
  BBC, Meta, Borlabs, Moove, Ezoic, and a cookie-notice variant) and clicks
  their documented "Accept all" button.  When the banner is visible but its
  button isn't reachable in the DOM, it falls back to calling the platform's JS
  API (e.g. `OneTrust.AllowAll()`, `Didomi.setUserAgreeToAll()`).  The generic
  fallback clicks "accept"-style buttons only when they sit inside a container
  that looks like a cookie banner, so ordinary page buttons are never triggered,
  and it never clicks `<a>` links that would navigate away.  Clicks are
  untrusted (`event.isTrusted === false`), so they never flip a panel from auto
  to active mode.  Each page is watched for 30 s, with debounced DOM-mutation
  rescans, capped at 40 scans and 4 clicks per document.  Every accepted banner
  prints `[kiosk-consent] <panel> accepted on <host> via <how>` to the console;
  `/tmp/internet-cafe-wallpaper/kiosk-electron.log` gets a 5-minute tally line.
  Toggle with `COOKIE_AUTO_ACCEPT_ENABLED` in `kiosk-browsers.js`.  To add a
  missed site, append an entry to the `CMPS` array in `kiosk-cookie-consent.js`.

## Local topics

Each panel's shuffle bag automatically includes search terms about the
kiosk's physical location — its weather, local attractions, parks, food,
history, and nature.  The same build works at any venue; no per-site
configuration is needed.

**Where the location comes from:** The kiosk process resolves the location
via IP geolocation (`ip-api.com`, plain `http://` — the free tier has no
HTTPS; see the identical comment in `renderer.js` and `fetchClockTimezone`
in `kiosk-browsers.js`).  Fields requested: `status`, `city`, `regionName`,
`country`, `countryCode`, `lat`, `lon`.

**Cache file:** `<userData>/kiosk-location.json`.  On Linux the path is
`~/.config/Electron/kiosk-location.json` (or `~/.config/<AppName>/` after
packaging).  On startup the cache is loaded synchronously, so the full
topic deck is ready before the first search.  A live refresh runs in the
background immediately afterward regardless.  If neither the cache nor the
live lookup succeeds, panels run with static topics only — identical to
before this feature was added.

**Refresh interval:** `LOCATION_REFRESH_MS` (6 hours).  If the city changes
(kiosk physically moved), `rebuildTopics()` is called automatically and the
deck reshuffles with the new city's terms.

**Local term templates** (`LOCAL_TERM_TEMPLATES`, 22 terms):

```
{city} weather · things to do in {city} · {city} parks · {city} museums
{city} landmarks · {city} zoo · {city} public library · {city} nature trails
{city} {region} travel guide · family restaurants in {city}
places to eat in {city} · foods {city} is known for · {city} history
how {city} got its name · {city} architecture · {region} state symbols
birds of {region} · {region} wildlife · {region} state parks
{city} rivers and lakes · {city} climate · {city} science center
```

**Weighting:** `LOCAL_TERM_RATIO = 1/8`.  Local terms are drawn from a
separate shuffle bag with probability 1-in-8 per `drawNextTerm` call, so
they appear regularly without crowding out the 130+ static terms.  Only one
panel shows a local term at a time.

**Weather direct page (US only):** When the drawn term is `{city} weather`
and `countryCode === 'US'`, the panel skips DuckDuckGo and loads
`https://forecast.weather.gov/MapClick.php?lat=<lat>&lon=<lon>` directly
(lat/lon rounded to 4 decimal places).  Outside the US the term falls back
to a normal DDG search.  The page goes through the same load watchdog,
dwell, and error handling as any other result page.

**Scoped allowlist:** Auto-link following for local terms additionally
allows `en.wikipedia.org` and `en.wikivoyage.org` (`LOCAL_EXTRA_DOMAINS`)
and any hostname in the `.gov` TLD (covers city and state government sites
such as `detroitmi.gov` and `michigan.gov`).  These extras do **not** apply
to static terms — `ALLOWED_DOMAINS` is unchanged.

**Testing override:** Set `KIOSK_FAKE_LOCATION="City|Region|CC|lat|lon"`
in the environment to bypass ip-api and the cache entirely:

```bash
# Fake a US city (triggers weather.gov direct page):
KIOSK_FAKE_LOCATION="Chicago|Illinois|US|41.8781|-87.6298" bash linux/relaunch.sh

# Fake a non-US city (weather term falls back to DDG search):
KIOSK_FAKE_LOCATION="Toronto|Ontario|CA|43.6532|-79.3832" bash linux/relaunch.sh
```

## Recommended workflow

1. **Iterate on the Mac first.** `npm start` runs fine on macOS for
   everything except the Linux-specific desktop-layer placement — video
   playback, weather fetching, and the browser wall's layout/rotation all
   work identically. This is where most edits should happen, since it's
   instant (no transfer, no Mint round-trip).
2. **Sync to Mint with git**, not by re-downloading a zip each time:
   ```bash
   # one-time, on whichever machine creates the remote (e.g. GitHub/GitLab):
   git remote add origin <your-repo-url>
   git push -u origin master

   # on the Mac, after making changes:
   git add -A && git commit -m "..." && git push

   # on Mint, to pick them up:
   git pull
   ```
3. **Validate window placement on Mint only.** Run `npm start` there and
   check whether it settles behind your icons. If not, try
   `bash linux/xwinwrap-launch.sh`. This is the one step that has to happen
   on real Linux hardware — there's no way to shortcut it from the Mac.
4. **Wire up autostart** (`bash linux/install-autostart.sh`) once placement
   is working, so it survives a reboot without manual steps.
5. **Package for real deployment last, not during dev.** `npm run
   build:linux` bundles Electron and the app into a single AppImage —
   worth doing once things are settled, not on every iteration.

## Multi-monitor

`main.js` creates one desktop-layer window per connected display
(`screen.getAllDisplays()`), each independently loading `index.html`, so
every screen gets its own video + weather overlay. The kiosk cluster
(`kiosk-main.js`) appears on the primary display by default; set
`KIOSK_DISPLAY=N` (0-based index) to place it on a different monitor instead.

## Self-healing / long-running stability

The kiosk is designed to keep running indefinitely without manual intervention.
Several layers of protection work together.

### Supervisor loops (Linux only)

`linux/xwinwrap-launch.sh` and `linux/native-launch.sh` both run **two
independent restart loops** — one for the wallpaper (`main.js` / xwinwrap)
and one for the kiosk cluster (`kiosk-main.js`). Each process is restarted
independently if it exits for any reason (crash, OOM, GPU death, nightly
restart) after a 3 s delay. After more than 5 exits within 2 minutes a loop
backs off to 60 s to avoid hammering a broken GPU driver.

Each process is launched with `ELECTRON_ENABLE_LOGGING=1` so Chromium's own
fatal messages (e.g. "GPU process isn't usable") appear in the process log
files at `/tmp/internet-cafe-wallpaper/`. Output is tee'd to both the terminal
and the log file so you can watch it live and read it later.

**Log file paths** are printed to the terminal at startup so you always know
where to look:
- `/tmp/internet-cafe-wallpaper/supervisor.log` — supervisor decisions (restart, quit, signal decode)
- `/tmp/internet-cafe-wallpaper/kiosk-electron.log` — kiosk Chromium output
- `/tmp/internet-cafe-wallpaper/wallpaper-electron.log` — wallpaper Chromium output
- `~/.config/internet-cafe/logs/kiosk.log` — structured kiosk events
- `~/.config/internet-cafe/logs/wallpaper.log` — structured wallpaper events

**Terminal-close resilience.** The supervisor and its loop subshells run
`trap '' HUP` so closing the terminal that launched `relaunch.sh` has no
effect on them. Electron children are launched with `setsid` so they are in
their own session and never receive a terminal SIGHUP regardless.

**Signal handling.** SIGTERM and SIGHUP received by the Electron processes now
exit with 128+N codes (143 for SIGTERM, 129 for SIGHUP) instead of writing the
quit flag. This lets the supervisor log the exact signal name and restart as
expected. Only `Ctrl+Alt+Q` (and `relaunch.sh`) write the quit flag.

**Ctrl+Alt+Q** still stops everything for good: whichever Electron process
handles the shortcut writes a `quit-requested` flag to
`/tmp/internet-cafe-wallpaper/quit-requested`, and both loops exit when they
see it. The flag is written **before** `killOthers()` is called, so the
sibling's SIGTERM exit is treated as intentional and not restarted. `relaunch.sh`
also writes the flag before killing processes (to prevent the old loops from
racing), then the new launch clears it at startup.

The supervisor script saves its PID to `/tmp/internet-cafe-wallpaper/launcher.pid`
so `relaunch.sh` can send it a clean SIGTERM — the trap handler kills both
loop subshells (and their setsid'd Electron children) before exiting.

Each restart is logged with the decoded exit code or signal name to
`/tmp/internet-cafe-wallpaper/supervisor.log`.

**`npm start` (dev, macOS or Linux)**: `scripts/launch-both.js` mirrors the
same behaviour — both the wallpaper and kiosk children restart on exit instead
of shutting everything down. A 5 s delay before the first kiosk start
approximates the 15 s delay in the Linux scripts.

### Diagnostics (rotating log files)

`kiosk-log.js` writes timestamped entries for both processes:

- **`<userData>/logs/kiosk.log`** — kiosk process (kiosk-main.js + kiosk-browsers.js)
- **`<userData>/logs/wallpaper.log`** — wallpaper process (main.js)

Each log rotates at ~5 MB to `<name>.log.1` and keeps ~10 MB total. The full
path is printed to the terminal at startup. Logged events include:

- `child-process-gone` (GPU crashes, renderer kills)
- `render-process-gone` and `unresponsive` on every window and BrowserView
- `uncaughtException` and `unhandledRejection`
- `powerMonitor` events: `suspend`, `resume`, `lock-screen`, `unlock-screen`
- `screen` events: `display-added`, `display-removed`, `display-metrics-changed`
- `before-quit`, `will-quit`, `quit`, and `process.exit` — with the reason
  (`Ctrl+Alt+Q`, `SIGTERM`, `SIGHUP`, or `unknown` for unexpected exits)
- Memory snapshot every 5 minutes (`heapUsed`, RSS, total working-set across
  all Chromium sub-processes) — useful for spotting a leak before a disappearance
- Health-check repairs and panel-view recycles

On a typical Mint/Cinnamon install with the default Electron app name, the
logs are at `~/.config/Electron/logs/`.  The exact path is always printed at
startup.

### Crash recovery (in-process)

Each overlay window (clock, carbon, forkknife, address bar) and each panel
handle BrowserWindow now has a `render-process-gone` handler that reloads the
HTML file and re-sends the window's initial IPC state (SVG, timezone, URL,
nav state) within 500 ms. The window stays at its current on-screen position;
no visible flash for the user.

A **health-check** runs every 30 s. It checks **every panel BrowserWindow** as
well as all four overlay windows. For each panel: a destroyed window is
rebuilt at its home bounds (with a fresh BrowserView, grip, and all event
handlers); a hidden or minimized window is shown with `showInactive()` (never
`show()`, so focus is never stolen from a customer); a crashed or destroyed
BrowserView is recycled via `recyclePanelView`. Missing overlay windows are
recreated, `alwaysOnTop` is re-asserted on all windows, and `restackOverlays()`
is called to restore z-order. All repairs are logged.

### Memory management

- **Cache flush every 30 min**: `session.defaultSession.clearCache()` clears
  Chromium's HTTP cache, which is the main source of unbounded memory growth
  over many hours.
- **Panel BrowserView recycle every 30 min**: auto-mode panels (never ones a
  customer is using) get a fresh `BrowserView` one at a time (staggered by
  1 min) to release accumulated renderer-heap. The browsing loop restarts
  immediately on the new view.
- **Nightly restart** (on by default): both launch scripts now default
  `KIOSK_NIGHTLY_RESTART_HOUR=4`. When all panels are in auto mode at 4 AM,
  `kiosk-main.js` exits cleanly and the supervisor loop restarts it with a
  fully fresh renderer stack. Override by setting the variable in your
  environment before running the launch script. No quit flag is written, so
  the loop always restarts after a nightly exit.
- **Memory guard**: every 5 minutes the kiosk checks its total working set
  across all Chromium processes. If it exceeds `KIOSK_MEMORY_LIMIT_MB`
  (default 60 % of total system RAM) and every panel is in auto mode, it
  exits cleanly so the supervisor restarts it before the Linux OOM killer
  strikes. The memory snapshot and guard decision are always logged.

### Preventing display sleep and GPU loss

**`powerSaveBlocker`** — `main.js` calls
`powerSaveBlocker.start('prevent-display-sleep')` at startup. This is the
Electron-level equivalent of disabling DPMS: it prevents the OS from blanking
the display, which in turn prevents the X server from entering a low-power
state that kills the Chromium GPU process.

**`xset`** — The Linux launch scripts also run
`xset s off s noblank -dpms` at startup as an X11-level belt-and-suspenders
(ignored silently if `xset` is not installed).

**One-time Cinnamon setup** — To fully prevent Cinnamon's screensaver and
power management from blanking the display, run these commands once on the
Linux machine (do _not_ run them from the app):

```bash
gsettings set org.cinnamon.desktop.session idle-delay 0
gsettings set org.cinnamon.desktop.screensaver lock-enabled false
gsettings set org.cinnamon.settings-daemon.plugins.power sleep-display-ac 0
```

### GPU resilience

All `child-process-gone` events are logged. If logs show repeated GPU crashes,
set `KIOSK_DISABLE_GPU=1` in your launch script before the `ELECTRON_BIN` line:

```bash
export KIOSK_DISABLE_GPU=1
"$ELECTRON_BIN" "$PROJECT_DIR/kiosk-main.js" &
```

This calls `app.disableHardwareAcceleration()` before app ready.
`enable-transparent-visuals` is still set so transparent windows continue to
work on Cinnamon.

### Environment variables summary

| Variable | Default | Effect |
|---|---|---|
| `KIOSK_NIGHTLY_RESTART_HOUR` | (unset = disabled) | Hour (0-23) for nightly clean restart |
| `KIOSK_DISABLE_GPU` | (unset) | Set to `1` to disable hardware acceleration |
| `ENABLE_KIOSK` | `1` | Set to `0` to skip the kiosk cluster (wallpaper only) |
| `KIOSK_DISPLAY` | (primary) | 0-based index of display for kiosk cluster |
| `KIOSK_CSS_CURSOR` | (unset) | Set to `1` to force the CSS spoon cursor even when the system spoon theme is active |
| `KIOSK_BUSY_TEST` | (unset) | Set to `1` to permanently apply the busy cursor to all panels (visual testing) |
| `WALLPAPER_FORCE_WEATHER` | (unset) | Force a specific video: `sunny`, `cloudy`, `rain`, or `snow` |
| `WALLPAPER_LOCATION` | (unset) | Override geolocation with `"lat\|lon"` (e.g. `"51.5074\|-0.1278"`) |

### Log locations on Linux

| File | Contents |
|---|---|
| `~/.config/Electron/logs/kiosk.log` | Kiosk process structured log (exact path printed at startup) |
| `~/.config/Electron/logs/wallpaper.log` | Wallpaper process structured log |
| `/tmp/internet-cafe-wallpaper/supervisor.log` | Bash supervisor restart/exit-code log |
| `/tmp/internet-cafe-wallpaper/kiosk-electron.log` | Raw kiosk Electron stdout+stderr (Chromium-level messages) |
| `/tmp/internet-cafe-wallpaper/wallpaper-electron.log` | Raw wallpaper Electron stdout+stderr |
| `/tmp/internet-cafe-wallpaper/quit-requested` | Exists only during an intentional shutdown |

## Spoon cursor

The spoon cursor is **app-only**: it shows over every app window (panel BrowserViews, handle strips, grip handles, clock, fork/knife, carbon indicator, address bar, and the wallpaper). Everywhere else — taskbar, menus, other apps — the system's normal default cursor shows unchanged.

### How it works

The main process builds `SPOON_CURSOR_URI` — an inline `data:image/svg+xml;base64,…` URL from `assets/utensils/spoon-cursor.svg`, scaled to match the fork/knife buttons with a drop shadow baked in. On every `dom-ready` it injects a single CSS rule into the webContents of every app window:

```css
* { cursor: url('data:image/svg+xml;base64,…') <hotX> <hotY>, default !important }
```

The `default` fallback means the system cursor shows outside the app. The rule is re-injected automatically whenever a BrowserView is recycled or rebuilt, so pages the customer navigates to also get the spoon.

Panel handle strips use pointer-event dragging (the same `setPointerCapture` + IPC pattern as the clock, fork/knife, and address bar) instead of `-webkit-app-region: drag`. This keeps the cursor inside Electron during panel moves; `-webkit-app-region: drag` hands the drag to the X11 window manager, which then shows the system cursor.

### System cursor theme (Linux, recommended)

On Linux, if the spoon X11 cursor theme is installed and selected for the
kiosk user, `spoon-theme.js` detects it at startup and switches the CSS rule
from `url(…) …, default` to simply `cursor: default !important`.  The X11
theme then draws every cursor as the spoon at whatever size Cinnamon's pointer
settings specify: one consistent size everywhere, including window-manager
drags and gaps between windows.  Crucially, it also maps `cursor: progress` to
`spoon-busy.cursor`, the animated 24-frame spinner that the busy-cursor feature
uses.  Without the theme, the CSS fallback is a static spoon and the animated
spinner is not available.

**Detection** (`spoon-theme.js`): checks that `~/.icons/spoon/cursors/spoon.cursor`
exists and that the active cursor theme is `spoon` (via `gsettings` for
Cinnamon and GNOME schemas, or the `~/.icons/default/index.theme` Inherits
field).  Set `KIOSK_CSS_CURSOR=1` in the environment to force the CSS spoon
even when the system theme is active (useful for comparing the two side-by-side).

**Installing the theme** (`linux/install-spoon-cursor.sh`): run this once on
the Linux machine after `git pull`.  It uses `node` and `rsvg-convert` to
render the spoon SVG at the right pixel size, `xcursorgen` to build the cursor
binaries (static and animated), and `gsettings` to make it the active theme.
Log out and back in after running it so every app picks up the new theme.  The
kiosk log should then say `[kiosk-cursor] using system spoon theme` on the
next launch.  To revert: `bash linux/install-spoon-cursor.sh --uninstall`.

**`linux/cursor-theme-switch.sh`**: this file provides shell functions for
saving and restoring the cursor theme around a process launch.  It was written
for a per-launch theme-switch approach that was abandoned after Chromium
(Electron 31, X11) was found to segfault when the cursor theme changes under a
running instance.  The file is not sourced or called by any other script and
can be treated as unused.
