#!/bin/sh
# ---------------------------------------------------------------------------
# export.sh -- write the handwriting back into the PDF the NAS already has.
#
# GET /download/<uuid>/pdf asks xochitl itself for the document with the ink
# burned in, so the fidelity is the device's own and there is no stroke
# renderer here at all.  That endpoint is bound to 10.11.99.1:80 (usb0/usb1)
# but it keeps listening with no cable attached and is reachable locally, so
# this runs on battery, offline, with nothing plugged in.
#
# The result REPLACES the file at its own path in the sync folder:
#     Work/Project/note.pdf   ->  same path, now with the ink in it
# A native notebook, which has no source PDF, is written at its library path
# with a .pdf suffix and registered in uuid-map.tsv so the importer and the
# delete pass treat it like any other synced document.
#
# Replacing is a rename, so the base PDF in the document store keeps its own
# inode and xochitl always renders onto a clean page -- the ink is never
# burned in twice.
#
# Timing: a document is exported once its ink has been still for SETTLE
# minutes, which is what closing it on the tablet looks like from here.
# ---------------------------------------------------------------------------

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
DONE="$BASE/exported.tsv"
MAP="$BASE/uuid-map.tsv"
STATE="$BASE/imported.list"
NASDEL="$BASE/nas-deleted.tsv"
MARK="$BASE/last-export"
LOCK="$BASE/exp-lock"
TMP="$BASE/tmp"
HOST=$XO_HOST                # xochitl's own web interface
ONLY="$1"                    # optional: export just this one uuid (testing)

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') exp: $*" >> "$LOG"; }
field() { sed -n "s/.*\"$2\": *\"\([^\"]*\)\".*/\1/p" "$1" | head -n 1; }

. "$BASE/lib-lock.sh"; if ! take_lock "$LOCK"; then exit 0; fi
trap 'rm -rf "$LOCK"; rm -f "$TMP"/exp.*' EXIT INT TERM
mkdir -p "$TMP"
touch "$DONE" "$MAP" "$STATE" "$NASDEL"

# ---- cheap early-out: has any ink changed since the last clean pass? ------
if [ -z "$ONLY" ] && [ -f "$MARK" ]; then
    if [ -z "$(find "$STORE" -maxdepth 2 -name '*.rm' -newer "$MARK" 2>/dev/null | head -n 1)" ]; then
        exit 0
    fi
fi

# ---- the renderer has to be listening ------------------------------------
if ! wget -q -T 8 -O /dev/null "http://$HOST/" 2>/dev/null; then
    now=$(date +%s)
    last=$(cat "$BASE/exp-nolistener" 2>/dev/null | tr -dc 0-9)
    if [ -z "$last" ] || [ $((now - last)) -gt 3600 ]; then
        echo "$now" > "$BASE/exp-nolistener"
        log "xochitl's renderer is not listening on $HOST -- retrying later"
    fi
    exit 0
fi
rm -f "$BASE/exp-nolistener"

IDX="$TMP/exp.index.$$"
awk -f "$BASE/mkindex.awk" "$STORE"/*.metadata > "$IDX"

: > "$TMP/exp.seen"
: > "$TMP/exp.hot"

# ---- which documents are worth examining at all? ---------------------------
# walk.awk builds every document's library path in one pass; the recursive
# shell walk it replaces forked an awk and a subshell per folder and per
# document.
#
# Then: a full pass stats all 74 ink documents, five seconds, and that used to
# happen on every writing session. Once a clean pass has been recorded only two
# kinds of document can need anything -- one whose ink has changed since that
# mark, and one that has never been exported -- so only those are examined.
# The tidy-up of stale export records needs the whole picture, so it is left
# for a full pass (after a reboot, or when the mark is cleared).
awk -f "$BASE/walk.awk" "$IDX" > "$TMP/exp.walk"
LIST="$TMP/exp.list"
FILTER=0
if [ -z "$ONLY" ] && [ -f "$MARK" ]; then
    find "$STORE" -maxdepth 2 -name '*.rm' -newer "$MARK" 2>/dev/null \
        | sed 's|/[^/]*$||; s|.*/||' | sort -u > "$TMP/exp.cand"
    cut -f1 "$DONE" | sort -u > "$TMP/exp.done"
    # ... plus any document that has ink but was never exported, so a pass that
    # failed is retried. It has to be real ink: xochitl keeps an empty <uuid>/
    # directory for many documents, and testing for the directory alone dragged
    # sixty ink-free documents into every pass.
    find "$STORE" -maxdepth 2 -name '*.rm' 2>/dev/null \
        | sed 's|/[^/]*$||; s|.*/||' | sort -u \
        | grep -vxF -f "$TMP/exp.done" >> "$TMP/exp.cand" 2>/dev/null
    sort -u "$TMP/exp.cand" > "$TMP/exp.cand2" && mv "$TMP/exp.cand2" "$TMP/exp.cand"
    if [ -s "$TMP/exp.cand" ]; then
        FILTER=1
        grep -F -f "$TMP/exp.cand" "$TMP/exp.walk" > "$LIST" 2>/dev/null || : > "$LIST"
    fi
fi
[ "$FILTER" = 1 ] || cp "$TMP/exp.walk" "$LIST"

while IFS='	' read -r id rel; do
    [ -n "$ONLY" ] && [ "$ONLY" != "$id" ] && continue
    [ -d "$STORE/$id" ] || continue
    # a document the NAS dropped: it stays on the tablet, but its ink must
    # not be written back, or the deletion on the NAS would undo itself
    grep -qF "	$id" "$NASDEL" 2>/dev/null && continue
    pages=$(ls "$STORE/$id"/*.rm 2>/dev/null | wc -l)
    [ "${pages:-0}" -gt 0 ] || continue
    echo "$id" >> "$TMP/exp.seen"

    # where this document lives in the sync folder
    dstrel=$(awk -F'\t' -v i="$id" '$2==i {print $1; exit}' "$MAP")
    if [ -n "$dstrel" ]; then
        known=1
    else
        known=0
        dstrel="$rel.pdf"
        owner=$(awk -F'\t' -v r="$dstrel" '$1==r {print $2; exit}' "$MAP")
        if [ -n "$owner" ] && [ "$owner" != "$id" ]; then
            dstrel="$rel ($(echo "$id" | cut -c1-4)).pdf"
        fi
    fi
    dst="$WATCH/$dstrel"

    # a stamp that changes whenever the ink does
    stamp=$(ls -l "$STORE/$id"/*.rm 2>/dev/null | awk '{s+=$5; n++} END {print n "-" s}')
    if [ -f "$dst" ] && grep -qxF "$id	$stamp	$(wc -c < "$dst" 2>/dev/null || echo 0)" "$DONE"; then
        continue
    fi

    # still being written?  then the document is open -- come back later
    if [ -n "$(find "$STORE/$id" -name '*.rm' -mmin -$SETTLE 2>/dev/null | head -n 1)" ]; then
        echo "$id" >> "$TMP/exp.hot"
        continue
    fi

    mkdir -p "$(dirname "$dst")"
    tmpf="$TMP/exp.dl.$$"
    rm -f "$tmpf"
    if ! wget -q -T 300 -O "$tmpf" "http://$HOST/download/$id/pdf" 2>/dev/null; then
        log "FAILED download for \"$rel\""
        rm -f "$tmpf"
        continue
    fi
    sz=$(wc -c < "$tmpf" 2>/dev/null || echo 0)
    magic=$(dd if="$tmpf" bs=5 count=1 2>/dev/null)
    if [ "${sz:-0}" -lt 1024 ] || [ "$magic" != "%PDF-" ]; then
        log "FAILED \"$rel\" -- not a PDF ($sz bytes)"
        rm -f "$tmpf"
        continue
    fi

    # rename over the synced copy; the store's own PDF keeps its inode
    mv "$tmpf" "$dst" || { log "FAILED to replace $dstrel"; rm -f "$tmpf"; continue; }

    # teach the importer and the delete pass about it
    grep -vF "$dstrel|" "$STATE" > "$STATE.new" 2>/dev/null && mv "$STATE.new" "$STATE"
    printf '%s|%s\n' "$dstrel" "$sz" >> "$STATE"
    [ "$known" = 1 ] || printf '%s\t%s\n' "$dstrel" "$id" >> "$MAP"

    grep -v "^$id	" "$DONE" > "$DONE.new" 2>/dev/null && mv "$DONE.new" "$DONE"
    printf '%s\t%s\t%s\n' "$id" "$stamp" "$sz" >> "$DONE"
    if [ "$known" = 1 ]; then
        log "ink written into $dstrel ($sz bytes, $pages page(s) of ink)"
    else
        log "notebook exported as $dstrel ($sz bytes, $pages page(s) of ink, new on the NAS)"
    fi
done < "$LIST"

# ---- forget documents whose ink or document is gone ----------------------
if [ -z "$ONLY" ] && [ "$FILTER" = 0 ] && [ -s "$TMP/exp.seen" ]; then
    while IFS='	' read -r id stamp; do
        grep -qxF "$id" "$TMP/exp.seen" && continue
        rel=$(awk -F'\t' -v i="$id" '$2==i {print $1; exit}' "$MAP")
        grep -v "^$id	" "$DONE" > "$DONE.new" 2>/dev/null && mv "$DONE.new" "$DONE"
        log "ink gone, forgetting export for ${rel:-$id}"
    done < "$DONE"
fi

# Only remember this pass as complete when nothing was left for later; a
# document that was still being written has to be picked up next time.
[ -n "$ONLY" ] || [ -s "$TMP/exp.hot" ] || touch "$MARK"
exit 0
