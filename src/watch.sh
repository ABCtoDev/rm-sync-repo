#!/bin/sh
# Waits on Syncthing's own event stream and runs an import pass whenever
# something lands anywhere in the synced folder, subfolders included.
# systemd .path units watch only one directory level; Syncthing already knows
# the whole tree, so we listen to it instead -- no filesystem polling. The
# event call is a long poll, so a wide window means fewer TLS handshakes.
#
# NOTE on ids: a filtered /rest/events subscription (events=...) keeps its OWN
# id sequence, unrelated to the global one. The ids we remember must therefore
# come from this same filtered stream, and a fresh start begins at 0.
#
# This script does NOT reload xochitl. A reload is a real xochitl restart --
# whatever document is open closes -- so it happens at exactly one moment:
# when the device goes to sleep, from rm-nas-sleep.service, behind the sleep
# screen. Going quiet is not enough: sitting in a meeting with a notebook open
# and not writing for fifteen minutes is normal, and closing that notebook
# would be far worse than a stale entry in the file list. rmnas.sh and
# deletes.sh raise the flag, the sleep hook clears it, and all this script does
# is say in the log that the screen is waiting.

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
CFG="$ST_HOME/config.xml"
SEEN="$BASE/last-event"
FLAG="$BASE/reload-needed"
NOTED="$BASE/reload-noted"
EVENTS='ItemFinished'          # remote pulls only; our own writes must not trigger a pass

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') watch: $*" >> "$LOG"; }
api() { wget -q --no-check-certificate --header="X-API-Key: $KEY" -O - "$1" 2>/dev/null; }

maybe_reload() {              # notices only; rm-nas-sleep.service does the work
    if [ ! -f "$FLAG" ]; then rm -f "$NOTED"; return 0; fi
    if [ ! -f "$NOTED" ]; then
        touch "$NOTED"
        log "a change is waiting for the screen -- it lands when the device next sleeps"
        return 0
    fi
    # A flag that has sat for hours means the device has not slept in all that
    # time. Nothing is broken -- the store is already right -- but say so.
    [ -n "$(find "$NOTED" -maxdepth 0 -mmin +360 2>/dev/null)" ] || return 0
    touch "$NOTED"
    log "WARN a change has waited 6h for the screen; the device has not slept since"
}

# A filtered /rest/events subscription keeps its OWN id sequence. A saved id
# from a different filter is meaningless, and asking for an id past the end of
# the new stream silently returns nothing for ever -- which is exactly how a
# NAS-side deletion once went unnoticed. So the filter is recorded next to the
# id, and the stream restarts from 0 whenever it changes.
FP="$BASE/last-event-filter"
if [ "$(cat "$FP" 2>/dev/null)" != "$EVENTS" ]; then
    echo 0 > "$SEEN"
    printf '%s\n' "$EVENTS" > "$FP"
    log "event filter is now [$EVENTS] -- restarting the event stream from 0"
fi

log "started"
"$BASE/rmnas.sh" import; "$BASE/deletes.sh"        # catch anything that arrived while we were down
maybe_reload

while :; do
    KEY=$(grep -o '<apikey>[^<]*' "$CFG" 2>/dev/null | cut -d'>' -f2)
    if [ -z "$KEY" ]; then sleep 30; continue; fi

    if [ -s "$SEEN" ]; then SINCE=$(cat "$SEEN"); else SINCE=0; fi

    OUT=$(api "$ST_API/rest/events?events=$EVENTS&since=$SINCE&timeout=180&limit=100")
    if [ -z "$OUT" ]; then sleep 10; continue; fi

    NEW=$(echo "$OUT" | grep -o '"id": *[0-9]*' | tail -n 1 | tr -dc 0-9)
    if [ -n "$NEW" ]; then
        echo "$NEW" > "$SEEN"
        "$BASE/rmnas.sh" import
        "$BASE/deletes.sh"
    fi

    maybe_reload
done
