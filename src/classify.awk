# One awk pass in place of about five hundred forks.
#
# deletes.sh used to call an awk and a grep for every mapped document (166 of
# them) to find its parent and whether it still exists, and a grep per document
# again to refresh the map. That was most of the five seconds a pass took, and a
# pass runs on every change that arrives from the NAS. Everything it needs is
# already on disk as flat lists, so it is one in-memory join.
#
# Inputs, given as -v f_* paths and read in any order:
#   f_idx     uuid \t type \t parent \t name      (mkindex.awk)
#   f_walk    uuid \t library path                (walk.awk)
#   f_storef  one basename per content file in the document store
#   f_have    one path per file in the sync folder, relative to it
#   f_nasdel  rel \t uuid   NAS deletions deliberately not applied
#   f_map     rel \t uuid   the persistent map
# Outputs, given as -v out_* paths:
#   out_new   map lines to append
#   out_store documents the NAS no longer has
#   out_nas   files the tablet no longer has
#   out_bin   files whose document went to the tablet's trash
#   out_move  oldrel 	 newrel 	 uuid   the tablet moved or renamed it
#   out_stale map lines to forget
BEGIN { FS = "\t" }
FILENAME == f_idx    { type[$1] = $2; par[$1] = $3; next }
FILENAME == f_walk   { wrel[$1] = $2; next }
FILENAME == f_storef { sfile[$0] = 1; next }
FILENAME == f_have   { have[$0] = 1; next }
FILENAME == f_nasdel { if ($2 != "") skip[$1 "\t" $2] = 1; next }
FILENAME == f_map    { if ($2 != "") { mapped[$2] = 1; nmap[++mc] = $1 "\t" $2 } next }
END {
    # a document whose file is in the sync folder but which is not mapped yet.
    # A document that exists only on the tablet is deliberately left alone:
    # mapping it would make the next pass see a missing file and delete it.
    for (u in wrel) {
        if (u in mapped) continue
        ext = ((u ".pdf") in sfile) ? "pdf" : "epub"
        if (!((u "." ext) in sfile)) continue
        rel = wrel[u] "." ext
        if (!(rel in have)) continue
        print rel "\t" u > out_new
        mapped[u] = 1
        nmap[++mc] = rel "\t" u
    }
    for (i = 1; i <= mc; i++) {
        split(nmap[i], a, "\t"); rel = a[1]; uuid = a[2]
        if (uuid == "" || (rel "\t" uuid) in skip) continue
        dead    = (uuid in par) ? 0 : 1            # no metadata, or "deleted": true
        intrash = (!dead && par[uuid] == "trash") ? 1 : 0
        fgone   = (rel in have) ? 0 : 1
        line    = rel "\t" uuid
        # Moved or renamed on the tablet -- both are the same thing here, since a
        # document's library path is its folders plus its name. The file on the NAS
        # follows it. A name already taken gets the same four-character suffix
        # export.sh uses, so a move is never left stuck.
        if (!dead && !intrash && !fgone && (uuid in wrel)) {
            ext = rel; sub(/^.*[.]/, "", ext)
            want = wrel[uuid] "." ext
            if (want != rel) {
                if ((want in have) || (want in taken))
                    want = wrel[uuid] " (" substr(uuid, 1, 4) ")." ext
                if (!(want in have) && !(want in taken) && want != rel) {
                    print rel "\t" want "\t" uuid > out_move
                    taken[want] = 1
                    continue
                }
            }
        }
        if      (dead && fgone)     print line > out_stale
        else if (intrash && !fgone) print line > out_bin
        else if (intrash)           print line > out_stale
        else if (fgone)             print line > out_store
        else if (dead)              print line > out_nas
    }
}
