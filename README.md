# remarkable-nas-sync

[한국어](README.ko.md)

Keep a reMarkable tablet and a folder on your own NAS in step, both ways, with
no cloud account. Drop a PDF or EPUB into the NAS folder and it appears in the
tablet's library within seconds, without a restart. Write on it, close it,
and a minute later the PDF on the NAS has your handwriting burned in, at the
same path, rendered by the tablet itself. Delete, move or rename a document on
the tablet and the NAS follows, with a recycle bin so nothing is lost by
accident. Transport is plain Syncthing; the logic is a handful of POSIX shell
and awk scripts that run on the tablet.

**Compared with the alternatives:** the official cloud needs an account and
sends your documents to someone else's server; rmfakecloud replaces that
server with one you host and keep running. This needs no cloud account and
nothing on a server except Syncthing, and the handwriting lands in the PDF
your NAS already has rather than in a separate export.

## Requirements

- A reMarkable with SSH access as root (Settings → Help → About → Copyrights
  and licenses shows the password; developer mode on the Paper Pro).
  **Tested only on a reMarkable Paper Pro, firmware 3.29.0.153.** See
  [Limits](#limits-and-known-gaps).
- A NAS or any always-on machine that can run Syncthing
  ([nas/README.md](nas/README.md): the NAS's own Syncthing package, a plain
  Linux install, a Mac or Windows box, or Docker).
- A PC with `ssh` and `tar` to run the installer from (Linux, macOS, or Git
  Bash / WSL on Windows).
- About 40 MB free under `/home/root` for the Syncthing binary.

No xovi, AppLoad, toltec or other tablet mod is needed.

## Install in five minutes

1. **NAS:** install Syncthing (the NAS's own package if it has one, otherwise
   see [nas/README.md](nas/README.md)) and
   point it at an empty or existing folder. Set a GUI password.
2. **Tablet:** from a clone of this repository on your PC:

   ```sh
   ./remote-install.sh root@<tablet-address>
   # add --nas-device <NAS-DEVICE-ID> to pair in the same step
   ```

   It copies the tree to the tablet and runs `install.sh` there, which
   downloads a pinned, checksum-verified Syncthing for arm64, installs it as
   its own systemd service, creates the sync folder, installs the scripts and
   units, and prints the tablet's **device ID**.
   (On the tablet itself: `sh install.sh` as root does the same.)
3. **Pair:** on the NAS UI add the tablet's device ID, add a folder with ID
   `remarkable`, type **Send & Receive**, shared with the tablet. If you did
   not pass `--nas-device`, accept the NAS on the tablet through its UI:

   ```sh
   ssh -L 8384:127.0.0.1:8384 root@<tablet-address>
   # browse to https://127.0.0.1:8384 on the PC (self-signed certificate; accept it)
   ```

4. Copy a PDF into the NAS folder. It shows up on the tablet.

Already have PDFs on the tablet? `/home/root/rm-nas-import/rmnas.sh migrate`
copies them once into the sync folder at their library paths (as hardlinks,
so no extra space on the tablet), and from there to the NAS.

Details for each NAS: [nas/README.md](nas/README.md).

## What happens when

| you do this | where | what happens | when |
|---|---|---|---|
| add a PDF/EPUB | NAS | appears in the tablet's library, in the matching folder | **instantly** (seconds after Syncthing delivers it) |
| add a PDF/EPUB in a folder the tablet does not have yet | NAS | the folder is written straight into xochitl's store, so the folder (and the document, if the live upload into the new folder is refused) appears later | **when the tablet next goes to sleep** |
| write on a document and close it | tablet | ink is burned into the PDF at its own path on the NAS | **about a minute** after the ink stops changing |
| create a notebook and write in it | tablet | exported to the NAS as `<its path>.pdf` | about a minute after the ink stops |
| move a document to the trash | tablet | NAS file moves into `.rmnas-trash/` | **instantly** |
| restore it from the trash | tablet | NAS file moves back | instantly |
| delete it for good | tablet | `.rmnas-trash/` copy is purged | instantly |
| move or rename a document | tablet | NAS file moves to the new path, empty folders are pruned, a name clash gets ` (abcd)` | instantly |
| delete a file | NAS | **not applied** to the tablet (by default); noted, and its ink is no longer exported | n/a |
| rename a file | NAS | arrives as delete + create: a second document appears | instantly |
| anything that had to be written straight into xochitl's store (fallback import, NAS delete with `APPLY_NAS_DELETES=1`) | tablet | becomes visible | **when the tablet next goes to sleep** |

The restart that makes store changes visible happens only as the tablet goes
to sleep, behind the sleep screen. It never happens just because you stopped
writing: closing the notebook you are reading would be worse than a stale
file list.

Measured on a Paper Pro: a delete pass costs 0.04 s when nothing changed and
0.38 s when something did; an export pass 0.06 s idle, 0.45 s for one
re-inked document, 5.2 s for a full pass after a boot. Every timer is
`WakeSystem=no`, so none of them wakes a sleeping tablet.

## Configuration

All settings live in `config.sh` in the install directory
(`/home/root/rm-nas-import`). Do not edit it; put overrides in `config.local`
beside it (plain `NAME=value` lines), which the installer never touches.

| setting | default | meaning |
|---|---|---|
| `BASE` | `/home/root/rm-nas-import` | scripts, state and log |
| `WATCH` | `/home/root/shared-reMarkable` | the sync folder |
| `STORE` | `/home/root/.local/share/remarkable/xochitl` | xochitl's document store |
| `XO_HOST` | `10.11.99.1` | xochitl's web interface (fixed by the firmware) |
| `SETTLE` | `1` | minutes the ink must be still before export |
| `APPLY_NAS_DELETES` | `0` | `1` = a file deleted on the NAS sends the document to the tablet's trash (visible after next sleep) |
| `MAX_DEL` | `5` | deletions per pass above which the pass is refused |
| `MAX_TRASH` | `50` | recycle-bin moves per pass above which it is refused |
| `MAX_MOVE` | `100` | moves/renames per pass above which it is refused |
| `MIN_DOCS` | `50` | fewer documents than this in the store means "unreadable", and deletes are refused. The installer lowers it in `config.local` if your library is smaller |
| `ST_HOME` | `/home/root/.config/syncthing` | Syncthing's config directory |
| `ST_API` | `https://127.0.0.1:8384` | Syncthing's REST API |

After changing `BASE`, `WATCH` or `STORE`, run the installer again so the
systemd units are rewritten.

A refused pass writes what it would have done to
`/home/root/rm-nas-import/needs-review.txt` and changes nothing. After
checking: `/home/root/rm-nas-import/deletes.sh --force`.

## Limits and known gaps

- **Tested on one device and one firmware:** reMarkable Paper Pro, firmware
  3.29.0.153. Nothing else has been tried. reMarkable 2 and the Paper Pro Move
  may work but are untested.
- **xochitl's web interface is provided by the firmware, not by this
  project,** and is not a documented API. An update could change it. Import
  would fall back to writing the store directly (visible after sleep), but
  **the handwriting export has no fallback**: if the interface goes away, the
  log says `renderer is not listening` and nothing is exported.
- **A rename made on the NAS arrives as delete + create.** The tablet gets a
  second document; the old one stays (NAS deletes are not applied) and has to
  be removed by hand on the tablet.
- **An empty folder made on the tablet does not appear on the NAS** until a
  document is in it.
- **A file deleted on the NAS stays on the tablet** unless you set
  `APPLY_NAS_DELETES=1`, because there is no way to take a document off the
  screen without restarting xochitl.
- **A firmware update wipes `/etc`,** and with it every systemd unit this
  installs. Run `/home/root/rm-nas-import/reinstall.sh` (or the installer
  again) after each update. Your documents, the sync folder, Syncthing's
  config and the scripts' state under `/home/root` survive.
- Only PDF and EPUB are imported. Other files sync but are not added to the
  library.

## Uninstall

```sh
ssh root@<tablet-address> sh /home/root/rm-nas-import/uninstall.sh
```

It stops and disables every unit and Syncthing, and removes the units. It
leaves behind, and tells you where: your documents in the tablet library, the
sync folder `/home/root/shared-reMarkable`, the scripts' logs and state in
`/home/root/rm-nas-import`, and Syncthing's binary and config. Delete those by
hand if you want them gone. Nothing is removed from the NAS.

## How it works

The short version: Syncthing moves the files; `rmnas.sh` registers new files
through xochitl's own upload endpoint; `export.sh` asks xochitl to render a
document with its ink and writes the result over the synced PDF; `deletes.sh`
compares the library with the sync folder in one awk pass and mirrors trash,
restore, purge, move and rename; `watch.sh` listens to Syncthing's event
stream; a restart, when one is needed, happens as the device goes to sleep.

The long version, with the findings and the reasoning:
[docs/how-it-works.md](docs/how-it-works.md). When something does not
sync: [docs/troubleshooting.md](docs/troubleshooting.md).

## Credits

- [Syncthing](https://syncthing.net/) does all the transport.
- reMarkable's own xochitl web interface does the upload and the rendering.
- The reMarkable community's documentation of the document store format.

MIT licensed; see [LICENSE](LICENSE).
