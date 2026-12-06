#!/bin/sh
# ---------------------------------------------------------------------------
# take_lock <lockdir>
#
# A lock dir also records the pid that holds it.  A lock is stale only when
# that pid is really gone (/proc check) and the dir is older than 5 minutes;
# a lock held by a live process is never stolen, however long it has run.
# Stealing a live lock once let two runs share their temp files and corrupted
# the ink manifest, so the pid check is the important part here.
# ---------------------------------------------------------------------------

take_lock() {
    _l="$1"
    if mkdir "$_l" 2>/dev/null; then
        echo $$ > "$_l/pid"
        return 0
    fi
    _p=$(cat "$_l/pid" 2>/dev/null | tr -dc 0-9)
    if [ -n "$_p" ] && [ -d "/proc/$_p" ]; then
        return 1                                  # a live run holds it
    fi
    if [ -z "$(find "$_l" -maxdepth 0 -mmin +5 2>/dev/null)" ]; then
        return 1                                  # young, pid may not be written yet
    fi
    rm -rf "$_l"
    echo "$(date '+%Y-%m-%d %H:%M:%S') lock: cleared a stale lock $_l (pid ${_p:-unknown} gone)" \
        >> "${LOG:-/home/root/rm-nas-import/import.log}"
    if mkdir "$_l" 2>/dev/null; then
        echo $$ > "$_l/pid"
        return 0
    fi
    return 1
}
