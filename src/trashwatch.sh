#!/bin/sh
# ---------------------------------------------------------------------------
# trashwatch.sh -- the cheap guard behind the document-store watch.
#
# A systemd .path unit fires this whenever the store directory changes, which
# is every rename, move, trash, restore and delete xochitl makes.  Most of
# those are not deletions, so this builds the index (one awk pass, ~0.05s),
# compares a signature of "what exists and what is in the trash" with the last
# one, and only hands over to deletes.sh when that set actually changed.
# ---------------------------------------------------------------------------

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
SNAP="$BASE/trash-snapshot"
TMP="$BASE/tmp"

mkdir -p "$TMP"
IDX="$TMP/tw.index.$$"
NOW="$TMP/tw.now.$$"
trap 'rm -f "$IDX" "$NOW"' EXIT INT TERM

# Cheaper still: the signature can only change when a .metadata does, and the
# store directory also changes for thumbnails, page data and ink -- which is
# constantly, while writing. One find settles it without building the index.
if [ -f "$SNAP" ] \
   && [ -z "$(find "$STORE" -maxdepth 1 -name '*.metadata' -newer "$SNAP" 2>/dev/null | head -n 1)" ]; then
    exit 0
fi

awk -f "$BASE/mkindex.awk" "$STORE"/*.metadata > "$IDX" 2>/dev/null
[ -s "$IDX" ] || exit 0

awk -F'\t' '{ print ($3 == "trash" ? "T " : "A ") $1 }' "$IDX" | sort > "$NOW"

if [ -f "$SNAP" ] && cmp -s "$NOW" "$SNAP"; then
    exit 0
fi
cp "$NOW" "$SNAP"
exec "$BASE/deletes.sh"
