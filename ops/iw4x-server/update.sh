#!/usr/bin/env bash
set -euo pipefail

BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$BASE/server.env"
SHOTCALLER_BIN="${SHOTCALLER_BIN:-shotcaller}"

EXCLUDES=(
  --exclude=/players/
  --exclude=/cache/
  --exclude=/sentry/
  --exclude=/main/iw4x/stage/
  --exclude=/zone/iw4x/stage/
  --exclude=/iw4x-launcher
  --exclude=/steam_appid.txt
  --exclude=/zone-conversion.log
  --exclude=/userraw/server.cfg
  --exclude=/userraw/secrets.cfg
  --exclude=/userraw/games_mp.log
  --exclude=/userraw/scriptdata/
  --exclude=/userraw/logs/
  --exclude=/userraw/demos/
  --exclude=/userraw/scripts/mp/shotcaller.gsc
  --exclude=/userraw/scripts/_customcallbacks.gsc
  --exclude=/userraw/maps/mp/shotcaller/
)

# Prints where the server copy lives: a directory, or user@host:path when REMOTE_SSH names the guest it runs in.
target() {
  if [ -n "${REMOTE_SSH:-}" ]; then
    echo "$REMOTE_USER@${REMOTE_HOST:-127.0.0.1}:${REMOTE_BASE:-server}/game/"
  else
    echo "$BASE/game/"
  fi
}

# Runs rsync against the server copy, over ssh to the guest when there is one.
sync_copy() {
  if [ -n "${REMOTE_SSH:-}" ]; then
    rsync -a -e "ssh $REMOTE_SSH" "$@" "${EXCLUDES[@]}" "$STEAM_GAME_DIR/" "$(target)"
  else
    rsync -a "$@" "${EXCLUDES[@]}" "$STEAM_GAME_DIR/" "$(target)"
  fi
}

# Restarts the game server unit, inside the guest when there is one.
restart_server() {
  if [ -n "${REMOTE_SSH:-}" ]; then
    ssh $REMOTE_SSH "$REMOTE_USER@${REMOTE_HOST:-127.0.0.1}" "systemctl --user restart $UNIT"
  else
    systemctl --user restart "$UNIT"
  fi
}

# Prints the files the Steam install has that the server copy lacks or has different, one per line.
pending_changes() {
  sync_copy --itemize-changes --dry-run | grep -v '^\.d' || true
}

# Prints how many humans are on the server, or a large number when it cannot be asked.
humans_online() {
  "$SHOTCALLER_BIN" -c "$SHOTCALLER_CONFIG" players 2>/dev/null || echo 99
}

# Succeeds when a process is running from the Steam install, which is the game itself.
client_running() {
  local proc
  for proc in /proc/[0-9]*; do
    [ "$(readlink "$proc/cwd" 2>/dev/null)" = "$STEAM_GAME_DIR" ] && return 0
  done
  return 1
}

# Brings the Steam install up to the latest IW4x release with the official launcher, when it is installed there and the game is closed.
update_client() {
  [ -x "$STEAM_GAME_DIR/iw4x-launcher" ] || return 0
  if client_running; then
    echo "the game is running: client update postponed"
    return 0
  fi
  (cd "$STEAM_GAME_DIR" && ./iw4x-launcher --skip-launch --no-shortcuts --no-connect-protocol </dev/null >/dev/null 2>&1) \
    || echo "the IW4x launcher failed; see $STEAM_GAME_DIR/cache"
}

update_client
changes="$(pending_changes)"
if [ -z "$changes" ]; then
  echo "server copy is up to date"
  exit 0
fi

echo "$(printf '%s\n' "$changes" | wc -l) files differ from $STEAM_GAME_DIR"
humans="$(humans_online)"
if [ "$humans" != "0" ] && [ "${FORCE:-0}" != "1" ]; then
  echo "$humans humans online: update postponed until the server is empty"
  exit 0
fi

sync_copy
restart_server
echo "updated and restarted $UNIT"
