#!/bin/sh
# ---------------------------------------------------------------------------
# netlog.sh -- one line every couple of minutes about where this tablet is and
# whether Syncthing is actually talking to the NAS.  Diagnostic only: it reads,
# never writes anything but its own log, so it can be deleted at any time.
#
# The point is to settle the "does it sync away from home?" question with
# evidence instead of guessing: take the tablet out, bring it back, read
# netlog.log in the install directory (BASE).
# ---------------------------------------------------------------------------

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
LOG="$BASE/netlog.log"         # its own log, not import.log
CFG="$ST_HOME/config.xml"

K=$(grep -o '<apikey>[^<]*' "$CFG" 2>/dev/null | cut -d'>' -f2)
[ -n "$K" ] || exit 0
api() { wget -q --no-check-certificate --header="X-API-Key: $K" -O - "$1" 2>/dev/null; }

DEV=$(grep -o '<device id="[^"]*"' "$CFG" | sed 's/.*id="//;s/"//' | sed -n 2p)
FID=$(grep -o '<folder id="[^"]*"' "$CFG" | sed 's/.*id="//;s/"//' | head -n 1)

net=$(ip -o addr show 2>/dev/null | awk '/inet /&&!/ lo /{printf "%s=%s ", $2, $4}')
ssid=$(iw dev wlan0 link 2>/dev/null | sed -n 's/.*SSID: *//p' | head -n 1)
[ -n "$ssid" ] || ssid="-"

c=$(api "$ST_API/rest/system/connections" | tr -d ' \n')
if [ -z "$c" ]; then
    echo "$(date '+%F %T') ssid=$ssid $net syncthing=unreachable" >> "$LOG"
    exit 0
fi

seg=${c#*\"$DEV\":\{}
seg=${seg%%\}*}
st=$(echo "$seg"  | grep -o '"connected":[a-z]*' | head -n 1 | cut -d: -f2)
ad=$(echo "$seg"  | grep -o '"address":"[^"]*"' | head -n 1 | cut -d'"' -f4)
ty=$(echo "$seg"  | grep -o '"type":"[^"]*"' | head -n 1 | cut -d'"' -f4)
cp=$(api "$ST_API/rest/db/completion?folder=$FID&device=$DEV" \
     | tr -d ' \n' | grep -o '"completion":[0-9.]*' | cut -d: -f2)

# Sampling LastOpen: if it names the document currently on screen, the sleep
# reload can skip the moments when one is open, so nobody loses their
# place. Whether xochitl writes it live is exactly what this sampling settles.
op=$(grep '^LastOpen=' /home/root/.config/remarkable/xochitl.conf 2>/dev/null | head -n 1 | tr -d '\r')
op=${op#LastOpen=@ByteArray(}
op=${op%)}

echo "$(date '+%F %T') ssid=$ssid $net nas_connected=${st:-?} via=${ty:-none} addr=${ad:--} nas_has=${cp:-?}% open=${op:--}" >> "$LOG"

# keep the log small
if [ "$(wc -l < "$LOG")" -gt 2000 ]; then
    tail -n 1000 "$LOG" > "$LOG.trim" && mv "$LOG.trim" "$LOG"
fi
exit 0
