#!/bin/sh
# ---------------------------------------------------------------------------
# deletes.sh -- propagate deletions both ways between the sync folder and the
# reMarkable library.
#
#   file gone from the sync folder, document still on the tablet
#       -> NOT applied.  APPLY_NAS_DELETES=0 (the default, see config.sh): deleting
#          on the NAS leaves the document alone on the tablet, because the only
#          way to take it off the screen is a xochitl restart.  The path is
#          noted in nas-deleted.tsv so it is logged once, the classifier stops
#          re-reporting it, and export.sh will not write its ink back and so
#          quietly re-create the file on the NAS.  Put the file back on the NAS
#          and the note goes away by itself.  Set APPLY_NAS_DELETES=1 to get
#          the old behaviour (move the document to the tablet's trash).
#   document moved or renamed on the tablet
#       -> move the file in the sync folder to its new path, so the NAS mirrors
#          the library.  Renaming is the same thing: a document's path is its
#          folders plus its name.  Empty folders left behind are pruned.
#   document deleted on the tablet (moved to the trash)
#       -> move the file out of the sync folder into .rmnas-trash/, so it
#          disappears from the NAS folder straight away but is still there if
#          the document is restored
#   document restored from the tablet's trash
#       -> move the file back to its own path
#   document permanently gone (metadata gone, or "deleted": true)
#       -> purge the .rmnas-trash/ copy for good
#
# Deleting on the tablet only moves a document to the trash, so that is what
# has to be acted on; the recycle bin is what makes acting on it safe.  It
# lives inside the sync folder as a dot-directory, which the importer skips,
# so it rides to the NAS and costs nothing on the tablet.
#
# This script removes real files, so it refuses to act when anything looks off:
#   * .stfolder missing            -> the sync folder is not mounted/healthy
#   * the store has too few docs   -> the index is unreadable, not empty
#   * more than MAX_DEL on a side  -> something systemic, not a user deleting
# A refusal writes the list to needs-review.txt and changes nothing.
# Moves into the recycle bin are reversible, so they get a looser limit.
# ---------------------------------------------------------------------------

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
STATE="$BASE/imported.list"
MAP="$BASE/uuid-map.tsv"
TRASHED="$BASE/trashed.tsv"
BIN="$WATCH/.rmnas-trash"
FLAG="$BASE/reload-needed"
REVIEW="$BASE/needs-review.txt"
NASDEL="$BASE/nas-deleted.tsv"
LOCK="$BASE/del-lock"
TMP="$BASE/tmp"
MARK="$BASE/last-delpass"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') del: $*" >> "$LOG"; }

. "$BASE/lib-lock.sh"; if ! take_lock "$LOCK"; then exit 0; fi
trap 'rm -rf "$LOCK"; rm -f "$TMP"/del.*' EXIT INT TERM
mkdir -p "$TMP"
touch "$MAP" "$STATE" "$TRASHED" "$NASDEL"

# ---- guard: is the sync folder actually there? ----------------------------
if [ ! -d "$WATCH/.stfolder" ]; then
    log "REFUSING -- $WATCH/.stfolder is missing, the sync folder is not healthy"
    exit 1
fi

# ---- cheap early-out: has either side changed since the last clean pass? ---
# The .path units already run this script the moment the store or the sync
# folder changes, so the 20-minute timer is only a safety net and on a quiet
# device it has nothing to find. Walking 236 metadata files to discover that
# costs a third of a second every time, so look at timestamps first. Dot
# directories are skipped: .stfolder and the recycle bin change on their own.
if [ -z "$1" ] && [ -f "$MARK" ]; then
    if [ -z "$(find "$STORE" -maxdepth 1 -newer "$MARK" 2>/dev/null | head -n 1)" ] \
    && [ -z "$(find "$WATCH" -name '.*' -prune -o -newer "$MARK" -print 2>/dev/null | head -n 1)" ]; then
        exit 0
    fi
fi

# ---- build the store index -------------------------------------------------
IDX="$TMP/del.index"
awk -f "$BASE/mkindex.awk" "$STORE"/*.metadata > "$IDX"

ndocs=$(awk -F'\t' '$2=="DocumentType"' "$IDX" | wc -l)
if [ "${ndocs:-0}" -lt "$MIN_DOCS" ]; then
    log "REFUSING -- only $ndocs documents in the store, the index looks unreadable"
    exit 1
fi

parent_of() { awk -F'\t' -v i="$1" '$1==i {print $3; found=1; exit} END {if (!found) print "@gone"}' "$IDX"; }
is_dead()   { [ ! -f "$STORE/$1.metadata" ] || grep -q '"deleted": *true' "$STORE/$1.metadata" 2>/dev/null; }

# ---- first: restore or purge whatever is parked in the recycle bin ---------
: > "$TMP/del.keep"
n_back=0; n_purge=0
while IFS='	' read -r rel uuid; do
    [ -n "$uuid" ] || continue
    if is_dead "$uuid"; then
        rm -f "$BIN/$rel" 2>/dev/null
        grep -v "^$rel|" "$STATE" > "$STATE.new" 2>/dev/null && mv "$STATE.new" "$STATE"
        n_purge=$((n_purge + 1))
        log "purged from the recycle bin (deleted for good on the tablet): $rel"
        continue
    fi
    if [ "$(parent_of "$uuid")" = "trash" ]; then
        printf '%s\t%s\n' "$rel" "$uuid" >> "$TMP/del.keep"     # still in the trash
        continue
    fi
    # restored on the tablet -> put the file back where it belongs
    if [ -f "$BIN/$rel" ]; then
        mkdir -p "$(dirname "$WATCH/$rel")"
        if mv "$BIN/$rel" "$WATCH/$rel" 2>/dev/null; then
            printf '%s\t%s\n' "$rel" "$uuid" >> "$MAP"
            n_back=$((n_back + 1))
            log "restored to the sync folder (taken out of the tablet's trash): $rel"
            continue
        fi
    fi
    printf '%s\t%s\n' "$rel" "$uuid" >> "$MAP"                  # nothing to move back
    log "out of the trash but no file in the recycle bin, remapped: $rel"
done < "$TRASHED"
cp "$TMP/del.keep" "$TRASHED"
find "$BIN" -type d -empty -delete 2>/dev/null

# ---- documents the NAS dropped but the tablet keeps ------------------------
: > "$TMP/del.nkeep"
n_nback=0
while IFS='	' read -r rel uuid; do
    [ -n "$uuid" ] || continue
    if [ -f "$WATCH/$rel" ]; then
        n_nback=$((n_nback + 1))
        log "back on the NAS, syncing again: $rel"
        continue
    fi
    is_dead "$uuid" && continue          # gone on the tablet too: let it go stale
    printf '%s\t%s\n' "$rel" "$uuid" >> "$TMP/del.nkeep"
done < "$NASDEL"
cp "$TMP/del.nkeep" "$NASDEL"

# ---- refresh the map and classify, in one pass -----------------------------
# walk.awk turns the flat index into each document's library path, and
# classify.awk joins that against the map, the store's content files, the files
# actually in the sync folder, and the NAS deletions we deliberately ignore.
# This used to be a recursive shell walk plus two forks per document: about
# five hundred processes and five seconds, on a pass that runs every time
# anything arrives from the NAS. Both awk programs were checked against the old
# shell versions on the real library and on a sandbox covering every bucket.
WALK="$TMP/del.walk"
awk -f "$BASE/walk.awk" "$IDX" > "$WALK"
ls "$STORE" | awk '/\.pdf$|\.epub$/' > "$TMP/del.storef"
find "$WATCH" -type f 2>/dev/null | sed "s|^$WATCH/||" > "$TMP/del.have"
for b in new store nas bin move stale; do : > "$TMP/del.$b"; done
awk -v f_idx="$IDX" -v f_walk="$WALK" -v f_storef="$TMP/del.storef" \
    -v f_have="$TMP/del.have" -v f_nasdel="$NASDEL" -v f_map="$MAP" \
    -v out_new="$TMP/del.new"  -v out_store="$TMP/del.store" \
    -v out_nas="$TMP/del.nas"  -v out_bin="$TMP/del.bin" \
    -v out_move="$TMP/del.move" -v out_stale="$TMP/del.stale" \
    -f "$BASE/classify.awk" \
    "$IDX" "$WALK" "$TMP/del.storef" "$TMP/del.have" "$NASDEL" "$MAP"
if [ -s "$TMP/del.new" ]; then
    cat "$TMP/del.new" >> "$MAP"
    log "mapped $(wc -l < "$TMP/del.new") new document(s)"
fi

n_store=$(wc -l < "$TMP/del.store"); n_nas=$(wc -l < "$TMP/del.nas")
n_move=$(wc -l < "$TMP/del.move")
n_bin=$(wc -l < "$TMP/del.bin")

# ---- guard: a plausible number? -------------------------------------------
guard_store=0; [ "$APPLY_NAS_DELETES" = 1 ] && guard_store=$n_store
if [ "${guard_store:-0}" -gt "$MAX_DEL" ] || [ "${n_nas:-0}" -gt "$MAX_DEL" ] \
   || [ "${n_move:-0}" -gt "$MAX_MOVE" ] \
   || [ "${n_bin:-0}" -gt "$MAX_TRASH" ]; then
    {
        echo "$(date '+%Y-%m-%d %H:%M:%S')  deletion refused: too many at once"
        echo "would remove $n_store document(s) from the tablet:"
        cut -f1 "$TMP/del.store"
        echo "would remove $n_nas file(s) from the sync folder:"
        cut -f1 "$TMP/del.nas"
        echo "would move $n_bin file(s) into the recycle bin:"
        cut -f1 "$TMP/del.bin"
        echo "would follow $n_move move(s) or rename(s) from the tablet:"
        cut -f1,2 "$TMP/del.move"
        echo "nothing was changed. run '$0 --force' to apply after checking."
    } >> "$REVIEW"
    log "REFUSING -- $n_store tablet + $n_nas sync + $n_bin binned + $n_move moved at once. see needs-review.txt"
    [ "$1" = "--force" ] || exit 1
    log "--force given, applying anyway"
fi

# ---- apply -----------------------------------------------------------------
forget() { grep -vxF "$1	$2" "$MAP" > "$MAP.new" 2>/dev/null && mv "$MAP.new" "$MAP"
           grep -v "^$1|" "$STATE" > "$STATE.new" 2>/dev/null && mv "$STATE.new" "$STATE"; }

# A move is the only operation here that destroys nothing, so it goes first.
while IFS='	' read -r old new uuid; do
    [ -n "$uuid" ] || continue
    [ -f "$WATCH/$old" ] || { log "move skipped, $old is no longer there"; continue; }
    mkdir -p "$(dirname "$WATCH/$new")"
    if mv "$WATCH/$old" "$WATCH/$new" 2>/dev/null; then
        grep -vxF "$old	$uuid" "$MAP" > "$MAP.new" 2>/dev/null && mv "$MAP.new" "$MAP"
        printf '%s\t%s\n' "$new" "$uuid" >> "$MAP"
        sz=$(wc -c < "$WATCH/$new" 2>/dev/null)
        grep -v "^$old|" "$STATE" > "$STATE.new" 2>/dev/null && mv "$STATE.new" "$STATE"
        printf '%s|%s\n' "$new" "${sz:-0}" >> "$STATE"
        log "followed the tablet: $old -> $new"
        # prune whatever the file left empty behind it, but never the root
        d=$(dirname "$old")
        while [ "$d" != "." ] && [ -n "$d" ]; do
            rmdir "$WATCH/$d" 2>/dev/null || break
            d=$(dirname "$d")
        done
    else
        log "FAILED to move $old -> $new"
    fi
done < "$TMP/del.move"

while IFS='	' read -r rel uuid; do
    [ -n "$uuid" ] || continue
    if [ "$APPLY_NAS_DELETES" != 1 ]; then
        # Noted, not applied. The document stays in My Files; nothing on the
        # tablet is touched and no reload is asked for.
        printf '%s\t%s\n' "$rel" "$uuid" >> "$NASDEL"
        log "gone from the NAS, left alone on the tablet: $rel"
        continue
    fi
    m="$STORE/$uuid.metadata"
    if [ -f "$m" ]; then
        # the tablet's own trash is the safety net in this direction: the
        # document stops showing in My Files but the pages, and any ink on
        # them, are still there to restore.
        sed -i 's|"parent": *"[^"]*"|"parent": "trash"|' "$m" 2>/dev/null
        if grep -q '"parent": *"trash"' "$m" 2>/dev/null; then
            log "moved to the tablet's trash (gone from the NAS): $rel"
        else
            rm -rf "$STORE/$uuid" "$STORE/$uuid".* 2>/dev/null
            log "removed from the tablet (gone from the NAS; could not trash it): $rel"
        fi
    else
        rm -rf "$STORE/$uuid" "$STORE/$uuid".* 2>/dev/null
        log "removed from the tablet (gone from the NAS): $rel"
    fi
    forget "$rel" "$uuid"
    touch "$FLAG"
done < "$TMP/del.store"

while IFS='	' read -r rel uuid; do
    [ -n "$uuid" ] || continue
    rm -f "$WATCH/$rel" "$BIN/$rel" 2>/dev/null
    forget "$rel" "$uuid"
    log "removed from the sync folder (deleted for good on the tablet): $rel"
done < "$TMP/del.nas"

while IFS='	' read -r rel uuid; do
    [ -n "$uuid" ] || continue
    mkdir -p "$(dirname "$BIN/$rel")"
    if mv "$WATCH/$rel" "$BIN/$rel" 2>/dev/null; then
        grep -vxF "$rel	$uuid" "$MAP" > "$MAP.new" 2>/dev/null && mv "$MAP.new" "$MAP"
        printf '%s\t%s\n' "$rel" "$uuid" >> "$TRASHED"
        log "moved to the recycle bin (trashed on the tablet): $rel"
    else
        log "FAILED to move $rel into the recycle bin"
    fi
done < "$TMP/del.bin"

while IFS='	' read -r rel uuid; do
    [ -n "$uuid" ] || continue
    forget "$rel" "$uuid"
done < "$TMP/del.stale"

n_stale=$(wc -l < "$TMP/del.stale")
total=$((n_store + n_nas + n_bin + n_move + n_stale + n_back + n_purge + n_nback))
nasmode=noted; [ "$APPLY_NAS_DELETES" = 1 ] && nasmode=applied
[ "$total" -gt 0 ] && log "pass: $n_store from the NAS ($nasmode), $n_nas sync, $n_bin binned, $n_move moved, $n_back restored, $n_nback resumed, $n_purge purged, $n_stale forgotten"
touch "$MARK"
exit 0
