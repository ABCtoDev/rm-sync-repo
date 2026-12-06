#!/bin/sh
# ---------------------------------------------------------------------------
# install.sh -- install remarkable-nas-sync on a reMarkable.  Run as root ON
# THE TABLET, from a copy of this repository (remote-install.sh makes that
# copy for you).  Safe to run again: every step checks before it acts.
#
#   sh install.sh [--with-netlog] [--nas-device <NAS-DEVICE-ID>]
#
#   --with-netlog        also enable the netlog diagnostic timer
#   --nas-device <ID>    add the NAS as a Syncthing device and share the
#                        folder with it, so no UI step is needed on the tablet
#
# It never restarts xochitl.  After a firmware update (which wipes /etc and so
# every unit) run /home/root/rm-nas-import/reinstall.sh, or this again.
# ---------------------------------------------------------------------------

set -u

say()  { printf '%s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

case "$0" in */*) HERE=${0%/*} ;; *) HERE=. ;; esac
HERE=$(cd "$HERE" && pwd)

WITH_NETLOG=
NAS_DEVICE=
while [ $# -gt 0 ]; do
    case "$1" in
        --with-netlog) WITH_NETLOG=1 ;;
        --nas-device)  [ $# -ge 2 ] || die "--nas-device needs a device ID"
                       NAS_DEVICE=$2; shift ;;
        -h|--help)     sed -n '2,16p' "$0"; exit 0 ;;
        *)             die "unknown option: $1 (see --help)" ;;
    esac
    shift
done

# ---- is this a reMarkable, and are we root? --------------------------------
if [ ! -d /home/root ] || [ ! -x /usr/bin/xochitl ]; then
    say "This does not look like a reMarkable (no /home/root or /usr/bin/xochitl)."
    say "install.sh is meant to run ON the tablet. From a PC, use:"
    say "    ./remote-install.sh root@<tablet-address>"
    exit 1
fi
[ "$(id -u)" = 0 ] || die "please run this as root"
command -v systemctl >/dev/null 2>&1 || die "systemctl not found; this firmware is not supported"

# ---- where the sources are --------------------------------------------------
# From a clone: scripts in src/, units in units/.  From an installed copy
# (reinstall.sh): everything flat in BASE, units in BASE/units.
if [ -f "$HERE/src/config.sh" ]; then SRC="$HERE/src"; else SRC="$HERE"; fi
UNITS_SRC="$HERE/units"
[ -f "$SRC/config.sh" ] || die "config.sh not found next to install.sh or in src/"
[ -d "$UNITS_SRC" ]     || die "units/ not found next to install.sh"
[ -f "$HERE/syncthing.pin" ] || die "syncthing.pin not found next to install.sh"

# Settings: the shipped defaults, plus an existing config.local if there is one.
_cfg_dir=${BASE:-/home/root/rm-nas-import}
if [ -f "$_cfg_dir/config.local" ] && [ ! -f "$SRC/config.local" ]; then
    . "$_cfg_dir/config.local"
fi
. "$SRC/config.sh"
. "$HERE/syncthing.pin"
: "${ST_FOLDER:=remarkable}"
UNIT_DIR=/etc/systemd/system

# ---- Syncthing must not already be running from somewhere else --------------
step "Checking for another Syncthing"
if pidof syncthing >/dev/null 2>&1 \
   && ! systemctl is-active -q rm-nas-syncthing.service 2>/dev/null; then
    say "A Syncthing process is already running that this installer did not start:"
    ps 2>/dev/null | grep '[s]yncthing' | sed 's/^/    /'
    say "Two copies would fight over port 8384 and the same config. Stop and"
    say "disable the other one (or remove it) and run this again."
    exit 1
fi
say "ok"

# ---- Syncthing binary --------------------------------------------------------
step "Syncthing $ST_VERSION"
case "$(uname -m)" in
    aarch64|arm64) ;;
    *) die "this installer ships an arm64 Syncthing; this tablet is $(uname -m)" ;;
esac
have_ver=
[ -x "$ST_BIN" ] && have_ver=$("$ST_BIN" version 2>/dev/null | awk '{print $2; exit}')
if [ "$have_ver" = "$ST_VERSION" ]; then
    say "already installed at $ST_BIN"
else
    command -v sha256sum >/dev/null 2>&1 || die "sha256sum not found, cannot verify the download"
    work=/home/root/.cache/rm-nas-install
    mkdir -p "$work"
    tgz="$work/$ST_ASSET"
    if [ -f "$HERE/vendor/$ST_ASSET" ]; then
        cp "$HERE/vendor/$ST_ASSET" "$tgz"
        say "using the copy remote-install.sh brought along"
    else
        url="https://github.com/syncthing/syncthing/releases/download/$ST_VERSION/$ST_ASSET"
        say "downloading $url"
        rm -f "$tgz"
        wget -q -O "$tgz" "$url" || die "download failed. Put $ST_ASSET into $HERE/vendor/ and run this again"
    fi
    got=$(sha256sum "$tgz" | awk '{print $1}')
    if [ "$got" != "$ST_SHA256" ]; then
        rm -f "$tgz"
        die "checksum mismatch for $ST_ASSET (got $got, expected $ST_SHA256)"
    fi
    say "checksum ok"
    rm -rf "$work/x"; mkdir -p "$work/x"
    gzip -dc "$tgz" | (cd "$work/x" && tar xf -) || die "could not unpack $ST_ASSET"
    bin=$(find "$work/x" -type f -name syncthing | head -n 1)
    [ -n "$bin" ] || die "no syncthing binary inside $ST_ASSET"
    mkdir -p "${ST_BIN%/*}"
    # replace atomically, so a running copy keeps its inode until restarted
    cp "$bin" "$ST_BIN.new" && chmod 755 "$ST_BIN.new" && mv "$ST_BIN.new" "$ST_BIN" \
        || die "could not install $ST_BIN"
    rm -rf "$work"
    say "installed $ST_BIN"
fi

# ---- Syncthing identity and config ------------------------------------------
step "Syncthing configuration in $ST_HOME"
mkdir -p "$ST_HOME"
if [ -f "$ST_HOME/config.xml" ] && [ -f "$ST_HOME/cert.pem" ]; then
    say "already configured"
else
    STNODEFAULTFOLDER=1 "$ST_BIN" generate --home="$ST_HOME" --no-port-probing >/dev/null \
        || die "syncthing generate failed"
    say "generated keys and config"
fi

# ---- the sync folder ---------------------------------------------------------
step "Sync folder $WATCH"
mkdir -p "$WATCH" "$WATCH/.stfolder"
say "ok"

# ---- scripts ---------------------------------------------------------------
step "Scripts into $BASE"
mkdir -p "$BASE" "$BASE/units"
for f in "$SRC"/*.sh "$SRC"/*.awk; do
    [ -f "$f" ] || continue
    n=${f##*/}
    case "$n" in install.sh|uninstall.sh|remote-install.sh) continue ;; esac
    [ "$f" -ef "$BASE/$n" ] || cp "$f" "$BASE/$n"
done
# the installer itself, so reinstall.sh works after a firmware update
for f in install.sh uninstall.sh syncthing.pin; do
    [ "$HERE/$f" -ef "$BASE/$f" ] || cp "$HERE/$f" "$BASE/$f"
done
for f in "$UNITS_SRC"/*; do
    [ -f "$f" ] || continue
    [ "$f" -ef "$BASE/units/${f##*/}" ] || cp "$f" "$BASE/units/"
done
chmod 755 "$BASE"/*.sh
chmod 644 "$BASE"/*.awk "$BASE/config.sh" "$BASE/syncthing.pin" "$BASE"/units/*
say "ok"

# A small library would trip deletes.sh's "store looks unreadable" guard
# (MIN_DOCS) on every pass.  Lower it once, in config.local, which this
# installer never rewrites after that.
if [ ! -f "$BASE/config.local" ] || ! grep -q '^MIN_DOCS=' "$BASE/config.local"; then
    ndocs=$(grep -l '"type": *"DocumentType"' "$STORE"/*.metadata 2>/dev/null | wc -l)
    if [ "${ndocs:-0}" -lt "$MIN_DOCS" ]; then
        m=$((ndocs / 2)); [ "$m" -ge 1 ] || m=1
        {
            echo "# Written by install.sh: the library had $ndocs document(s), fewer than"
            echo "# the default MIN_DOCS. Raise this as the library grows; it is the"
            echo "# smallest document count deletes.sh will believe is real."
            echo "MIN_DOCS=$m"
        } >> "$BASE/config.local"
        say "library has $ndocs document(s); set MIN_DOCS=$m in $BASE/config.local"
    fi
fi

# ---- systemd units -----------------------------------------------------------
step "systemd units into $UNIT_DIR"
# The units carry the default paths; rewrite them if config.local moved any.
installed=
for f in "$BASE"/units/*; do
    n=${f##*/}
    case "$n" in *.service|*.timer|*.path) ;; *) continue ;; esac
    sed -e "s|/home/root/rm-nas-import|$BASE|g" \
        -e "s|/home/root/shared-reMarkable|$WATCH|g" \
        -e "s|/home/root/.local/share/remarkable/xochitl|$STORE|g" \
        -e "s|/home/root/.local/bin/syncthing|$ST_BIN|g" \
        -e "s|/home/root/.config/syncthing|$ST_HOME|g" \
        "$f" > "$UNIT_DIR/$n.tmp" && mv "$UNIT_DIR/$n.tmp" "$UNIT_DIR/$n"
    installed="$installed $n"
done
systemctl daemon-reload
say "installed:$installed"

# Enable what has an [Install] section.  netlog only on request; the choice
# is remembered so reinstall.sh repeats it.
[ -n "$WITH_NETLOG" ] && touch "$BASE/.with-netlog"
[ -f "$BASE/.with-netlog" ] && WITH_NETLOG=1
for n in $installed; do
    f="$UNIT_DIR/$n"
    grep -q '^\[Install\]' "$f" || continue
    case "$n" in
        *netlog*)
            if [ -z "$WITH_NETLOG" ]; then
                systemctl disable -q --now "$n" 2>/dev/null
                continue
            fi ;;
    esac
    systemctl enable -q "$n" || say "WARN could not enable $n"
done

# Start or restart what runs now.  Units wanted by sleep.target are only
# enabled: they run when the device goes to sleep.  xochitl is never touched.
step "Starting"
systemctl restart rm-nas-syncthing.service || die "Syncthing did not start: journalctl -u rm-nas-syncthing"
for n in $installed; do
    f="$UNIT_DIR/$n"
    [ "$n" = rm-nas-syncthing.service ] && continue
    grep -q '^WantedBy=.*sleep\.target' "$f" && continue
    grep -q '^\[Install\]' "$f" || continue
    case "$n" in *netlog*) [ -n "$WITH_NETLOG" ] || continue ;; esac
    systemctl restart "$n" || say "WARN $n did not start: journalctl -u $n"
done
say "ok"

# ---- the folder, and optionally the NAS, in Syncthing ------------------------
api_key() { grep -o '<apikey>[^<]*' "$ST_HOME/config.xml" 2>/dev/null | cut -d'>' -f2; }
api_get() { wget -q --no-check-certificate --header="X-API-Key: $KEY" -O - "$ST_API$1" 2>/dev/null; }
api_post() { wget -q --no-check-certificate --header="X-API-Key: $KEY" \
                  --header="Content-Type: application/json" --post-data="$2" \
                  -O /dev/null "$ST_API$1" 2>/dev/null; }

step "Syncthing folder '$ST_FOLDER'"
KEY=
i=0
while [ $i -lt 30 ]; do
    KEY=$(api_key)
    [ -n "$KEY" ] && api_get /rest/system/ping | grep -q pong && break
    KEY=
    i=$((i + 1)); sleep 2
done
if [ -z "$KEY" ]; then
    say "WARN Syncthing's API did not answer within a minute. Add the folder in its UI:"
    say "     ID '$ST_FOLDER', path $WATCH, type Send & Receive."
else
    if [ -n "$NAS_DEVICE" ]; then
        case "$NAS_DEVICE" in
            *[!A-Z0-9-]*) die "that does not look like a Syncthing device ID: $NAS_DEVICE" ;;
        esac
        if api_get "/rest/config/devices/$NAS_DEVICE" >/dev/null; then
            say "NAS device already known"
        else
            api_post /rest/config/devices \
                "{\"deviceID\":\"$NAS_DEVICE\",\"name\":\"nas\",\"addresses\":[\"dynamic\"]}" \
                && say "added the NAS device" || say "WARN could not add the NAS device"
        fi
    fi
    if api_get "/rest/config/folders/$ST_FOLDER" >/dev/null; then
        say "folder already configured"
        if [ -n "$NAS_DEVICE" ] \
           && ! api_get "/rest/config/folders/$ST_FOLDER" | grep -q "$NAS_DEVICE"; then
            say "NOTE the folder exists but is not shared with that NAS yet. In the UI:"
            say "     Edit folder '$ST_FOLDER' -> Sharing -> tick the NAS."
        fi
    else
        devs=
        [ -n "$NAS_DEVICE" ] && devs="{\"deviceID\":\"$NAS_DEVICE\"}"
        api_post /rest/config/folders \
            "{\"id\":\"$ST_FOLDER\",\"label\":\"reMarkable\",\"path\":\"$WATCH\",\"type\":\"sendreceive\",\"devices\":[$devs]}" \
            && say "created folder '$ST_FOLDER' at $WATCH" \
            || say "WARN could not create the folder; add it in the UI (ID '$ST_FOLDER', path $WATCH)"
    fi
fi

# ---- what next ---------------------------------------------------------------
DEVICE_ID=$("$ST_BIN" device-id --home="$ST_HOME" 2>/dev/null)
cat <<EOF

------------------------------------------------------------------------------
 Installed.

 This tablet's Syncthing device ID:

     ${DEVICE_ID:-(run: $ST_BIN device-id --home=$ST_HOME)}

 Next, on the NAS's Syncthing UI:
   1. Add Remote Device -> paste the ID above.
   2. Add Folder -> Folder ID '$ST_FOLDER', your NAS folder as the path,
      Sharing: this tablet, Advanced: Send & Receive.
EOF
if [ -z "$NAS_DEVICE" ]; then
cat <<EOF
   3. Accept the NAS on the tablet. From your PC:
          ssh -L 8384:127.0.0.1:8384 root@<tablet-address>
      then open https://127.0.0.1:8384 (self-signed certificate) and accept
      the NAS device, and share folder '$ST_FOLDER' with it.
EOF
else
cat <<EOF
   3. Nothing to do on the tablet: the NAS is already added here.
      To look anyway:  ssh -L 8384:127.0.0.1:8384 root@<tablet-address>
      then open https://127.0.0.1:8384
EOF
fi
cat <<EOF

 Then drop a PDF into the NAS folder; it appears on the tablet.
 Log:       $LOG
 After a firmware update:  $BASE/reinstall.sh
 Uninstall:               $BASE/uninstall.sh
------------------------------------------------------------------------------
EOF
exit 0
