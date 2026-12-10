#!/bin/bash
# openccu-lite (task 537): the backup/restore round trip between two releases, in QEMU.
#
#   scripts/lite-qemu-restore-test.sh <new image | vX.Y.Z> [<previous release tag>] [port]
#
# The new image (N) is an ova disk image with its rootfs.ext4 beside it - the build tree's
# build-x86_64-ova/images/sdcard.img - or a release tag, whose image is fetched from GitHub. The
# previous release (N-1) is fetched from GitHub's releases: the tag given, or else the newest
# release (pre-releases included) that is not N's own version. Each download is the release's
# x86_64-ova zip, checked against the release's .sha256 and the image inside it against its own.
# Then scripts/lite-qemu-test.sh runs with LITE_QEMU_RESTORE_FROM (see there): a backup on N-1
# through occulited's API - names and taxonomy, an addon, the radio identity files - restored on a
# fresh N through /restore/check and /restore/apply, and a synthetic CCU3 backup imported on
# another fresh N; the checks are that script's.
#
# A pass writes the record LITE_QEMU_RESTORE_PASS - by default qemu-restore.pass beside a new image
# given as a file, so the build tree's record sits in build-x86_64-ova/images/, where
# lite-release-github.sh looks for it: a release whose ova image has no pass record of its own
# version and sha256 is refused. Exit 0 pass, 1 fail, 2 usage or a download that failed.
#
# Environment: LITE_QEMU_WORKDIR (where the downloads go; default /var/tmp, removed at the end),
# GH_REPO (openccu-lite/openccu-lite), GH_TOKEN (optional, for the release list), and every
# LITE_QEMU_* of lite-qemu-test.sh.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
NEW=${1:?usage: lite-qemu-restore-test.sh <new image | vX.Y.Z> [<previous release tag>] [port]}
FROM_TAG=${2:-}
PORT=${3:-18096}
GH_REPO=${GH_REPO:-openccu-lite/openccu-lite}
say() { printf '%s restore-test: %s\n' "$(date +%T)" "$*"; }
die() { say "FAIL: $*"; exit 2; }

DL_BASE=${LITE_QEMU_WORKDIR:-/var/tmp}
mkdir -p "$DL_BASE" && DL=$(mktemp -d "$DL_BASE/lite-restore-dl.XXXXXXXXXX") || die "cannot create a download dir in $DL_BASE"
trap 'rm -rf "$DL"' EXIT
DEBUGFS=$(command -v debugfs 2>/dev/null || true)
for c in /usr/sbin/debugfs /sbin/debugfs; do [ -n "$DEBUGFS" ] && break; [ -x "$c" ] && DEBUGFS=$c; done
[ -n "$DEBUGFS" ] || die "debugfs (e2fsprogs) is needed"

# fetch <tag> <dir>: the release's x86_64-ova zip, checked, unpacked; prints the image's path
fetch() {
  f_tag=$1 f_dir=$2 f_v=${1#v}
  f_zip="openccu-lite-x86_64-ova-$f_v.zip"
  mkdir -p "$f_dir"
  for f in "$f_zip" "$f_zip.sha256"; do
    curl -fsSL --retry 3 --max-time 1800 -o "$f_dir/$f" "https://github.com/$GH_REPO/releases/download/$f_tag/$f" >&2 \
      || { say "cannot download $f of $f_tag" >&2; return 1; }
  done
  (cd "$f_dir" && sha256sum -c --quiet "$f_zip.sha256") >&2 || { say "$f_zip does not match the release's .sha256" >&2; return 1; }
  (cd "$f_dir" && unzip -q -o "$f_zip" "openccu-lite-x86_64-ova-$f_v.img" "openccu-lite-x86_64-ova-$f_v.img.sha256" && rm -f "$f_zip") >&2 \
    || { say "cannot unpack $f_zip" >&2; return 1; }
  (cd "$f_dir" && sha256sum -c --quiet "openccu-lite-x86_64-ova-$f_v.img.sha256") >&2 || { say "the image in $f_zip does not match its .sha256" >&2; return 1; }
  say "$f_tag: $f_zip checked (sha256 of the zip and of the image in it)" >&2
  echo "$f_dir/openccu-lite-x86_64-ova-$f_v.img"
}
# rootfs_beside <image>: partition 2 (the rootfs) as rootfs.ext4 beside the image, as the build leaves it
rootfs_beside() {
  rb=$(python3 -c 'import struct, sys
d = open(sys.argv[1], "rb").read(512)
assert d[510:512] == b"\x55\xaa"
s, n = struct.unpack("<II", d[446 + 16 + 8:446 + 16 + 16])
print(s, n)' "$1") || return 1
  [ -n "$rb" ] && dd if="$1" of="$(dirname "$1")/rootfs.ext4" bs=512 skip="${rb% *}" count="${rb#* }" status=none
}

case "$NEW" in
  v[0-9]*)
    NEW_IMG=$(fetch "$NEW" "$DL/new") || die "the new image $NEW"
    rootfs_beside "$NEW_IMG" || die "cannot take the rootfs out of $NEW_IMG"
    PASS=${LITE_QEMU_RESTORE_PASS:-}
    ;;
  *)
    [ -f "$NEW" ] || die "$NEW is neither an image nor a release tag"
    NEW_IMG=$NEW
    PASS=${LITE_QEMU_RESTORE_PASS-$(dirname "$NEW")/qemu-restore.pass}
    ;;
esac
[ -f "$(dirname "$NEW_IMG")/rootfs.ext4" ] || die "no rootfs.ext4 beside $NEW_IMG"
NEW_V=$("$DEBUGFS" -R 'cat /VERSION' "$(dirname "$NEW_IMG")/rootfs.ext4" 2>/dev/null | sed -n 's/^LITE=//p')
[ -n "$NEW_V" ] || die "no LITE= in the new image's /VERSION"
if [ -z "$FROM_TAG" ]; then
  # the newest release that is not this version: N-1 of a round that is not published yet, or of a
  # published N
  auth=(); [ -n "${GH_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GH_TOKEN")
  FROM_TAG=$(curl -fsSL --max-time 60 "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$GH_REPO/releases?per_page=20" \
    | python3 -c 'import json, sys
v = sys.argv[1]
for r in json.load(sys.stdin):
    if not r.get("draft") and r["tag_name"] != "v" + v:
        print(r["tag_name"]); break' "$NEW_V") || die "cannot read $GH_REPO's releases"
  [ -n "$FROM_TAG" ] || die "no release other than v$NEW_V on $GH_REPO"
fi
[ "$FROM_TAG" != "v$NEW_V" ] || die "the previous release $FROM_TAG is the new image's own version"
say "new: $NEW_IMG ($NEW_V); previous: $FROM_TAG"
FROM_IMG=$(fetch "$FROM_TAG" "$DL/from") || die "the previous release $FROM_TAG"

[ -z "$PASS" ] || rm -f "$PASS"
LITE_QEMU_RESTORE_FROM="$FROM_IMG" LITE_QEMU_RESTORE_PASS="$PASS" LITE_QEMU_ADDONS='' \
  bash "$HERE/lite-qemu-test.sh" "$NEW_IMG" "$PORT"
rc=$?
say "lite-qemu-test.sh: exit $rc${PASS:+ (pass record: $PASS)}"
exit $rc
