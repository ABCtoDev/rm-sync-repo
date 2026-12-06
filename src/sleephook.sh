#!/bin/sh
# Make pending store changes visible at the one moment it costs nothing.
#
# xochitl reads its document store once, at startup, and offers no API to make
# it look again -- so a document deleted on the NAS, or a folder we created, is
# only on screen after xochitl restarts. The restart itself is the one thing the
# user can see, so it happens here: systemd runs this script as the device goes
# to sleep, with the sleep screen already up and nobody watching.
#
# The kernel's own autosleep, which fires every few seconds while the device is
# idle, does not run sleep hooks -- only the real "going to sleep" transition
# does. That is exactly the moment we want.
#
# This systemd build calls hooks with before/after; upstream uses pre/post.
# Both are accepted so a firmware update cannot quietly disable this.

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
FLAG="$BASE/reload-needed"
XOVI_START=/home/root/xovi/start   # optional; used only if it exists, see below

case "$1" in
    pre|before) ;;
    *) exit 0 ;;
esac

[ -f "$FLAG" ] || exit 0

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') sleep-hook: $*" >> "$LOG"; }

# A deferred wait in watch.sh may be holding the same flag; it rechecks the flag
# every minute and gives up quietly once we have done the work.
log "device is going to sleep ($1 ${2:-unknown}) -- reloading xochitl now"

# The normal path is a plain `systemctl restart xochitl`.  Only one setup needs
# anything else: xovi installed WITHOUT its systemd drop-in, where a plain
# restart would bring xochitl back without its extensions.  There, and only
# if that file exists, xovi's own start script does the restart instead.
if [ -x "$XOVI_START" ] \
   && ! grep -qs xovi.so /etc/systemd/system/xochitl.service.d/*.conf; then
    timeout 90 "$XOVI_START" >/dev/null 2>&1
    rc=$?
elif command -v systemctl >/dev/null 2>&1; then
    timeout 90 systemctl restart xochitl >/dev/null 2>&1
    rc=$?
else
    log "ERROR no way to restart xochitl -- leaving the flag for watch.sh"
    exit 0
fi

if [ "$rc" = 0 ]; then
    rm -f "$FLAG"
    log "reload done behind the sleep screen"
else
    log "WARN restart returned $rc -- leaving the flag for watch.sh to retry"
fi
exit 0
