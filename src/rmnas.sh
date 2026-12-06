#!/bin/sh
# ---------------------------------------------------------------------------
# rmnas.sh -- mirror a Syncthing folder into the reMarkable document library.
#
#   import    create missing folders, register new PDF/EPUB files, reload once
#   migrate   one-time: export the tablet's existing PDFs into the sync folder
#   tree      print the library as uuid -> path
#
# A new document is handed to xochitl through its own web interface
# (POST /upload on 10.11.99.1:80), which keeps listening with no USB cable
# attached, so it appears in My Files at once, with no restart.  See
# http_create below.
#
# If that interface does not answer, the document is written straight into
# the document store instead.  The PDF itself is HARDLINKED from the sync
# folder, so a document costs no extra space. page count / pages / thumbnails
# are left for xochitl to compute on first open ("pageCount": 0, "pages": []),
# which is how cloud-synced documents are stored -- no PDF parsing, nothing to
# get wrong.  Folders the library does not have yet are created the same way.
#
# xochitl reads the store only at startup, so anything written into it raises
# the reload-needed flag, and rm-nas-sleep.service restarts xochitl as the
# device next goes to sleep (sleephook.sh).
# ---------------------------------------------------------------------------

case "$0" in */*) . "${0%/*}/config.sh" ;; *) . ./config.sh ;; esac   # BASE, WATCH, STORE, LOG, ...
HTTPH=$XO_HOST            # xochitl's own web interface, up with no cable attached
STATE="$BASE/imported.list"
TMP="$BASE/tmp"
LOCK="$BASE/lock"
IDX="$TMP/index"

mkdir -p "$TMP"
touch "$STATE"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

trim_log() {
    [ -f "$LOG" ] || return 0
    [ "$(wc -c < "$LOG")" -gt 262144 ] || return 0
    tail -n 400 "$LOG" > "$LOG.new" && mv "$LOG.new" "$LOG"
}

new_uuid() { cat /proc/sys/kernel/random/uuid; }
now_ms()   { echo "$(($(date +%s) * 1000))"; }

# ------------------------------------------------------- store index (uuid map)

field() { sed -n "s/.*\"$2\": *\"\([^\"]*\)\".*/\1/p" "$1" | head -n 1; }

build_index() {
    awk -f "$BASE/mkindex.awk" "$STORE"/*.metadata > "$IDX"
}

index_child() {            # $1 = parent uuid, $2 = name, $3 = type
    awk -F'\t' -v p="$1" -v n="$2" -v t="$3" '$2==t && $3==p && $4==n { print $1; exit }' "$IDX"
}

# ------------------------------------------------------------- store mutations

create_folder() {          # $1 = name, $2 = parent uuid -> echoes uuid
    u=$(new_uuid); ms=$(now_ms)
    printf '{\n}\n' > "$STORE/$u.content"
    cat > "$STORE/$u.metadata" <<EOF
{
    "createdTime": "$ms",
    "deleted": false,
    "lastModified": "$ms",
    "lastOpened": "",
    "lastOpenedPage": 0,
    "metadatamodified": false,
    "modified": false,
    "parent": "$2",
    "pinned": false,
    "synced": false,
    "type": "CollectionType",
    "version": 0,
    "visibleName": "$1"
}
EOF
    chmod 644 "$STORE/$u.content" "$STORE/$u.metadata"
    printf '%s\t%s\t%s\t%s\n' "$u" CollectionType "$2" "$1" >> "$IDX"
    echo "$u"
}

create_doc() {             # $1 = source file, $2 = parent uuid, $3 = name, $4 = ext
    u=$(new_uuid); ms=$(now_ms)
    if ! ln -f "$1" "$STORE/$u.$4" 2>/dev/null; then
        cp "$1" "$STORE/$u.$4" || { log "ERROR could not place $3"; return 1; }
        log "note: copied \"$3\" (hardlink refused -- different filesystem?)"
    fi
    cat > "$STORE/$u.content" <<EOF
{
    "dummyDocument": false,
    "extraMetadata": {
    },
    "fileType": "$4",
    "fontName": "",
    "lastOpenedPage": 0,
    "lineHeight": -1,
    "margins": 180,
    "orientation": "portrait",
    "pageCount": 0,
    "pages": [],
    "textScale": 1,
    "transform": {
        "m11": 1,
        "m12": 0,
        "m13": 0,
        "m21": 0,
        "m22": 1,
        "m23": 0,
        "m31": 0,
        "m32": 0,
        "m33": 1
    }
}
EOF
    printf '{\n    "contentFormatVersion": 1\n}\n' > "$STORE/$u.local"
    cat > "$STORE/$u.metadata" <<EOF
{
    "createdTime": "$ms",
    "deleted": false,
    "lastModified": "$ms",
    "lastOpened": "",
    "lastOpenedPage": 0,
    "metadatamodified": false,
    "modified": false,
    "parent": "$2",
    "pinned": false,
    "source": "",
    "synced": false,
    "type": "DocumentType",
    "version": 1,
    "visibleName": "$3"
}
EOF
    chmod 644 "$STORE/$u.content" "$STORE/$u.metadata" "$STORE/$u.local" "$STORE/$u.$4"
    printf '%s\t%s\t%s\t%s\n' "$u" DocumentType "$2" "$3" >> "$IDX"
    echo "$u"
}

# ---------------------------------------------------------- live registration

# http_create <file> <folder uuid, "" = root> <name> <ext>
#
# Hands the file to xochitl through its own web interface instead of writing
# into the document store, so the document shows up in My Files immediately --
# no restart. The listener is on 10.11.99.1:80 and stays up with no cable
# attached, so this is the normal path, not a cable-only one.
#
# The upload target folder is chosen by asking for that folder first; /upload
# itself takes no parent. busybox wget cannot post a multipart body, so the
# request is written out by hand and spoken over nc.
http_create() {
    src="$1"; fid="$2"; nm="$3"; ex="$4"
    wget -q -T 5 -O /dev/null "http://$HTTPH/" 2>/dev/null || return 1
    if [ -n "$fid" ]; then sel="documents/$fid"; else sel="documents/"; fi
    wget -q -T 10 -O /dev/null "http://$HTTPH/$sel" 2>/dev/null || return 1

    case "$ex" in
        epub) ctype="application/epub+zip" ;;
        *)    ctype="application/pdf" ;;
    esac
    ls "$STORE"/*.metadata 2>/dev/null | sed 's|.*/||' | sort > "$TMP/up.before.$$"
    bnd="----rmnas$$"
    printf -- '--%s\r\nContent-Disposition: form-data; name="file"; filename="%s.%s"\r\nContent-Type: %s\r\n\r\n' \
        "$bnd" "$nm" "$ex" "$ctype" > "$TMP/up.hdr.$$"
    printf -- '\r\n--%s--\r\n' "$bnd" > "$TMP/up.tail.$$"
    len=$(( $(wc -c < "$TMP/up.hdr.$$") + $(wc -c < "$src") + $(wc -c < "$TMP/up.tail.$$") ))
    {
        printf 'POST /upload HTTP/1.0\r\nHost: %s\r\nContent-Type: multipart/form-data; boundary=%s\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' \
            "$HTTPH" "$bnd" "$len"
        cat "$TMP/up.hdr.$$" "$src" "$TMP/up.tail.$$"
    } | timeout 300 nc "$HTTPH" 80 > /dev/null 2>&1

    i=0; u=""
    while [ "$i" -lt 10 ]; do
        sleep 1; i=$((i + 1))
        ls "$STORE"/*.metadata 2>/dev/null | sed 's|.*/||' | sort > "$TMP/up.after.$$"
        u=$(grep -vxF -f "$TMP/up.before.$$" "$TMP/up.after.$$" 2>/dev/null | sed -n 1p)
        [ -n "$u" ] && break
    done
    u=${u%.metadata}
    rm -f "$TMP/up.hdr.$$" "$TMP/up.tail.$$" "$TMP/up.before.$$" "$TMP/up.after.$$"
    [ -n "$u" ] || return 1

    # xochitl copied the file into the store; the bytes are the same, so make it
    # a hardlink again and the PDF is not kept twice.
    if [ -f "$STORE/$u.$ex" ] && [ "$(wc -c < "$STORE/$u.$ex")" = "$(wc -c < "$src")" ]; then
        ln -f "$src" "$STORE/$u.$ex" 2>/dev/null
    fi
    echo "$u"
}

# Raise the flag; the restart itself happens as the device next goes to sleep
# (rm-nas-sleep.service -> sleephook.sh), never here.
reload_xochitl() {
    log "reload needed -- the new entries appear when the device next sleeps"
    touch "$BASE/reload-needed"
    return 0
}

# ------------------------------------------------------------- path resolution

ensure_dir() {             # $1 = relative dir path -> echoes uuid; MADE counts creations
    cur=""
    [ -z "$1" ] && { echo ""; return 0; }
    oldifs=$IFS; IFS='/'
    for seg in $1; do
        [ -z "$seg" ] && continue
        kid=$(index_child "$cur" "$seg" CollectionType)
        if [ -z "$kid" ]; then
            kid=$(create_folder "$seg" "$cur")
            echo "$seg" >> "$TMP/made.$$"
            log "created folder \"$seg\" (parent ${cur:-ROOT}) -> $kid"
        fi
        cur=$kid
    done
    IFS=$oldifs
    echo "$cur"
}

stem_of() { echo "$1" | sed 's/\.[Pp][Dd][Ff]$//; s/\.[Ee][Pp][Uu][Bb]$//'; }
ext_of()  { case "$1" in *.[Pp][Dd][Ff]) echo pdf ;; *) echo epub ;; esac; }

# ----------------------------------------------------------------- pending set

pending() {
    # Everything syncable in the folder, minus everything already known, in a
    # handful of processes instead of two per file: the old version ran wc and
    # grep for each of 167 files and cost over eight seconds on every trigger,
    # including the triggers our own exports caused.
    c="$TMP/pend.cand.$$"; s="$TMP/pend.seen.$$"; n="$TMP/pend.new.$$"
    find "$WATCH" -type f 2>/dev/null \
        | sed "s|^$WATCH/||" \
        | awk '!/^\./ && !/\/\./ && !/~syncthing/ && (/\.[Pp][Dd][Ff]$/ || /\.[Ee][Pp][Uu][Bb]$/)' \
        | sort > "$c"
    cut -d'|' -f1 "$STATE" 2>/dev/null | sort -u > "$s"
    grep -vxF -f "$s" "$c" > "$n" 2>/dev/null
    while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        size=$(wc -c < "$WATCH/$rel" 2>/dev/null)
        [ "${size:-0}" -gt 0 ] || continue
        printf '%s\t%s\n' "$rel" "$size"
    done < "$n"
    rm -f "$c" "$s" "$n"
}

# ---------------------------------------------------------------------- import

cmd_import() {
    . "$BASE/lib-lock.sh"; if ! take_lock "$LOCK"; then exit 0; fi
    trap 'rm -rf "$LOCK"; rm -f "$TMP/made.$$" "$TMP/live.$$" "$TMP"/up.*' EXIT INT TERM
    trim_log

    list=$(pending)
    [ -n "$list" ] || exit 0

    build_index
    : > "$TMP/made.$$"
    : > "$TMP/added.$$"
    : > "$TMP/live.$$"

    echo "$list" | while IFS='	' read -r rel size; do
        f="$WATCH/$rel"
        [ -f "$f" ] || continue
        base=$(basename "$rel")
        stem=$(stem_of "$base")
        ext=$(ext_of "$base")
        d=$(dirname "$rel"); [ "$d" = "." ] && d=""

        # still being written?
        sleep 1
        if [ "$size" != "$(wc -c < "$f")" ]; then
            log "WAIT $rel still being written, next trigger will catch it"
            continue
        fi

        fid=$(ensure_dir "$d")

        existing=$(index_child "$fid" "$stem" DocumentType)
        if [ -n "$existing" ]; then
            echo "$rel|$size" >> "$STATE"
            log "SKIP $rel already in the library"
            continue
        fi

        if u=$(http_create "$f" "$fid" "$stem" "$ext") && [ -n "$u" ]; then
            echo "$rel|$size" >> "$STATE"
            echo "$u" >> "$TMP/live.$$"
            log "ADDED $rel -> ${d:-ROOT} ($size bytes, live, no reload) $u"
        else
            u=$(create_doc "$f" "$fid" "$stem" "$ext") || continue
            echo "$rel|$size" >> "$STATE"
            echo "$u" >> "$TMP/added.$$"
            log "ADDED $rel -> ${d:-ROOT} ($size bytes, hardlink, needs a reload) $u"
        fi
    done

    n_live=$(wc -l < "$TMP/live.$$" 2>/dev/null || echo 0)
    n_add=$(wc -l < "$TMP/added.$$" 2>/dev/null || echo 0)
    n_dir=$(wc -l < "$TMP/made.$$" 2>/dev/null || echo 0)
    rm -f "$TMP/added.$$" "$TMP/made.$$" "$TMP/live.$$"

    if [ "$((n_live + n_add + n_dir))" -gt 0 ]; then
        log "batch: $n_live live, $n_add needing a reload, $n_dir folder(s)"
    fi
    if [ "${n_add:-0}" -gt 0 ] || [ "${n_dir:-0}" -gt 0 ]; then
        reload_xochitl
    fi
    exit 0
}

# --------------------------------------------------------------------- migrate

walk() {                   # $1 = parent uuid, $2 = path prefix
    awk -F'\t' -v p="$1" '$3==p { print $1 "\t" $2 "\t" $4 }' "$IDX" | while IFS='	' read -r id ty name; do
        safe=$(echo "$name" | tr '/' '-')
        if [ "$ty" = "CollectionType" ]; then
            walk "$id" "${2:+$2/}$safe"
        else
            printf '%s\t%s\n' "$id" "${2:+$2/}$safe"
        fi
    done
}

cmd_migrate() {
    . "$BASE/lib-lock.sh"; if ! take_lock "$LOCK"; then echo "another run is in progress"; exit 1; fi
    trap 'rm -rf "$LOCK"' EXIT INT TERM
    build_index
    walk "" "" | while IFS='	' read -r id rel; do
        src="$STORE/$id.pdf"; ext=pdf
        [ -f "$src" ] || { src="$STORE/$id.epub"; ext=epub; }
        [ -f "$src" ] || { echo "skip (native notebook): $rel"; continue; }
        dst="$WATCH/$rel.$ext"
        mkdir -p "$(dirname "$dst")"
        if [ -e "$dst" ]; then
            echo "exists: $rel.$ext"
        elif ln "$src" "$dst" 2>/dev/null || cp "$src" "$dst"; then
            echo "$rel.$ext|$(wc -c < "$dst")" >> "$STATE"
            echo "exported: $rel.$ext"
        else
            echo "FAILED: $rel.$ext"
        fi
    done
    log "migrate finished"
}

cmd_tree() { build_index; walk "" ""; }

case "$1" in
    import)  cmd_import ;;
    migrate) cmd_migrate ;;
    tree)    cmd_tree ;;
    *) echo "usage: $0 {import|migrate|tree}"; exit 2 ;;
esac
