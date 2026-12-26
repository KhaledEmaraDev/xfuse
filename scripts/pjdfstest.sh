#!/bin/sh

set -eu

if [ "$(uname -s)" != "FreeBSD" ]; then
	echo "pjdfstest.sh requires FreeBSD" >&2
	exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
	echo "pjdfstest.sh must run as root" >&2
	exit 1
fi

cd "$(dirname "$0")/.."

PJDFSTEST=$(command -v pjdfstest 2>/dev/null || true)
if [ -z "$PJDFSTEST" ]; then
	PJDFSTEST=/usr/local/bin/pjdfstest
fi
if [ ! -x "$PJDFSTEST" ]; then
	echo "pjdfstest is not installed; run 'pkg install filesystems/pjdfstest'" >&2
	exit 1
fi

CONFIG=/usr/local/share/examples/pjdfstest/pjdfstest.toml
if [ ! -f "$CONFIG" ]; then
	echo "pjdfstest configuration not found at $CONFIG" >&2
	exit 1
fi

TMPDIR=$(mktemp -d "${TMPDIR:-/tmp}/xfuse-pjdfstest.XXXXXX")
IMAGE="$TMPDIR/xfs_writable.img"
MOUNT="$TMPDIR/mnt"
mkdir "$MOUNT"

unzstd -f -o "$IMAGE" resources/xfs_writable.img.zst

cleanup() {
	if mount | grep -Fq " on $MOUNT " 2>/dev/null; then
		umount "$MOUNT" >/dev/null 2>&1 || true
	fi
	if [ -n "${XFUSE_PID:-}" ]; then
		kill "$XFUSE_PID" >/dev/null 2>&1 || true
		wait "$XFUSE_PID" >/dev/null 2>&1 || true
	fi
	rm -rf "$TMPDIR"
}
trap cleanup EXIT HUP INT TERM

XFUSE=./target/debug/xfs-fuse
if [ ! -x "$XFUSE" ]; then
	cargo build --bin xfs-fuse
fi

"$XFUSE" -f "$IMAGE" "$MOUNT" &
XFUSE_PID=$!

i=0
while [ "$i" -lt 120 ]; do
	if mount | grep -Fq " on $MOUNT "; then
		break
	fi
	if ! kill -0 "$XFUSE_PID" 2>/dev/null; then
		echo "xfs-fuse exited before mounting $MOUNT" >&2
		exit 1
	fi
	sleep 0.25
	i=$((i + 1))
done

if ! mount | grep -Fq " on $MOUNT "; then
	echo "timed out waiting for xfs-fuse to mount $MOUNT" >&2
	exit 1
fi

cd "$MOUNT"
"$PJDFSTEST" -c "$CONFIG" -p "$MOUNT"
