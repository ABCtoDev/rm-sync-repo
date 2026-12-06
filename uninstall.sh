#!/bin/sh
# ---------------------------------------------------------------------------
# uninstall.sh -- stop and remove everything install.sh set running.
# Run as root on the tablet:  sh /home/root/rm-nas-import/uninstall.sh
#
# It removes the systemd units only.  Documents, the sync folder, logs,
# state, the scripts and Syncthing's binary and config are left where they
# are, and listed at the end, so nothing you made is ever deleted by this.
# It does not restart xochitl.
# ---------------------------------------------------------------------------

set -u
case "$0" in */*) HERE=${0%/*} ;; *) HERE=. ;; esac
if [ -f "$HERE/config.sh" ]; then . "$HERE/config.sh"
elif [ -f "$HERE/src/config.sh" ]; then . "$HERE/src/config.sh"
else echo "config.sh not found next to uninstall.sh" >&2; exit 1; fi

[ "$(id -u)" = 0 ] || { echo "please run this as root" >&2; exit 1; }
UNIT_DIR=/etc/systemd/system

units=
for f in "$UNIT_DIR"/rm-nas-*.service "$UNIT_DIR"/rm-nas-*.timer "$UNIT_DIR"/rm-nas-*.path; do
    [ -f "$f" ] && units="$units ${f##*/}"
done

if [ -z "$units" ]; then
    echo "No rm-nas units are installed."
else
    # triggers first, so nothing starts a pass while the services stop
    for n in $units; do
        case "$n" in *.timer|*.path) systemctl disable -q --now "$n" 2>/dev/null ;; esac
    done
    for n in $units; do
        case "$n" in *.service) systemctl disable -q --now "$n" 2>/dev/null ;; esac
    done
    for n in $units; do rm -f "$UNIT_DIR/$n"; done
    systemctl daemon-reload
    systemctl reset-failed 2>/dev/null
    echo "Stopped, disabled and removed:$units"
fi

cat <<MSG

Left behind (delete by hand if you want them gone):
  your documents        still in the tablet's library, untouched
  the sync folder       $WATCH   (including .rmnas-trash/)
  logs and state        $BASE    (import.log, uuid-map.tsv, ...)
  Syncthing binary      $ST_BIN
  Syncthing config      $ST_HOME (its identity; keep it to re-pair as the same device)

Nothing was removed from the NAS. To remove the tablet there, delete the
device in the NAS's Syncthing UI.

Everything except your documents, in one go:
  rm -rf $BASE $WATCH $ST_BIN $ST_HOME
MSG
exit 0
