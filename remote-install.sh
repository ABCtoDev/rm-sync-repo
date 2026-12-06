#!/bin/sh
# ---------------------------------------------------------------------------
# remote-install.sh -- install remarkable-nas-sync on a tablet from a PC.
#
#   ./remote-install.sh root@<tablet-address> [install.sh options]
#
# e.g.  ./remote-install.sh root@10.11.99.1 --nas-device ABCDEFG-...
#
# Downloads and verifies the pinned Syncthing release here (if curl or wget is
# available), copies this tree to the tablet over ssh, runs install.sh there,
# and removes the copy.  Needs ssh and tar on the PC.  Works from Linux, macOS
# and Git Bash / WSL on Windows.
# ---------------------------------------------------------------------------

set -eu

[ $# -ge 1 ] || { sed -n '2,13p' "$0"; exit 1; }
TARGET=$1; shift

case "$0" in */*) HERE=${0%/*} ;; *) HERE=. ;; esac
cd "$HERE"
. ./syncthing.pin

# ---- fetch Syncthing on the PC, where TLS and bandwidth are easier ----------
mkdir -p vendor
if [ ! -f "vendor/$ST_ASSET" ]; then
    url="https://github.com/syncthing/syncthing/releases/download/$ST_VERSION/$ST_ASSET"
    echo "==> downloading $ST_ASSET"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -o "vendor/$ST_ASSET.part" "$url" || rm -f "vendor/$ST_ASSET.part"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "vendor/$ST_ASSET.part" "$url" || rm -f "vendor/$ST_ASSET.part"
    fi
    if [ -f "vendor/$ST_ASSET.part" ]; then
        mv "vendor/$ST_ASSET.part" "vendor/$ST_ASSET"
    else
        echo "    could not download here; the tablet will try itself"
    fi
fi
if [ -f "vendor/$ST_ASSET" ]; then
    if command -v sha256sum >/dev/null 2>&1; then
        got=$(sha256sum "vendor/$ST_ASSET" | awk '{print $1}')
    elif command -v shasum >/dev/null 2>&1; then
        got=$(shasum -a 256 "vendor/$ST_ASSET" | awk '{print $1}')
    else
        got=$ST_SHA256   # the tablet checks it again in any case
    fi
    if [ "$got" != "$ST_SHA256" ]; then
        rm -f "vendor/$ST_ASSET"
        echo "ERROR checksum mismatch for $ST_ASSET; removed it" >&2
        exit 1
    fi
fi

# ---- copy and run --------------------------------------------------------
DEST=/home/root/.cache/rm-nas-installer
echo "==> copying to $TARGET:$DEST"
# tar over ssh: the tablet has no sftp-server, so scp is not reliable there
tar cf - install.sh uninstall.sh syncthing.pin src units vendor \
    | ssh "$TARGET" "rm -rf $DEST && mkdir -p $DEST && cd $DEST && tar xf -"

echo "==> running install.sh on the tablet"
rc=0
# shellcheck disable=SC2029
ssh -t "$TARGET" "sh $DEST/install.sh $*" || rc=$?
ssh "$TARGET" "rm -rf $DEST" || true
exit $rc
