#!/bin/sh
# ---------------------------------------------------------------------------
# reinstall.sh -- put the systemd units back after a firmware update.
#
# A firmware update replaces the root filesystem and wipes /etc, and with it
# every unit this project installed.  /home/root survives: the scripts, their
# state, the Syncthing binary and its identity are all still here.  This runs
# the copy of install.sh that the first install left in this directory, which
# finds everything in place, downloads nothing, and only restores the units.
# Run it as root on the tablet after each update.  Any install.sh option
# (--with-netlog, --nas-device) is passed through.
# ---------------------------------------------------------------------------
case "$0" in */*) HERE=${0%/*} ;; *) HERE=. ;; esac
[ -f "$HERE/install.sh" ] || { echo "install.sh not found in $HERE; run install.sh from the repository instead" >&2; exit 1; }
exec sh "$HERE/install.sh" "$@"
