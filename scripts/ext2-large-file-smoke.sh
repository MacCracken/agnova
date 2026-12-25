#!/bin/sh
# ext2-large-file-smoke.sh — prove agnova's sovereign ext2 writer on files past 2 GiB and 4 GiB: the
# LARGE_FILE feature bit, the 64-bit i_size and the triple-indirect tree, checked by the reference
# e2fsck / dumpe2fs / debugfs, byte for byte.
#
# Three sizes: 2 GiB - 1 (the last that needs no feature bit), 4 GiB + 7 (its size needs the high
# word; the low word alone says 7 bytes) and 4299210753 (one byte past the double-indirect tree). The
# writer writes every block, so this needs about 4.5 GB free: TMPDIR picks the place (default /tmp).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DRIVER="$ROOT/build/ext2large_proof"
for t in e2fsck dumpe2fs debugfs truncate dd cmp; do command -v "$t" >/dev/null 2>&1 || { echo "ERROR: missing '$t'"; exit 1; }; done

( cd "$ROOT" && cyrius build tests/ext2large_proof.cyr build/ext2large_proof ) >/dev/null 2>&1 || { echo "ERROR: driver build failed"; exit 1; }
[ -x "$DRIVER" ] || { echo "ERROR: driver not built"; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/agnova-large-XXXXXX")" || exit 1
trap 'rm -rf "$WORK"' EXIT
IMG="$WORK/root.img"; SRC="$WORK/src.bin"

mark() { printf "$1" | dd of="$SRC" bs=1 seek="$2" conv=notrunc status=none; }

rc=0
check() {   # SIZE  large_file yes|no  triple-indirect yes|no
    size="$1"; large="$2"; triple="$3"; bad=0
    rm -f "$IMG" "$SRC"
    truncate -s "$size" "$SRC"                       # zeros, marked at the start, the middle and the end
    mark START 0; mark MIDDLE $((size / 2 + 77)); mark END $((size - 3))
    truncate -s 6G "$IMG"
    "$DRIVER" "$IMG" "$SRC"; d=$?
    [ "$d" -eq 0 ] || { echo "  FAIL [$size]: driver exit $d"; rc=1; return; }
    e2fsck -fn "$IMG" >"$WORK/e2" 2>&1 || { echo "  FAIL [$size]: e2fsck rejected the fs:"; sed 's/^/    /' "$WORK/e2" | head -5; bad=1; }
    dumpe2fs -h "$IMG" 2>/dev/null | grep -q '^Filesystem features:.*large_file' && f=yes || f=no
    [ "$f" = "$large" ] || { echo "  FAIL [$size]: large_file is $f, expected $large"; bad=1; }
    debugfs -R "stat /big" "$IMG" 2>/dev/null >"$WORK/st"
    grep -aq "Size: $size\$" "$WORK/st" || { echo "  FAIL [$size]: i_size is $(grep -aoE 'Size: [0-9]+' "$WORK/st" | tail -1)"; bad=1; }
    grep -aq '(TIND):' "$WORK/st" && f=yes || f=no
    [ "$f" = "$triple" ] || { echo "  FAIL [$size]: triple-indirect is $f, expected $triple"; bad=1; }
    debugfs -R "cat /big" "$IMG" 2>/dev/null | cmp -s - "$SRC" || { echo "  FAIL [$size]: the content differs"; bad=1; }
    [ "$bad" -eq 0 ] && echo "  PASS [$size]: e2fsck-clean, byte-identical, large_file $large, triple-indirect $triple" || rc=1
}

check 2147483647 no  no
check 4294967303 yes no
check 4299210753 yes yes

echo ""
[ "$rc" -eq 0 ] && echo "ext2-large-file-smoke: PASS — files past 2 GiB and 4 GiB are e2fsck-clean and byte-identical" || echo "ext2-large-file-smoke: FAIL"
exit $rc
