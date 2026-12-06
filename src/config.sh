# shellcheck shell=sh
# ---------------------------------------------------------------------------
# config.sh -- every setting the scripts share, in one place.
#
# Sourced (never run) by each script, which finds it next to itself.  Every
# value can be overridden two ways, highest priority first:
#   1. config.local next to this file (plain VAR=value lines; install.sh
#      never overwrites it)
#   2. the environment, e.g.  SETTLE=5 ./export.sh
# Anything not set falls back to the defaults below.
#
# If you change BASE, WATCH or STORE, run install.sh again: the systemd units
# name those paths and the installer rewrites them.
# ---------------------------------------------------------------------------

case "$0" in */*) RMNAS_HERE=${0%/*} ;; *) RMNAS_HERE=. ;; esac
[ -f "$RMNAS_HERE/config.local" ] && . "$RMNAS_HERE/config.local"

# Where the scripts, their state and their log live.
: "${BASE:=/home/root/rm-nas-import}"
# The folder Syncthing keeps in step with the NAS.
: "${WATCH:=/home/root/shared-reMarkable}"
# xochitl's document store.
: "${STORE:=/home/root/.local/share/remarkable/xochitl}"

# xochitl's own web interface (the one the USB web UI uses).  It is bound to
# the USB network address but listens with no cable attached.
: "${XO_HOST:=10.11.99.1}"

# Minutes a document's ink must be still before it is exported.
: "${SETTLE:=1}"

# 0 = a file deleted on the NAS is NOT removed from the tablet, only noted.
# 1 = move the document to the tablet's trash (needs a xochitl restart to show).
: "${APPLY_NAS_DELETES:=0}"

# Safety limits for deletes.sh.  More than this many in one pass is treated as
# a fault (an unmounted folder, an unreadable store), not as intent, and the
# pass is refused with the list written to needs-review.txt.
: "${MAX_DEL:=5}"        # deletions on either side
: "${MAX_TRASH:=50}"     # moves into the recycle bin (reversible)
: "${MAX_MOVE:=100}"     # files following a move/rename on the tablet
: "${MIN_DOCS:=50}"      # the store holding fewer documents means "unreadable"

# Syncthing: its home directory (config.xml lives there) and its REST API.
: "${ST_HOME:=/home/root/.config/syncthing}"
: "${ST_API:=https://127.0.0.1:8384}"
# The Syncthing folder ID install.sh creates; the NAS must use the same ID.
: "${ST_FOLDER:=remarkable}"
# Where install.sh puts the Syncthing binary.
: "${ST_BIN:=/home/root/.local/bin/syncthing}"

# The one log every script appends to.
: "${LOG:=$BASE/import.log}"
