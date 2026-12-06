# Builds each document's library path from the flat index that mkindex.awk
# writes:  uuid \t type \t parent \t visibleName
#
# It replaces a recursive shell walk() that forked an awk and a subshell per
# folder level and per document -- about 240 processes and five seconds on this
# tablet. Here it is one pass in memory.
#
# A document is emitted only if its parent chain ends at the root (""), which
# is what the old walk did by descending from the root: anything in the trash,
# or orphaned by a missing parent, is left out.
BEGIN { FS = "\t" }
{
    type[$1] = $2
    parent[$1] = $3
    n = $4; gsub(/\//, "-", n)          # a slash in a title would split the path
    name[$1] = n
    order[++cnt] = $1
}
END {
    for (i = 1; i <= cnt; i++) {
        u = order[i]
        if (type[u] != "DocumentType") continue
        p = parent[u]; path = ""; ok = 1; depth = 0
        while (p != "") {
            if (!(p in name) || type[p] != "CollectionType" || ++depth > 64) { ok = 0; break }
            path = name[p] (path == "" ? "" : "/" path)
            p = parent[p]
        }
        if (!ok) continue
        printf "%s\t%s\n", u, (path == "" ? name[u] : path "/" name[u])
    }
}
