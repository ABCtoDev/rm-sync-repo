# Troubleshooting

Everything the scripts do is written to one log on the tablet:

```sh
ssh root@<tablet-address> tail -n 50 /home/root/rm-nas-import/import.log
```

Each line is `date time <who>: message`, where `<who>` is `watch`, `del`
(deletes.sh), `exp` (export.sh), `sleep-hook`, or the importer. Find the line
you are seeing below. Paths in examples are placeholders.

Units and their own output:

```sh
systemctl list-units 'rm-nas-*' --all
journalctl -u rm-nas-syncthing -n 50
```

## Nothing happens at all

No new lines in `import.log` after a file arrives from the NAS.

1. Is Syncthing running and connected? `systemctl status rm-nas-syncthing`,
   then open its UI (`ssh -L 8384:127.0.0.1:8384 root@<tablet-address>`,
   browse to `https://127.0.0.1:8384`). Both the NAS device and the folder
   must show *Connected* / *Up to Date*.
2. Is `watch.sh` running? `systemctl status rm-nas-watch`. A healthy start
   logs `watch: started`.
3. After a firmware update, all units are gone (the update wipes `/etc`). Run
   `/home/root/rm-nas-import/reinstall.sh`.

## `watch: event filter is now [ItemFinished] -- restarting the event stream from 0`

Normal on the first start, or after the event filter changed. A filtered
Syncthing event stream has its own id sequence, so the saved position is
reset. Nothing to do.

## `watch: a change is waiting for the screen -- it lands when the device next sleeps`

Normal. Something was written straight into xochitl's store (for example a
fallback import) and becomes visible after the restart that happens as the
tablet goes to sleep. Press the power button to sleep it, wake it, and it is
there.

## `watch: WARN a change has waited 6h for the screen; the device has not slept since`

The tablet has not gone to sleep for six hours, so the pending restart has not
happened. Nothing is broken; put it to sleep once.

## `sleep-hook: device is going to sleep (...) -- reloading xochitl now`

Normal, followed by `sleep-hook: reload done behind the sleep screen`.

## `sleep-hook: WARN restart returned <n> -- leaving the flag for watch.sh to retry`

`systemctl restart xochitl` failed or took longer than 90 seconds. The flag
stays, and the next sleep tries again. If it repeats, check
`journalctl -u xochitl -n 50`.

## `sleep-hook: ERROR no way to restart xochitl -- leaving the flag`

Neither `systemctl` nor `/home/root/xovi/start` was usable. This should not
happen on a stock firmware; check that `xochitl.service` exists
(`systemctl cat xochitl`).

## `exp: xochitl's renderer is not listening on 10.11.99.1 -- retrying later`

The export needs xochitl's own web interface (`http://10.11.99.1/`). It is
logged at most once an hour while missing.

- Right after a boot or a xochitl restart it may take a moment; wait.
- If it never comes back after a firmware update, the update changed or
  removed that interface. **There is no fallback for the handwriting export**;
  import still works through the store. Please open an issue with the
  firmware version.
- Check by hand on the tablet: `wget -q -O - http://10.11.99.1/ | head -n 5`.

## `exp: FAILED download for "<path>"` / `exp: FAILED "<path>" -- not a PDF (<n> bytes)`

xochitl answered but did not return a PDF for that document. Usually a
document xochitl cannot render yet (still being opened or indexed); it is
retried on the next pass. If one document always fails, open and close it on
the tablet, or check whether the USB web interface can download it.

## `exp: ink written into <path> (...)` / `exp: notebook exported as <path>.pdf (...)`

Normal: the handwriting went into the PDF on the NAS.

## Handwriting never arrives on the NAS

- The export waits until the ink has been still for `SETTLE` minutes (1 by
  default). Close the document and wait a minute or two.
- If the file was deleted on the NAS, its ink is deliberately not exported
  again (see `gone from the NAS` below).

## `del: gone from the NAS, left alone on the tablet: <path>`

You deleted (or renamed) the file on the NAS. With `APPLY_NAS_DELETES=0` (the
default) the document stays on the tablet, and its ink is no longer exported,
so the file is not re-created. Put the file back on the NAS and you get
`del: back on the NAS, syncing again: <path>`. Or delete the document on the
tablet.

A rename on the NAS arrives as a delete plus a new file, so it produces this
line and a second document on the tablet. Remove the old one by hand.

## `del: REFUSING -- <n> tablet + <n> sync + <n> binned + <n> moved at once. see needs-review.txt`

More deletions or moves in one pass than the limits allow (`MAX_DEL`,
`MAX_TRASH`, `MAX_MOVE`). Typical causes: you emptied or renamed a big
folder on purpose, or something went wrong (folder unmounted on the NAS).
Read `/home/root/rm-nas-import/needs-review.txt`. If it is what you meant:

```sh
/home/root/rm-nas-import/deletes.sh --force
```

## `del: REFUSING -- only <n> documents in the store, the index looks unreadable`

The store holds fewer documents than `MIN_DOCS`. On a small library that is
just the guard being too strict: set `MIN_DOCS` lower in
`/home/root/rm-nas-import/config.local` (the installer does this once if your
library is small). On a large library it means the store could not be read;
do not force anything, and check the tablet.

## `del: REFUSING -- /home/root/shared-reMarkable/.stfolder is missing, the sync folder is not healthy`

The `.stfolder` marker is gone, so the sync folder may not be what it should
be. If the folder is fine, recreate the marker:

```sh
mkdir -p /home/root/shared-reMarkable/.stfolder
```

## `del: moved to the recycle bin (trashed on the tablet): <path>` and friends

Normal. Also `restored to the sync folder`, `purged from the recycle bin`,
`followed the tablet: <old> -> <new>`, `pass: ...`.

## `del: FAILED to move <old> -> <new>` / `FAILED to move <path> into the recycle bin`

A filesystem error in the sync folder, usually a full disk or a file Syncthing
was writing at that moment. It is retried on the next pass.

## A document I created on the tablet is not on the NAS

Only documents with ink are exported (a notebook becomes `<path>.pdf`). An
empty folder made on the tablet appears on the NAS only once a document is in
it.

## The tablet does not sync away from home

Install with `--with-netlog` (or run `install.sh --with-netlog` again). Every
couple of minutes `/home/root/rm-nas-import/netlog.log` gets a line with the
Wi-Fi network, the addresses, whether Syncthing is connected to the NAS, by
which route, and how complete the NAS's copy is. Take the tablet out, bring it
back, and read it.
