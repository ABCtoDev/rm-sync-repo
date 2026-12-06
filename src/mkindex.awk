# One pass over every <uuid>.metadata in the document store:
#
#     uuid <TAB> type <TAB> parent <TAB> visibleName
#
# Documents marked deleted are left out.  This replaces a shell loop that
# spawned seven processes per metadata file -- about 1600 of them -- and cost
# six to twelve seconds every time the index was built.
#
# Metadata comes both pretty-printed and as a single line, so each value is
# looked up by its own key instead of by position.

function val(line, key,   s) {
    if (match(line, "\"" key "\"[ \t]*:[ \t]*\"") == 0) return ""
    s = substr(line, RSTART + RLENGTH)
    sub(/".*$/, "", s)
    return s
}
function emit() {
    if (u != "" && !d && t != "") printf "%s\t%s\t%s\t%s\n", u, t, p, n
}
FNR == 1 {
    emit()
    u = FILENAME
    sub(/.*\//, "", u)
    sub(/\.metadata$/, "", u)
    t = ""; p = ""; n = ""; d = 0
}
/"deleted"[ \t]*:[ \t]*true/ { d = 1 }
{
    if (t == "") t = val($0, "type")
    if (p == "") p = val($0, "parent")
    if (n == "") n = val($0, "visibleName")
}
END { emit() }
