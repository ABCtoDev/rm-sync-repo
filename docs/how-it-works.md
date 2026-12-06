# How it works

This is the long version: what each piece does, what was found out about the
tablet along the way, and why the design is the shape it is. Everything here
was measured on a reMarkable Paper Pro running firmware 3.29.0.153.

## The layers

```
 NAS folder  <-- Syncthing -->  /home/root/shared-reMarkable  (the sync folder)
                                        |            ^
                          rmnas.sh import            export.sh, deletes.sh
                                        v            |
                          xochitl's library  (/home/root/.local/share/remarkable/xochitl)
```

Syncthing does the transport and nothing else. Everything this project adds
sits between the sync folder and xochitl's document store, on the tablet. The
NAS runs a stock Syncthing and is never touched by a script.

## Finding 1: xochitl has a web interface, and it never stops listening

The "USB web interface" that the official desktop flow uses is served by
xochitl itself on `10.11.99.1:80`. That address belongs to the USB gadget
network, but the listener stays up with no cable attached and is reachable
from the tablet itself. It offers two things this project needs:

- `POST /upload` registers a PDF or EPUB in the library, exactly as a drag and
  drop onto the web UI does. The document appears on screen at once, with no
  restart, because xochitl did the registering itself.
- `GET /download/<uuid>/pdf` returns a document with its handwriting rendered
  in, by xochitl's own renderer. There is no stroke parser or renderer in
  this project at all, so the result is exactly what the tablet shows.

This interface is not a documented API. A firmware update could change or
remove it; see the limits in the README.

## Import (rmnas.sh)

When a PDF or EPUB arrives in the sync folder, `rmnas.sh import` uploads it
through `POST /upload`. busybox `wget` cannot send a multipart body, so the
request is written out by hand and sent with `nc`. `/upload` takes no parent
folder; the target folder is selected first by requesting it
(`GET /documents/<folder-uuid>`), the way the web UI does. The new document is
found by comparing the store's `.metadata` files before and after, and the
copy xochitl made is turned back into a hardlink of the synced file, so a PDF
is never stored twice. The importer records the file in `imported.list`; the
delete pass later maps path to document in `uuid-map.tsv`.

A document with the same name already in the same folder is skipped, and a
file whose size is still changing is left for the next trigger.

If the web interface does not answer, the importer falls back to writing the
document straight into the store (a `.metadata`, a `.content`, a `.local`
and a hardlink of the file itself), leaving page count and thumbnails for
xochitl to compute on first open. A library folder that does not exist yet is
created the same way. Either raises a "reload needed" flag: xochitl only
reads its store at startup, so such entries become visible after the next
restart, which is done at sleep (below).

`rmnas.sh migrate` is the one-time reverse: it hardlinks the PDFs and EPUBs
already on the tablet into the sync folder at their library paths, so an
existing library ends up on the NAS. `rmnas.sh tree` prints the library as
uuid and path.
done at sleep (below).

## Export (export.sh)

Handwriting goes back into the PDF **at its own path** in the sync folder:
`Work/Project/note.pdf` on the NAS is replaced by the same file with the ink
burned in. A notebook created on the tablet, which has no source PDF, is
written at its library path with `.pdf` appended and from then on is treated
like any other synced document.

When to export? Nothing on the outside says "the user closed the document".
What can be seen is the ink files (`<uuid>/*.rm`) changing while someone
writes. A document is exported once its ink has been still for `SETTLE`
minutes (default 1), which, from the outside, is what closing it looks like.

Replacing the file is a rename onto the synced copy. The store keeps its own
copy of the base PDF under its own inode, so xochitl always renders onto a
clean page and ink is never burned in twice.

Making it cheap was most of the work:

- a pass first asks `find -newer` whether any `.rm` file changed since the
  last clean pass, and stops there if not;
- only documents whose ink changed, or which have ink and were never
  exported, are examined;
- a "stamp" (page count and total ink size) plus the exported file's size
  decides whether a document needs exporting again.

| export pass | time |
|---|---|
| nothing changed | 0.06 s |
| one re-inked document | 0.45 s |
| full pass after a boot | 5.2 s |

## Deletes, moves and renames (deletes.sh)

| happens on the tablet | happens in the sync folder (and so on the NAS) |
|---|---|
| document moved to the trash | file moved into `.rmnas-trash/` |
| document restored from the trash | file moved back to its path |
| document deleted for good | `.rmnas-trash/` copy purged |
| document moved or renamed | file moved to the new path; empty folders pruned; a name clash gets ` (abcd)`, the first four characters of the document id |

| happens on the NAS | on the tablet |
|---|---|
| file deleted | **nothing** by default; recorded in `nas-deleted.tsv` |

Why NAS deletes are not applied: the only way to take a document off the
screen is to change the store and restart xochitl. Doing that at sleep is
possible (and `APPLY_NAS_DELETES=1` does exactly that, moving the document to
the tablet's trash), but a document vanishing from the tablet because of
something done elsewhere was judged worse than a stale entry. The deletion is
recorded so `export.sh` does not write the ink back and quietly re-create the
file on the NAS. Putting the file back on the NAS clears the record.

`.rmnas-trash/` is a dot-directory inside the sync folder, so it travels to the
NAS like everything else and costs nothing on the tablet. Deleting on the
tablet is therefore always reversible from the NAS side too.

Because this script removes real files it refuses to act when something looks
wrong, and writes what it would have done to `needs-review.txt` instead:

- `.stfolder` missing from the sync folder (not mounted, not healthy);
- fewer than `MIN_DOCS` documents in the store (the index is unreadable, not
  empty);
- more than `MAX_DEL` deletions, `MAX_TRASH` recycle-bin moves or `MAX_MOVE`
  moves in one pass.

`deletes.sh --force` applies a refused pass after you have checked it.

The classification is one awk pass (`classify.awk`) joining the store index,
the library paths, the store's content files, the files in the sync folder,
the map and the NAS deletions. The first shell version forked an awk and a
grep per document, about 500 processes and five seconds a pass on this
hardware.

| delete pass | time |
|---|---|
| nothing changed | 0.04 s |
| something changed | 0.38 s |

## The awk programs

- `mkindex.awk` reads every `*.metadata` in the store in one process and
  prints `uuid, type, parent, visibleName` per item (documents marked
  `"deleted": true` are left out).
- `walk.awk` turns that flat index into each document's library path
  (`Folder/Sub/Title`). Anything whose parent chain does not reach the root
  (in the trash, or orphaned) is left out. A `/` in a title becomes `-`.
- `classify.awk` is the one-pass join described above.

They exist purely for speed: the shell versions they replaced cost about 500
forks and five seconds a pass.

## Triggers

| what | how | why |
|---|---|---|
| something arrives from the NAS | `rm-nas-watch.service` runs `watch.sh`, which long-polls Syncthing's `/rest/events?events=ItemFinished` | Syncthing already knows the whole tree; a `.path` unit only sees one directory level |
| something changes in the store | `rm-nas-trash.path` → `trashwatch.sh` | the cheap guard: exits unless a `.metadata` changed and the set of live/trashed documents differs |
| ink | `rm-nas-export.timer` (every minute) → `export.sh` | a timer, because "the ink has been still for a minute" is a time condition |
| a file appears at the top level of the sync folder | `rm-nas-import.path` → `rmnas.sh import` | a second, cheap trigger for the common case; the import is idempotent |
| safety net | `rm-nas-maint.timer` (every 20 minutes) → `deletes.sh` | catches anything a trigger missed; costs 0.04 s when idle |

`ItemFinished` fires only for items Syncthing *pulled* from the NAS, so the
tablet's own writes into the sync folder do not trigger a pass on themselves.

**Event ids.** A filtered subscription (`events=...`) keeps its *own* id
sequence, unrelated to the unfiltered one. An id saved from one filter and
replayed against another is meaningless, and asking for an id past the end of
the stream silently returns nothing, forever. That is how a NAS-side deletion
once went unnoticed. So `watch.sh` stores the filter next to the last id and
restarts from 0 whenever the filter changes.

Every timer has `WakeSystem=no`: none of them wakes a sleeping tablet. They
run when it is awake anyway.

## Why changes "land at sleep"

xochitl reads its document store once, at startup, and has no API to re-read
it. Anything written straight into the store (a fallback import, a folder the
importer created, a NAS delete with `APPLY_NAS_DELETES=1`) therefore needs a
xochitl restart to show up, and a restart closes whatever document is open.

The restart is done at the one moment nobody sees it: as the device goes to
sleep. `rm-nas-sleep.service` is ordered `Before=sleep.target` and wanted by
it. Both `systemd-suspend.service` and `systemd-suspend-then-hibernate.service`
pass through `sleep.target`, so the hook runs while the sleep screen is
already up. The kernel's own autosleep, which fires every few seconds on an
idle device, does not run hooks; only the real "going to sleep" transition
does, and that is exactly the moment wanted.

(`systemd-sleep` on this firmware reads hooks only from
`/usr/lib/systemd/system-sleep`, which is on the read-only root filesystem,
so the hook is a unit rather than a sleep-hook script.)

`watch.sh` deliberately never reloads on idle alone. Sitting in a meeting with
a notebook open and not writing for a quarter of an hour is normal; closing
that notebook would be far worse than a stale file list. It only logs that a
change is waiting, and warns if it has waited six hours.

The restart is `systemctl restart xochitl`. Nothing here needs xovi or
AppLoad. The one exception is for people who run xovi without its systemd
drop-in: if `/home/root/xovi/start` exists and no drop-in in
`/etc/systemd/system/xochitl.service.d/` loads `xovi.so`, that script does the
restart instead, so the extensions come back with xochitl.

## Syncthing on the tablet

`install.sh` puts a pinned, checksum-verified arm64 Syncthing release at
`/home/root/.local/bin/syncthing` and runs it as its own unit,
`rm-nas-syncthing.service`, with its home in `/home/root/.config/syncthing`
and its UI and API on `https://127.0.0.1:8384` only. Nothing listens on the
network except Syncthing's sync protocol. The scripts read the API key from
that config.

## Locking

`rmnas.sh import`, `export.sh` and `deletes.sh` each take a lock
(`lib-lock.sh`) so overlapping triggers never run the same pass twice at once.
The lock is a directory (`mkdir` is atomic) holding the pid of its owner. A
lock is treated as stale only when that pid is gone *and* the directory is
more than five minutes old; a lock held by a live process is never stolen,
however long it has run. Stealing a live lock once let two runs share their
temp files and corrupted the export records, so the pid check is the part
that matters.

## Measured costs (summary)

| pass | idle | busy |
|---|---|---|
| delete pass | 0.04 s | 0.38 s |
| export pass | 0.06 s | 0.45 s for one re-inked document; 5.2 s full pass after boot |

No timer wakes the device (`WakeSystem=no`).

## netlog.sh (optional diagnostic)

A timer that writes one line every couple of minutes to `netlog.log`: the
Wi-Fi network, the addresses, whether Syncthing is connected to the NAS, by
which route, and how complete the NAS's copy is. It answers "does it sync
away from home?" with evidence. It only reads, and is installed disabled
unless `--with-netlog` is given.
