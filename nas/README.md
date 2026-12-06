# The NAS side

All the NAS needs is Syncthing and one folder. Nothing in this project runs on
the NAS; every script runs on the tablet. "NAS" here means any machine that is
always on: a Synology or QNAP, a Linux box, a Raspberry Pi, a Mac mini.

The folder must be a **Send & Receive** folder on both ends, with the same
folder ID (`remarkable` unless you changed it). The tablet writes into it:
handwriting goes back into the PDFs, renames and moves made on the tablet are
followed, and files deleted on the tablet go into `.rmnas-trash/`.

**Which to pick:** the NAS's own Syncthing package if there is one (A);
otherwise the release tarball plus a systemd unit (C); Docker (E) only if
containers are already how that machine runs things.

## A. The NAS's own package

- **Synology DSM 7:** add the SynoCommunity source to Package Center
  (Settings → Package Sources, `https://packages.synocommunity.com`) and
  install *Syncthing*. In Control Panel → Shared Folder, give the
  `sc-syncthing` user read/write on the folder you want to use. The UI is on
  port 8384 of the NAS.
- **QNAP QTS / QuTS hero:** add the qnapclub.eu repository to App Center and
  install *Syncthing*. Give it read/write on the shared folder. The UI is on
  port 8384 of the NAS.

Set a GUI user and password before anything else (Actions → Settings → GUI).

## B. Plain Linux: the distribution package

Debian, Ubuntu, Fedora, Arch and most others package Syncthing. For a current
version on Debian or Ubuntu, use Syncthing's own repository
(apt.syncthing.net). Then run it as the user that owns the folder:

```sh
sudo apt install syncthing            # or dnf / pacman / ...
sudo systemctl enable --now syncthing@<user>
```

The UI is on `http://127.0.0.1:8384` of that machine;
`ssh -L 8384:127.0.0.1:8384 <user>@<nas-address>` reaches it from your PC.

## C. Anywhere: the release tarball and a systemd unit

This works on any Linux machine, packaged or not, and is what `install.sh`
does on the tablet.

1. Pick the release for the machine (`uname -m`: `x86_64` → `amd64`,
   `aarch64` → `arm64`, `armv7l` → `arm`) from
   https://github.com/syncthing/syncthing/releases, and download it together
   with `sha256sum.txt.asc` from the same release:

   ```sh
   V=v2.1.7; A=amd64
   wget https://github.com/syncthing/syncthing/releases/download/$V/syncthing-linux-$A-$V.tar.gz
   wget https://github.com/syncthing/syncthing/releases/download/$V/sha256sum.txt.asc
   ```

2. Verify it. The line for your file in `sha256sum.txt.asc` must match:

   ```sh
   sha256sum syncthing-linux-$A-$V.tar.gz
   grep syncthing-linux-$A-$V.tar.gz sha256sum.txt.asc
   ```

   (The file is signed; `gpg --verify sha256sum.txt.asc` checks that too if
   you have imported Syncthing's release key.)

3. Put the binary somewhere stable:

   ```sh
   tar xzf syncthing-linux-$A-$V.tar.gz
   sudo install -m 755 syncthing-linux-$A-$V/syncthing /usr/local/bin/syncthing
   ```

4. Run it under the small unit shipped here, as the user that owns the
   folder. Edit `YOUR_USER` in [syncthing.service](syncthing.service), then:

   ```sh
   sudo cp syncthing.service /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now syncthing
   ```

The UI is on `http://127.0.0.1:8384` of that machine;
`ssh -L 8384:127.0.0.1:8384 <user>@<nas-address>` reaches it from your PC.

## D. An always-on Mac or Windows machine

Install the official Syncthing app from syncthing.net (macOS app, or the
Windows build). Folder settings are identical.

## E. Docker

If containers are already how the machine runs things, use
[docker-compose.yml](docker-compose.yml):

```sh
cd nas
# edit docker-compose.yml: the folder path, and PUID/PGID (`id <user>`)
docker compose up -d
```

It uses host networking, which Syncthing's image documentation recommends so
the tablet can find the NAS on the LAN. On Synology this is Container Manager
→ Project; on QNAP, Container Station → Applications. Open
`http://<nas-address>:8384` and set a GUI user and password at once.

## Pairing

The tablet's installer prints its **device ID**.

1. On the NAS UI: **Add Remote Device**, paste the tablet's device ID, give it
   a name.
2. On the NAS UI: **Add Folder**
   - Folder ID: `remarkable` (must match the tablet exactly)
   - Folder path: the folder you want mirrored
   - Sharing tab: tick the tablet
   - Advanced tab: Folder Type **Send & Receive**
3. On the tablet, accept the NAS. Either run the installer with
   `--nas-device <NAS-DEVICE-ID>` (it adds the NAS and shares the folder with
   it), or open the tablet's UI through an SSH tunnel and accept the prompts:

   ```sh
   ssh -L 8384:127.0.0.1:8384 root@<tablet-address>
   # then browse to https://127.0.0.1:8384 on your PC
   ```

   The NAS's device ID is under Actions → Show ID on the NAS UI.

Within a minute both sides show the folder as *Up to Date*. A PDF dropped into
the NAS folder now appears on the tablet without a restart.

## Things to leave alone

- Do not turn on *Ignore Delete* or make the folder *Receive Only* or
  *Send Only* on the NAS: the tablet's moves and trash handling rely on it
  being two-way.
- `.rmnas-trash/` is the tablet's recycle bin. Leave it in the folder; files in
  it come back when you restore a document on the tablet and are purged when
  you delete one for good.
- File versioning on the NAS (Trash Can or Simple) is harmless and a good
  safety net if you want one.
