#!/usr/bin/env bash
# Native (non-xwinwrap) launcher — used by install-autostart.sh when NOT
# passing --xwinwrap. Starts the kiosk browser cluster and the desktop
# wallpaper as two separate Electron processes.
#
# They have to be two processes rather than two windows from one, even
# here on the native path where xwinwrap isn't involved at all — see
# xwinwrap-launch.sh's comments for the full story (wrapping both windows
# out of a single process is what actually crashed things; splitting them
# is the fix, and keeping both launch paths consistent means there's only
# one place, kiosk-main.js, that owns the kiosk window).
set -uo pipefail
trap '' HUP

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Real native binary, not node_modules/.bin/electron — see the longer
# explanation in install-autostart.sh; short version: the .bin wrapper
# needs `node` on PATH, which an autostart entry never has.
ELECTRON_BIN="$PROJECT_DIR/node_modules/electron/dist/electron"
if [ ! -x "$ELECTRON_BIN" ]; then
  echo "Electron not found at $ELECTRON_BIN — run 'npm install' in $PROJECT_DIR first." >&2
  exit 1
fi

# ---- Supervisor / self-healing state ----------------------------------------
PID_DIR="/tmp/internet-cafe-wallpaper"
QUIT_FLAG="$PID_DIR/quit-requested"
LAUNCHER_PID_FILE="$PID_DIR/launcher.pid"
mkdir -p "$PID_DIR"

# Logs live outside /tmp so they survive a reboot (see xwinwrap-launch.sh).
LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/internet-cafe"
mkdir -p "$LOG_DIR"
SUPERVISOR_LOG="$LOG_DIR/supervisor.log"
WALLPAPER_ELECTRON_LOG="$LOG_DIR/wallpaper-electron.log"
KIOSK_ELECTRON_LOG="$LOG_DIR/kiosk-electron.log"
for _f in "$SUPERVISOR_LOG" "$WALLPAPER_ELECTRON_LOG" "$KIOSK_ELECTRON_LOG"; do
  if [ -f "$_f" ] && [ "$(stat -c %s "$_f" 2>/dev/null || echo 0)" -gt 5242880 ]; then
    mv -f "$_f" "$_f.1"
  fi
done

sup_log() {
  local msg
  msg="$(date -Iseconds) [supervisor-native] $1"
  echo "$msg" >> "$SUPERVISOR_LOG" 2>/dev/null || true
  echo "$msg" >&2
}

decode_exit() {
  local code=$1
  if [ "$code" -eq 0 ]; then
    echo "clean exit (0)"
  elif [ "$code" -ge 128 ] && [ "$code" -le 165 ]; then
    local sig=$(( code - 128 ))
    case $sig in
      1)  echo "SIGHUP (code=$code)"  ;;
      2)  echo "SIGINT (code=$code)"  ;;
      9)  echo "SIGKILL (code=$code)" ;;
      11) echo "SIGSEGV (code=$code)" ;;
      15) echo "SIGTERM (code=$code)" ;;
      *)  echo "signal $sig (code=$code)" ;;
    esac
  else
    echo "exit code=$code"
  fi
}

echo $$ > "$LAUNCHER_PID_FILE"

WALLPAPER_LOOP_PID=""
KIOSK_LOOP_PID=""
cleanup() {
  touch "$QUIT_FLAG" 2>/dev/null || true
  [ -n "$WALLPAPER_LOOP_PID" ] && kill "$WALLPAPER_LOOP_PID" 2>/dev/null || true
  [ -n "$KIOSK_LOOP_PID"     ] && kill "$KIOSK_LOOP_PID"     2>/dev/null || true
  rm -f "$LAUNCHER_PID_FILE"
  sup_log "supervisor cleanup — exiting"
  exit 0
}
trap cleanup TERM INT

rm -f "$QUIT_FLAG"

# Disable X11 screen saver and DPMS so the display never goes dark.
xset s off s noblank -dpms 2>/dev/null || true

export KIOSK_NIGHTLY_RESTART_HOUR=${KIOSK_NIGHTLY_RESTART_HOUR:-4}

# Electron userData dirs: kiosk = default app name "Electron", wallpaper =
# package.json name "weather-wallpaper".
_KIOSK_DATA_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/Electron"
_WALLPAPER_DATA_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/weather-wallpaper"

sup_log "starting (pid=$$, electron=$ELECTRON_BIN)"
sup_log "log files:"
sup_log "  supervisor:         $SUPERVISOR_LOG"
sup_log "  kiosk-electron:     $KIOSK_ELECTRON_LOG"
sup_log "  wallpaper-electron: $WALLPAPER_ELECTRON_LOG"
sup_log "  kiosk-app:          $_KIOSK_DATA_DIR/logs/kiosk.log"
sup_log "  wallpaper-app:      $_WALLPAPER_DATA_DIR/logs/wallpaper.log"

# ---- Wallpaper supervisor loop -----------------------------------------------
run_wallpaper_loop() {
  local WALL_PID=""
  trap 'kill -TERM "${WALL_PID:-}" 2>/dev/null; exit 0' TERM INT
  trap '' HUP
  local crash_count=0
  local crash_window_start
  crash_window_start=$(date +%s)

  while true; do
    if [ -f "$QUIT_FLAG" ]; then
      sup_log "wallpaper loop: quit flag — stopping"
      break
    fi

    sup_log "wallpaper: launching (crash_count=$crash_count)"
    ELECTRON_ENABLE_LOGGING=1 setsid "$ELECTRON_BIN" "$PROJECT_DIR" \
      > >(tee -a "$WALLPAPER_ELECTRON_LOG") 2>&1 &
    WALL_PID=$!

    wait "$WALL_PID" 2>/dev/null
    local EXIT_CODE=$?
    WALL_PID=""

    if [ -f "$QUIT_FLAG" ]; then
      sup_log "wallpaper: exited ($(decode_exit $EXIT_CODE)) and quit requested — stopping"
      break
    fi

    sup_log "wallpaper: exited with $(decode_exit $EXIT_CODE) — will restart"

    local now
    now=$(date +%s)
    local elapsed=$(( now - crash_window_start ))
    if [ "$elapsed" -le 120 ]; then
      crash_count=$(( crash_count + 1 ))
    else
      crash_count=1
      crash_window_start=$now
    fi

    if [ "$crash_count" -gt 5 ]; then
      sup_log "wallpaper: too many restarts ($crash_count in ${elapsed}s) — backing off 60s"
      sleep 60
      crash_count=0
      crash_window_start=$(date +%s)
    else
      sleep 3
    fi
  done
  sup_log "wallpaper loop exiting"
}

# ---- Kiosk supervisor loop ---------------------------------------------------
run_kiosk_loop() {
  local KIOSK_PID=""
  trap 'kill -TERM "${KIOSK_PID:-}" 2>/dev/null; exit 0' TERM INT
  trap '' HUP
  local crash_count=0
  local crash_window_start
  crash_window_start=$(date +%s)
  local consecutive_seg=0
  local GPU_FLAG="$PID_DIR/kiosk-gpu-off"
  local KIOSK_DISABLE_GPU=0

  # Persist GPU fallback across supervisor restarts.
  if [ -f "$GPU_FLAG" ]; then
    KIOSK_DISABLE_GPU=1
    sup_log "kiosk: GPU fallback active (persistent flag found)"
  fi

  while true; do
    if [ -f "$QUIT_FLAG" ]; then
      sup_log "kiosk loop: quit flag — stopping"
      break
    fi

    sup_log "kiosk: launching (crash_count=$crash_count$( [ "$KIOSK_DISABLE_GPU" = "1" ] && echo ", gpu-disabled" || echo ", gpu-on"))"
    if [ "$KIOSK_DISABLE_GPU" = "1" ]; then
      ELECTRON_ENABLE_LOGGING=1 setsid "$ELECTRON_BIN" "$PROJECT_DIR/kiosk-main.js" --disable-gpu \
        > >(tee -a "$KIOSK_ELECTRON_LOG") 2>&1 &
    else
      ELECTRON_ENABLE_LOGGING=1 setsid "$ELECTRON_BIN" "$PROJECT_DIR/kiosk-main.js" \
        > >(tee -a "$KIOSK_ELECTRON_LOG") 2>&1 &
    fi
    KIOSK_PID=$!

    wait "$KIOSK_PID" 2>/dev/null
    local EXIT_CODE=$?
    KIOSK_PID=""

    if [ -f "$QUIT_FLAG" ]; then
      sup_log "kiosk: exited ($(decode_exit $EXIT_CODE)) and quit requested — stopping"
      break
    fi

    sup_log "kiosk: exited with $(decode_exit $EXIT_CODE) — will restart"

    # GPU crash detection: SIGSEGV=139, SIGABRT=134, SIGTRAP=133.
    # After 2 consecutive low-level crashes, disable GPU acceleration.
    if [ "$EXIT_CODE" = "139" ] || [ "$EXIT_CODE" = "134" ] || [ "$EXIT_CODE" = "133" ]; then
      consecutive_seg=$(( consecutive_seg + 1 ))
      if [ "$KIOSK_DISABLE_GPU" != "1" ] && [ "$consecutive_seg" -ge 2 ]; then
        sup_log "kiosk: fallback: GPU disabled (${consecutive_seg} consecutive crash exits)"
        KIOSK_DISABLE_GPU=1
        touch "$GPU_FLAG"
      fi
    else
      consecutive_seg=0
    fi

    local now
    now=$(date +%s)
    local elapsed=$(( now - crash_window_start ))
    if [ "$elapsed" -le 120 ]; then
      crash_count=$(( crash_count + 1 ))
    else
      crash_count=1
      crash_window_start=$now
    fi

    if [ "$crash_count" -gt 5 ]; then
      sup_log "kiosk: too many restarts ($crash_count in ${elapsed}s) — backing off 60s"
      sleep 60
      crash_count=0
      crash_window_start=$(date +%s)
    else
      sleep 1
    fi
  done
  sup_log "kiosk loop exiting"
}

# ---- Launch both loops -------------------------------------------------------

if [ "${ENABLE_KIOSK:-1}" = "0" ]; then
  sup_log "ENABLE_KIOSK=0 — running wallpaper only (no kiosk loop)"
  run_wallpaper_loop &
  WALLPAPER_LOOP_PID=$!
  wait "$WALLPAPER_LOOP_PID" 2>/dev/null || true
  rm -f "$LAUNCHER_PID_FILE"
  exit 0
fi

# Wallpaper process starts first; the kiosk cluster follows after 15 s.
# This matches the xwinwrap-launch.sh startup order -- the wallpaper window
# must be established before the kiosk panels appear on top of it.
run_wallpaper_loop &
WALLPAPER_LOOP_PID=$!

sup_log "wallpaper loop started (pid=$WALLPAPER_LOOP_PID); waiting 15s before kiosk"
sleep 15

run_kiosk_loop &
KIOSK_LOOP_PID=$!
sup_log "kiosk loop started (pid=$KIOSK_LOOP_PID)"

wait "$WALLPAPER_LOOP_PID" 2>/dev/null || true
wait "$KIOSK_LOOP_PID"     2>/dev/null || true

rm -f "$LAUNCHER_PID_FILE"
sup_log "supervisor exiting"
