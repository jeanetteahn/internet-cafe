#!/usr/bin/env bash
# Internet Cafe: one-command installer for Linux Mint Cinnamon (X11).
# Usage: bash <(wget -qO- https://raw.githubusercontent.com/jeanetteahn/internet-cafe/master/install.sh)
#
# Safe to rerun; rerunning is how the machine gets a new version.
set -uo pipefail

REPO_URL="${INTERNET_CAFE_REPO:-https://github.com/jeanetteahn/internet-cafe}"
BRANCH="${INTERNET_CAFE_BRANCH:-master}"
REPO_DIR="$HOME/internet-cafe"

# ---- Colour output -----------------------------------------------------------
_green()  { printf '\033[1;32m%s\033[0m\n' "$*"; }
_red()    { printf '\033[1;31m%s\033[0m\n' "$*"; }
_yellow() { printf '\033[1;33m%s\033[0m\n' "$*"; }
_cyan()   { printf '\033[1;36m=== %s ===\033[0m\n' "$*"; }

# ---- Logging: tee everything to a temp file; copy it on EXIT -----------------
_TMPLOG=$(mktemp)

exec > >(tee -a "$_TMPLOG") 2>&1

_copy_log() {
  mkdir -p "$REPO_DIR" 2>/dev/null || true
  cp "$_TMPLOG" "$REPO_DIR/setup-log.txt" 2>/dev/null || true
  rm -f "$_TMPLOG"
}
trap '_copy_log' EXIT

# ---- Error helpers -----------------------------------------------------------
# install_stop: step 1 (nothing has been installed yet)
install_stop() {
  _red "INSTALL STOPPED"
  printf '%s\n' "$1"
  printf 'Nothing is broken. You can paste the install line again at any time.\n'
  exit 1
}

# setup_stop: steps 2–6
setup_stop() {
  _red "SETUP STOPPED"
  printf '%s\n' "$1"
  printf 'Nothing is broken. You can paste the install line again at any time.\n'
  exit 1
}

_warn() { _yellow "Warning: $1"; }

# ---- Online check ------------------------------------------------------------
# Any HTTP response from github.com = online; only a connection failure = offline.
# Tries curl first (exit 0 for any HTTP reply), falls back to wget --spider
# (exit 0 or 8 both mean the server replied).
_is_online() {
  local code
  code=$(curl -s --max-time 15 -o /dev/null -w "%{http_code}" https://github.com 2>/dev/null || true)
  if [ -n "$code" ] && [ "$code" != "000" ]; then
    return 0
  fi
  local rc
  wget --spider --timeout=15 -q https://github.com 2>/dev/null; rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 8 ]
}

# ==============================================================================
printf '\nInternet Cafe installer — Linux Mint Cinnamon\n\n'

# ==============================================================================
_cyan "Step 1 of 6: Check the computer"
# ==============================================================================

if [ "${EUID:-$(id -u)}" -eq 0 ]; then
  install_stop "This script must not be run as root or with sudo. Log in as the regular kiosk user and run the install line again without sudo."
fi

if [ ! -f /etc/linuxmint/info ]; then
  install_stop "This installer only works on Linux Mint. This machine appears to be running a different operating system."
fi

if ! grep -qi 'EDITION.*Cinnamon' /etc/linuxmint/info; then
  install_stop "This installer needs the Cinnamon edition of Linux Mint. Log in again and choose 'Cinnamon' at the session menu, then run the install line again."
fi

if [ "${XDG_SESSION_TYPE:-}" = "wayland" ]; then
  install_stop "This session is using Wayland. Log out, pick 'Cinnamon' (not 'Cinnamon on Wayland') at the login screen, then run the install line again."
fi

if ! _is_online; then
  install_stop "No internet connection. Connect to Wi-Fi or plug in a network cable, then run the install line again."
fi

echo "Machine check passed."

# ---- Ask for the password once, then keep it alive --------------------------
printf '\nThis installer needs your password once to install software.\n'
if ! sudo -v; then
  install_stop "Could not get administrator access. Make sure this account has sudo rights, then run the install line again."
fi

_KEEPALIVE_PID=""
( while true; do sleep 50; sudo -nv 2>/dev/null || true; done ) &
_KEEPALIVE_PID=$!

_cleanup() {
  [ -n "$_KEEPALIVE_PID" ] && kill "$_KEEPALIVE_PID" 2>/dev/null || true
  _copy_log
}
trap '_cleanup' EXIT

# ==============================================================================
_cyan "Step 2 of 6: Install system tools"
# ==============================================================================

if ! sudo apt-get update -q -o DPkg::Lock::Timeout=600; then
  if ! _is_online; then
    setup_stop "The internet connection dropped during the update. Connect to Wi-Fi or a network cable and run the install again."
  fi
  _warn "Package list update had errors — continuing anyway."
fi

PACKAGES=(
  git wget curl ca-certificates
  xdotool x11-xserver-utils libglib2.0-bin
  build-essential libx11-dev libxext-dev libxrender-dev
  librsvg2-bin x11-apps
)
if ! sudo apt-get install -y -o DPkg::Lock::Timeout=600 "${PACKAGES[@]}"; then
  if ! _is_online; then
    setup_stop "The internet connection dropped while installing tools. Connect to Wi-Fi or a network cable and run the install again."
  fi
  setup_stop "Could not install required system packages. Check your internet connection (Wi-Fi or network cable) and run the install again."
fi

# Node.js: use Mint's nodejs if the apt candidate is 18 or newer; otherwise
# install Node.js 20 from NodeSource.
_NODE_CAND=$(apt-cache policy nodejs 2>/dev/null \
  | awk '/Candidate:/{print $2}' \
  | grep -oE '^[0-9]+' || echo "0")

if grep -qE '^[0-9]+$' <<< "$_NODE_CAND" && [ "$_NODE_CAND" -ge 18 ]; then
  echo "Node.js $_NODE_CAND is available from the system package manager — using it."
  if ! sudo apt-get install -y -o DPkg::Lock::Timeout=600 nodejs npm; then
    setup_stop "Could not install Node.js. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi
else
  echo "System Node.js is older than 18 — installing Node.js 20 from NodeSource."
  if ! curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -; then
    if ! _is_online; then
      setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
    fi
    setup_stop "Could not add the Node.js 20 package source. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi
  if ! sudo apt-get install -y -o DPkg::Lock::Timeout=600 nodejs; then
    setup_stop "Could not install Node.js 20. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi
fi

echo "System tools installed."

# ==============================================================================
_cyan "Step 3 of 6: Download the app"
# ==============================================================================

# Stop any running instance the same way relaunch.sh does it.
_PID_DIR="/tmp/internet-cafe-wallpaper"
_QUIT_FLAG="$_PID_DIR/quit-requested"
_LAUNCHER_PID_FILE="$_PID_DIR/launcher.pid"
mkdir -p "$_PID_DIR"
touch "$_QUIT_FLAG" 2>/dev/null || true

if [ -f "$_LAUNCHER_PID_FILE" ]; then
  _OLD_PID=$(cat "$_LAUNCHER_PID_FILE" 2>/dev/null || true)
  [ -n "$_OLD_PID" ] && kill "$_OLD_PID" 2>/dev/null || true
fi

pkill -f xwinwrap 2>/dev/null || true

_ELECTRON_PATH="$REPO_DIR/wallpaper/node_modules/electron/dist/electron"
pkill -f "$_ELECTRON_PATH" 2>/dev/null || true

# Wait up to 10 s for processes to exit before force-killing.
for _i in {1..10}; do
  _still=0
  pgrep -f "$_ELECTRON_PATH" >/dev/null 2>&1 && _still=1
  pgrep -f xwinwrap           >/dev/null 2>&1 && _still=1
  [ "$_still" -eq 0 ] && break
  sleep 1
done
pkill -9 -f "$_ELECTRON_PATH" 2>/dev/null || true
pkill -9 -f xwinwrap           2>/dev/null || true

_TIMESTAMP=$(date +%Y%m%d-%H%M%S)

if [ -d "$REPO_DIR/.git" ]; then
  echo "Existing installation found — updating to the latest version."
  cd "$REPO_DIR" || setup_stop "Could not enter $REPO_DIR."

  # Save any local edits on tracked files before we reset.
  if ! git diff HEAD --quiet 2>/dev/null; then
    _PATCH="$HOME/internet-cafe-local-changes-$_TIMESTAMP.patch"
    git diff HEAD > "$_PATCH" 2>/dev/null || true
    echo "Local changes saved to $_PATCH"
  fi

  if ! git fetch origin; then
    if ! _is_online; then
      setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
    fi
    setup_stop "Could not download the latest version. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi

  if ! git checkout -f -B "$BRANCH" "origin/$BRANCH"; then
    setup_stop "Could not switch to the latest version. Try running the install again."
  fi
  git reset --hard "origin/$BRANCH" \
    || setup_stop "Could not reset to the latest version. Try running the install again."

elif [ -d "$REPO_DIR" ]; then
  # Directory exists but has no .git.
  _OTHER=$(find "$REPO_DIR" -maxdepth 1 -mindepth 1 ! -name 'setup-log.txt' | wc -l)
  if [ "$_OTHER" -eq 0 ]; then
    # Only setup-log.txt (left by an earlier failed attempt): remove silently.
    rm -rf "$REPO_DIR"
  else
    _BACKUP="$HOME/internet-cafe-old-$_TIMESTAMP"
    mv "$REPO_DIR" "$_BACKUP"
    echo "Existing folder moved to $_BACKUP"
  fi

  if ! git clone --branch "$BRANCH" "$REPO_URL" "$REPO_DIR"; then
    if ! _is_online; then
      setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
    fi
    setup_stop "Could not download the app. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi
  cd "$REPO_DIR" || setup_stop "Could not enter $REPO_DIR."

else
  if ! git clone --branch "$BRANCH" "$REPO_URL" "$REPO_DIR"; then
    if ! _is_online; then
      setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
    fi
    setup_stop "Could not download the app. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi
  cd "$REPO_DIR" || setup_stop "Could not enter $REPO_DIR."
fi

cd "$REPO_DIR" || setup_stop "Could not enter $REPO_DIR."
# Prevent permission-bit changes from showing up as local edits on reruns.
git config core.fileMode false
chmod +x wallpaper/linux/*.sh
echo "App downloaded."

# ==============================================================================
_cyan "Step 4 of 6: Install the app's parts (npm)"
# ==============================================================================

cd "$REPO_DIR/wallpaper" || setup_stop "Could not enter the wallpaper directory."

_SANDBOX="$REPO_DIR/wallpaper/node_modules/electron/dist/chrome-sandbox"

# If a previous run installed packages as root, the sandbox will be owned by
# root and npm install will fail.  Reset ownership first.
if [ -f "$_SANDBOX" ]; then
  sudo chown "$(id -un):$(id -gn)" "$_SANDBOX" 2>/dev/null || true
fi

if ! npm install --include=dev --no-audit --no-fund; then
  if ! _is_online; then
    setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
  fi
  setup_stop "Could not install the app's Node.js packages. Check your internet connection (Wi-Fi or network cable) and run the install again."
fi

_ELECTRON_BIN="$REPO_DIR/wallpaper/node_modules/electron/dist/electron"
if [ ! -x "$_ELECTRON_BIN" ]; then
  echo "Electron binary not found — running the Electron install script..."
  if ! node node_modules/electron/install.js; then
    if ! _is_online; then
      setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
    fi
    setup_stop "Could not install the Electron component. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi
fi

# On Ubuntu 24.04+ and some Mint versions, AppArmor restricts user namespaces,
# which Electron's sandbox requires.  When the sysctl is 1, make chrome-sandbox
# a root-owned SUID binary so the sandbox can still run.
if [ -f "$_SANDBOX" ]; then
  _APPARMOR=$(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2>/dev/null || echo "0")
  if [ "$_APPARMOR" = "1" ]; then
    echo "AppArmor userns restriction detected — setting chrome-sandbox permissions."
    sudo chown root:root "$_SANDBOX"
    sudo chmod 4755 "$_SANDBOX"
  fi
fi

echo "App packages installed."

# ==============================================================================
_cyan "Step 5 of 6: Install xwinwrap"
# ==============================================================================

if command -v xwinwrap >/dev/null 2>&1; then
  echo "xwinwrap is already installed — skipping."
else
  _XWTMP=$(mktemp -d)
  _XWDIR="$_XWTMP/xwinwrap"

  if ! git clone https://github.com/ujjwal96/xwinwrap "$_XWDIR"; then
    rm -rf "$_XWTMP"
    if ! _is_online; then
      setup_stop "No internet connection. Connect to Wi-Fi or a network cable and run the install again."
    fi
    setup_stop "Could not download xwinwrap. Check your internet connection (Wi-Fi or network cable) and run the install again."
  fi

  cd "$_XWDIR" || { rm -rf "$_XWTMP"; setup_stop "Could not enter the xwinwrap source directory."; }

  # Apply the InputOnly patch from wallpaper/README.md so xwinwrap skips the
  # invisible guard window that Mutter-based compositors (Cinnamon, GNOME) place
  # across the desktop.
  sed -i 's/if (attrs.map_state != 0 && ((attrs.width == display_width/if (attrs.map_state != 0 \&\& attrs.class != InputOnly \&\& ((attrs.width == display_width/' xwinwrap.c

  if grep -q 'attrs.class != InputOnly' xwinwrap.c; then
    echo "InputOnly patch applied."
  else
    _warn "The InputOnly patch did not apply — xwinwrap may print a startup error on this machine, but the app will still work."
  fi

  if ! make; then
    rm -rf "$_XWTMP"
    setup_stop "Could not build xwinwrap. This should not happen if step 2 succeeded — try running the install again."
  fi

  if ! sudo make install; then
    rm -rf "$_XWTMP"
    setup_stop "Could not install xwinwrap."
  fi

  rm -rf "$_XWTMP"
  echo "xwinwrap installed."
fi

# ==============================================================================
_cyan "Step 6 of 6: Set up cursor, screen settings, autostart and desktop icon"
# ==============================================================================

cd "$REPO_DIR/wallpaper" || setup_stop "Could not enter the wallpaper directory."

# Spoon cursor theme — failure is a warning only; the app still works without it.
if ! bash linux/install-spoon-cursor.sh; then
  _warn "The spoon cursor theme could not be installed. The app will still work, but the cursor will look different."
fi

# Prevent screen blanking and lock (run once; safe to repeat).
gsettings set org.cinnamon.desktop.session idle-delay 0 || true
gsettings set org.cinnamon.desktop.screensaver lock-enabled false || true
gsettings set org.cinnamon.settings-daemon.plugins.power sleep-display-ac 0 || true

# Launch the app automatically at login.
if ! bash linux/install-autostart.sh --xwinwrap; then
  setup_stop "Could not set up the autostart entry. Try running the install again."
fi

# Desktop / app-menu launcher icon for relaunching after a git pull.
if ! bash linux/install-desktop-launcher.sh; then
  setup_stop "Could not set up the desktop launcher. Try running the install again."
fi

echo ""
_green "ALL DONE. The app is installed."
printf 'Close this window and restart the computer.\n'
