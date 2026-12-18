# Internet Cafe Wallpaper App: Project Overview

A one-page reference for what this app is, how it's built, and how it runs
on the target machine. For full setup and troubleshooting detail, see
`wallpaper/README.md`. This file is the short handoff version for whoever
runs or maintains the kiosks next.

## What it is

An always-on Electron application for internet cafe terminals running
Linux Mint (Cinnamon). It sits on the desktop background and has three
parts:

1. **Video wallpaper**: four weather-matched looping videos
   (`assets/weather/sunny.mp4`, `cloudy.mp4`, `rain.mp4`, `snow.mp4`),
   automatically selected based on current local weather.
2. **Live weather overlay**: temperature, condition, location, and clock,
   auto-refreshed every 15 minutes using IP-based geolocation (no
   permission prompt needed, since nobody may be at the keyboard).
3. **5-panel kiosk browser cluster**: one larger hub panel and four
   corner panels (topLeft, topRight, bottomLeft, bottomRight), arranged
   in an overlapping pinwheel and layered on top of the video. Each panel
   is a real, usable browser: left alone, it auto-searches a rotating list
   of kid-friendly topics; the moment a customer clicks, types, drags, or
   resizes a panel, it becomes theirs to browse normally until they've been
   idle again for a while.

## Architecture: two processes

This is the one architectural decision worth understanding before
touching the code. The wallpaper and the kiosk cluster are **two
completely separate Electron processes**, launched together but
independent:

- `main.js`: creates only the wallpaper window(s). Uses Electron's
  `type: 'desktop'` hint to try to sit on the desktop background layer.
- `kiosk-main.js`: creates only the 5-panel browser cluster, as an
  ordinary focusable window layered on top.

They used to be one process. That broke on the target hardware: Cinnamon
doesn't reliably honor the `type: 'desktop'` hint, so the app falls back
to a tool called `xwinwrap` to force it onto the background layer.
`xwinwrap` was built around single-window apps (`mpv`-style tools);
handing it a process that opened a *second*, differently-sized window
(the kiosk cluster) reliably killed the whole thing silently. Splitting
the kiosk cluster into its own process fixed that: `xwinwrap` now only
ever wraps `main.js`, and `kiosk-main.js` runs alongside it, completely
unwrapped.

Since they're separate OS processes, two small coordination pieces exist:

- **`process-pair.js`**: each process writes a PID file to a shared temp
  directory on startup. The global keyboard shortcut `Ctrl+Alt+Q` (a
  hidden "quit everything" hatch, since the app can end up covering the
  whole screen) is only registerable by whichever process asks the OS
  first, so this lets that one process's handler kill the other one too.
- **`linux/xwinwrap-launch.sh`**: the main launcher. Starts `xwinwrap`
  (wrapping `main.js`) first, waits 15 seconds for it to fully claim its
  window, *then* starts `kiosk-main.js`. That delay is not cosmetic;
  starting both windows close together confused `xwinwrap`'s window
  detection and reintroduced the crash even with the process split in
  place.

## How the kiosk panels work

**Five windows in a pinwheel.** `computeClusterLayout()` in
`kiosk-browsers.js` sizes each panel as a fraction of 88% x 82% of the
display work area and positions them in an overlapping arrangement around
the hub. Each panel's starting bounds are saved in the module-level
`homeBounds` Map on creation; the hub window is brought to the front with
`moveTop()` after all five are created.

**Three layers per panel.** Each `BrowserWindow` hosts, stacked in order:

- `kiosk-handle.html` + `kiosk-handle-preload.js`: a 28 px frameless
  strip showing the page title, a Back button, and a Reset button. The
  strip captures pointer events using `setPointerCapture` + IPC to the
  main process rather than `-webkit-app-region: drag`. That matters
  because `-webkit-app-region: drag` hands the drag to the X11 window
  manager, which then shows the system default cursor instead of the
  spoon. Clicking Reset calls `sendPanelHome()`, restoring both position
  and original size.
- A `BrowserView` loaded with `kiosk-preload.js`: fills the remaining
  height below the handle strip. This is the panel's live web content.
- A `BrowserView` loaded with `kiosk-resize-grip.html` and
  `kiosk-resize-preload.js`: an 18 x 18 px corner resize handle. Uses
  `setPointerCapture` so drags work even when the cursor leaves the grip;
  sends `panel-resize-start`, `panel-resize-move`, and `panel-resize-end`
  IPC to the main process.

**Other windows in the cluster.** Five panels is not the whole picture.
The finished design includes these additional overlay windows, each its
own `BrowserWindow`:

- **Address bar** (`kiosk-addressbar.html`): a floating 311 x 44 px input
  bar docked to the hub panel; shows the live URL and accepts typed URLs
  or search queries. Follows the hub through drag, resize, and
  enlarge/shrink.
- **Clock** (`kiosk-clock.html`): an analog clock overlay, draggable,
  with timezone resolved from ip-api.com.
- **Carbon indicator** (`kiosk-carbon.html`): a 90 x 90 px circle that
  estimates the CO2 cost of each page view using CO2.js, docked to the
  hub panel.
- **Fork/knife controls** (`kiosk-forkknife.html`): a draggable graphic
  that doubles as Back and Forward navigation buttons for the active panel.
- **Drag shield** (`kiosk-drag-shield.html`): a full-screen transparent
  overlay that sits in front during cluster drags, relaying smooth
  pointer-move events to the main process without page interference.

See `wallpaper/README.md` for tunables and behavior detail on each.

**Auto mode.** Left alone, each panel cycles through DuckDuckGo search
results. The panel navigates to DuckDuckGo's plain HTML endpoint with
`&kp=1` (strict SafeSearch), auto-scrolls the results page, picks a
result link that falls within the `AUTO_LINK_POLICY` allowlist (currently
`'allowlist'`, meaning only domains in `ALLOWED_DOMAINS`), highlights the
chosen link briefly, then loads the result page and scrolls it. When
scrolling finishes, the cycle repeats with the next search term. Audio is
muted in auto mode.

**Randomized timing.** Every interval is randomized so panels drift apart
rather than hitting DDG in sync:

- Safety-net cap per search results page: 35 to 60 seconds
  (`SEARCH_INTERVAL_MIN_MS` / `SEARCH_INTERVAL_MAX_MS`).
- Dwell cap per result page: 15 to 35 seconds
  (`RESULT_DWELL_MIN_MS` / `RESULT_DWELL_MAX_MS`).
- Scroll speed: 200 to 450 px/s, picked fresh each page
  (`SCROLL_SPEED_MIN_PX_S` / `SCROLL_SPEED_MAX_PX_S`).
- Minimum gap between searches on one panel: 5 seconds
  (`MIN_SEARCH_INTERVAL_MS`).

**Local topics.** The topic deck includes searches about the kiosk's
physical location. The city and region are resolved from ip-api.com,
filled into 22 local templates (things to do, parks, food, history,
nature, climate, etc.), and mixed in at a 1-in-8 rate. The location is
cached on disk and refreshed every 6 hours (`LOCATION_REFRESH_MS`).
Local search links can also follow `en.wikipedia.org`,
`en.wikivoyage.org`, and any `.gov` hostname, but those are not added
to the global `ALLOWED_DOMAINS`. If neither the cache nor a live lookup
succeeds, panels run with the fixed topic list only.

**Active mode.** The moment a customer clicks, types, drags, or resizes a
panel, it switches to active mode. `BROWSING_POLICY` controls what they
can reach: the default is `'open'`, which allows any `http` or `https`
URL except hosts in `BLOCKED_DOMAINS`. Non-http schemes (`file:`,
`javascript:`, etc.) are always blocked. After `INACTIVITY_TIMEOUT_MS`
(120 seconds) of no activity the panel returns home and auto mode resumes.

**Blocked sites.** When a navigation in active mode targets a blocked host
or non-http scheme, it is silently cancelled: the panel stays on its
current page, no blocked-site page is shown, and the attempt is only
logged. The same applies to `window.open` and `target="_blank"` links
that do not pass policy, and to URLs typed into the address bar.

**Error pages.** In active mode, the panel replaces its content with a
simple friendly page (white background, one line of text, a hint to use
the Back button) in three cases: when a page fails to load (`did-fail-load`),
when the page's renderer crashes (`render-process-gone`), and when a
download is attempted. In auto mode these situations are handled silently
(the loop retries or skips), so the error page is never shown to customers
browsing in auto mode.

**Ad blocking.** The ad and tracker request blocker is off by default
(`AD_BLOCKING_ENABLED = false` in `kiosk-browsers.js`). The blocker code
is still in place and can be turned back on with that one flag. It was
disabled because blocking dozens of ad processes per page reduced load
but also caused some sites to gate their content.

**Cookie consent.** Cookie consent banners are accepted automatically in
every panel via `kiosk-cookie-consent.js` (`COOKIE_AUTO_ACCEPT_ENABLED =
true`). The script runs in every frame (including cross-origin iframes)
and handles 25 known consent platforms, with a generic fallback for the
rest.

**Busy spinner.** When a panel in active mode is still loading after 3
seconds (`BUSY_CURSOR_DELAY_MS`), the cursor switches to the animated
spoon spinner. Two conditions are both required: the panel must be in
active mode, and the system spoon cursor theme must be installed (see
`spoon-theme.js`). On a dev Mac or on Linux without the theme, the
cursor stays a static spoon and the state change is only logged. Set
`KIOSK_BUSY_TEST=1` in the environment to force the busy cursor
permanently for visual testing.

**Guardrails for anyone editing panel code:**

- Every `BrowserWindow` and `BrowserView` must stay referenced in the
  module-level Maps (`panelWindows`, `panelViews`, `gripViews`). V8
  silently destroys any `BrowserWindow` with no surviving JS reference:
  the process keeps running and looks completely normal in `ps aux`, but
  nothing renders on screen and no error is ever logged. The module-level
  Maps are the fix; `kiosk-main.js` also holds the returned window array
  in `kioskWindows` as a belt-and-suspenders second reference.
- All programmatic window moves must go through `setPanelBoundsIgnored()`
  to prevent the `move` event handler from treating the call as a customer
  drag.
- IPC from panel renderers is routed to the correct panel via
  `webContentsIdToKey`, a module-level Map from `webContents.id` to panel
  key, populated in `attachActivityHandling()`.

**Dev helpers:** `Ctrl+Alt+D` prints a paste-ready `defs` block for
`computeClusterLayout()` reflecting the current live window positions.
`KIOSK_DISPLAY=N` (0-based) places the cluster on a specific monitor.

## Repo layout

```
internet-cafe/
  README.md                             : repo-level overview (this file)
  wallpaper/
    README.md                           : full setup, tuning, and troubleshooting reference
    package.json
    main.js                             : wallpaper process entry point
    kiosk-main.js                       : kiosk cluster process entry point
    kiosk-browsers.js                   : all panel logic, constants, and overlay window code
    kiosk-preload.js                    : detects trusted input events inside a panel; sends panel-activity IPC
    kiosk-handle.html                   : 28 px drag strip (page title, Back button, Reset button) for each panel
    kiosk-handle-preload.js             : exposes title, nav state, drag IPC, and reset IPC to the handle
    kiosk-resize-grip.html              : 18 x 18 px corner resize handle
    kiosk-resize-preload.js             : pointer-drag IPC for the resize grip
    kiosk-addressbar.html               : floating address bar for the hub panel
    kiosk-addressbar-preload.js         : URL display and navigation IPC for the address bar
    kiosk-clock.html                    : analog clock overlay window
    kiosk-clock-preload.js              : SVG and timezone IPC for the clock
    kiosk-carbon.html                   : carbon indicator overlay window
    kiosk-carbon-preload.js             : CO2 estimate IPC for the carbon indicator
    kiosk-forkknife.html                : fork/knife navigation controls overlay
    kiosk-forkknife-preload.js          : click and drag IPC for the fork/knife controls
    kiosk-drag-shield.html              : full-screen transparent overlay active during cluster drags
    kiosk-drag-shield-preload.js        : pointer-move IPC for the drag shield
    kiosk-cookie-consent.js             : ES5 IIFE injected into every panel to auto-accept cookie banners
    kiosk-log.js                        : rotating log writer shared by both processes
    spoon-theme.js                      : detects whether the system spoon X11 cursor theme is installed and active
    process-pair.js                     : cross-process PID coordination (Ctrl+Alt+Q quits both)
    preload.js                          : shared preload (currently unused, reserved)
    renderer.js                         : weather-to-video logic and overlay data
    index.html                          : wallpaper window HTML/CSS
    assets/
      weather/
        sunny.mp4                       : WMO codes 0-1 (clear/mostly clear), day or night
        cloudy.mp4                      : WMO codes 2, 3, 45, 48 (partly cloudy/overcast/fog); unknown codes
        rain.mp4                        : WMO codes 51-67, 80-82, 95-99
        snow.mp4                        : WMO codes 71-77, 85-86
      fonts/
        Apercu.otf                      : weather overlay font
      utensils/
        spoon-cursor.svg                : spoon cursor art (source for CSS cursor and X11 theme)
        forkknife.svg                   : fork and knife navigation control art
      carbon/
        carboncircle.svg                : carbon indicator circle art
      clock/
        clock.svg                       : analog clock face art
      hardware/
        corner-hinge.svg                : design source for panel corner hinge (SVG defined inline in kiosk-handle.html)
        edge-hinge.svg                  : design source for panel edge hinge (SVG defined inline in kiosk-handle.html)
        strap-hinge.svg                 : design source for panel strap hinge (SVG defined inline in kiosk-handle.html)
      icon/
        the-internet.png                : application icon (used by electron-builder and the desktop launcher)
    scripts/
      launch-both.js                    : cross-platform dev launcher (npm start)
      build-spoon-cursor.js             : computes cursor pixel dimensions; outputs base64 for index.html
    linux/
      xwinwrap-launch.sh                : main launcher: xwinwrap + kiosk cluster, with supervisor restart loops
      native-launch.sh                  : non-xwinwrap launcher (same supervisor loops, no xwinwrap)
      install-autostart.sh              : installs XDG autostart entry at login
      install-desktop-launcher.sh       : installs a double-clickable relaunch icon
      install-spoon-cursor.sh           : builds and installs the spoon X11 cursor theme (run once per machine)
      cursor-theme-switch.sh            : vestigial per-launch theme-switch helper (not used)
      relaunch.sh                       : kills any running instance and restarts using current code
      weather-wallpaper.desktop         : XDG desktop entry template
```

## How it runs on the target machine (Mint Cinnamon)

**One-time setup:** paste this line in a Terminal on the Mint machine:
```
bash <(wget -qO- https://raw.githubusercontent.com/jeanetteahn/internet-cafe/master/install.sh)
```
The script checks the machine, installs all dependencies, downloads the app,
and sets up autostart and the desktop launcher in one go. Close the Terminal
and restart the computer when it finishes.

**Manual fallback** (if the script cannot run):
```
cd ~/internet-cafe/wallpaper
npm install
bash linux/install-autostart.sh --xwinwrap   # launch at login
bash linux/install-desktop-launcher.sh        # optional: double-click icon to relaunch
```

**Normal use: after any `git pull`,** relaunch to pick up new code:
```
bash linux/relaunch.sh
```
or double-click the desktop/menu icon installed above. Either kills any
running instance and starts fresh with whatever's currently in the folder.

**Manual/dev launch:**
```
cd ~/internet-cafe/wallpaper
bash linux/xwinwrap-launch.sh
```

**On Mac (dev iteration):** `npm start` runs both processes via
`scripts/launch-both.js`. Everything works identically except the Linux
desktop-layer placement itself: video, weather, and the browser wall's
layout/rotation all behave the same, so most edits should happen here
first since there's no transfer/round-trip involved.

## Operating notes

- **Background network load.** Idle panels each run a continuous
  search/scroll loop whenever the app is running. With ad blocking off
  (`AD_BLOCKING_ENABLED = false`), that includes ad and tracker requests
  embedded in result pages. Worth keeping in mind on a metered connection.
  Raising `SCROLL_STEP_MS` or `SCROLL_SPEED_MAX_PX_S` slows the loop down
  and reduces request rate.
- **Location refresh.** The kiosk refreshes its IP-geolocation result
  every 6 hours (`LOCATION_REFRESH_MS`). If the kiosk physically moves to
  a new city, the local search topics update automatically on the next
  refresh without any manual step.
- **Busy spinner dependency.** The animated spoon spinner during page
  loads only appears when the system spoon cursor theme is installed.
  Without it, the cursor stays a static spoon and the state change is
  only logged. See `wallpaper/README.md` for installation steps.

## Where to change things

A quick map from common tweaks to where they live. All constants below are
at the top of `wallpaper/kiosk-browsers.js` unless noted. See
`wallpaper/README.md` for the full tunables table and env var reference.

| What to change | Where |
|---|---|
| **Feature flags**: `AD_BLOCKING_ENABLED`, `COOKIE_AUTO_ACCEPT_ENABLED`, `AUTO_ERROR_BLOCK_ENABLED`, `RETURN_HOME_WHEN_IDLE` | Top of `kiosk-browsers.js` |
| **Timing constants**: search cap, dwell, scroll speed, inactivity timeout | Top of `kiosk-browsers.js` |
| **Topic groups and local templates**: `SEARCH_TERM_GROUPS`, `LOCAL_TERM_TEMPLATES` | Top of `kiosk-browsers.js` |
| **Domain lists and navigation policies**: `ALLOWED_DOMAINS`, `BLOCKED_DOMAINS`, `BROWSING_POLICY`, `AUTO_LINK_POLICY` | Top of `kiosk-browsers.js` |
| **Cluster layout**: panel sizes and positions | `computeClusterLayout()` in `kiosk-browsers.js`; use `Ctrl+Alt+D` to dump live positions as a paste-ready `defs` block |
| **Environment variables**: `KIOSK_DISPLAY`, `KIOSK_DISABLE_GPU`, `KIOSK_NIGHTLY_RESTART_HOUR`, `KIOSK_FAKE_LOCATION`, `KIOSK_CSS_CURSOR`, etc. | See env vars table in `wallpaper/README.md` |
| **Log locations** | See log locations table in `wallpaper/README.md` |

Session or time limits, login screens, and payment screens are
deliberately out of scope for this application.
