# The NAS side

All the NAS needs is Syncthing and one folder. Nothing in this project runs on
the NAS; every script runs on the tablet.

The folder must be a **Send & Receive** folder on both ends. The tablet writes
into it: handwriting goes back into the PDFs, renames and moves on the tablet
are followed, and files deleted on the tablet go into `.rmnas-trash/`.

## Option A: Docker (any NAS or Linux box that runs containers)

```sh
cd nas
# edit docker-compose.yml: the folder path, and PUID/PGID
docker compose up -d
```

Open `http://<nas-address>:8384` and set a GUI user and password before you do
anything else (Actions → Settings → GUI).

## Option B: Synology DSM 7

Either:

- **Package Center** → install the community *Syncthing* package
  (SynoCommunity). In DSM give the `sc-syncthing` user read/write permission
  on the shared folder you want to use. The web UI is on port 8384.
- **Container Manager** → Project → Create → paste `docker-compose.yml`.
  Use the PUID/PGID of the user that owns the shared folder. For the first
  user created on a Synology this is usually `1026` and `100`; check with
  `id <user>` over SSH.

## Option C: QNAP QTS / QuTS hero

- **Container Station** → Applications → Create → paste `docker-compose.yml`.
  The usual PUID/PGID is `1000`/`100` for the admin's first user; check with
  `id <user>` over SSH.
- QNAP also has a community Syncthing package (qnapclub.eu) if you prefer not
  to run containers.

## Option D: plain Linux

Install Syncthing from your distribution or from apt.syncthing.net, then run
it as the user who owns the folder:

```sh
sudo systemctl enable --now syncthing@<user>
```

The UI is on `http://127.0.0.1:8384` on that machine
(`ssh -L 8384:127.0.0.1:8384 <user>@<nas>` reaches it from elsewhere).

## Pairing

The tablet's installer prints its **device ID** and the folder ID it uses
(`remarkable` unless you changed it).

1. On the NAS UI: **Add Remote Device**, paste the tablet's device ID, give it
   a name. On the *Sharing* tab you can leave everything off.
2. On the NAS UI: **Add Folder**
   - Folder ID: `remarkable` (must match the tablet exactly)
   - Folder path: the folder you mounted (`/var/syncthing/reMarkable` in the
     container)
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

- Do not turn on *Ignore Delete* or make the folder *Receive Only* on the NAS:
  the tablet's moves and trash handling rely on it being two-way.
- `.rmnas-trash/` is the tablet's recycle bin. Leave it in the folder; files in
  it come back when you restore a document on the tablet and are purged when
  you delete one for good.
- File versioning on the NAS (Trash Can or Simple) is harmless and a good
  safety net if you want one.
