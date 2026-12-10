#!/bin/sh
# openccu-lite: the recovery installs a release zip from the archive, without unpacking it.
#
# Upstream's fwprepare unpacks the uploaded zip beside itself on the userfs - the image is eight
# times the archive, 2.4 GB written and read back for a 300 MB download - and fwinstall writes the
# partitions from the unpacked image. Task 530: for a zip of the release's shape (one *.img, its
# *.img.sha256, an MBR with a FAT and a Linux partition at MiB boundaries) fwprepare streams the
# image once through sha256sum without writing a partition, keeping only the boot partition
# (for the PLATFORM check), and fwinstall streams it a second time into the rootfs partition,
# compares the checksum again and then writes the boot partition. The archive stays for a retry.
#
#   - the static part: the functions are there, upstream's zip branch is untouched behind the
#     new one, the rootfs is written before the boot partition, the archive is not removed;
#   - which zips are taken (zip_stream_probe from fwinstall.sh, in an unprivileged container,
#     with the container's tools and with busybox's): the release's shape yes; no checksum,
#     two images, names with spaces, GPT, other partition types, off the MiB boundary,
#     a table that points behind the image, no table, not a zip - all no, so they go
#     upstream's way;
#   - fwinstall.sh whole, under busybox ash, on a loop-device disk in a privileged container
#     (lite-fwinstall-stream-inner.sh), again with both tool sets: the install, the retry of a
#     write cut short, the archive gone, a wrong checksum, a damaged archive, another board's
#     image, a boot partition of another size, no room, upstream's way for a zip without a
#     checksum, and the boot loader sectors of a board that has them. Skipped with a note when
#     docker or the host's loop devices are not available (the project's own runner has no
#     /dev/loop-control; GitHub's runners and a workstation have).
#
#   - what the running system checked before the reboot: occulited leaves a marker beside the
#     update link - the archive's path, size and sha256, the image's name and checksum. The
#     recovery holds the archive against it (zip_stream_checked) and, only when everything fits,
#     leaves out its own pass over the whole image before the write; the write's comparison of
#     the image with the archive's checksum stays. Every marker that does not fit, is not root's
#     file or is a link means the full pass.
#
#   - occulited makes the same decision before the reboot (how much room the recovery will need:
#     internal/system/updatestream.go). Its fixtures - tiny zips of every shape with the verdict
#     on each - are read here too when occulited's source is given, so the two cannot drift
#     apart unnoticed. Without the argument, or with an occulited from before the fixtures, that
#     part is skipped with a note.
#
# Usage: sh scripts/testcases/lite-fwinstall-stream-test.sh [occulited's source]   (from the fork's checkout)
#        LITE_STREAM_NO_DOCKER=1 skips the container parts.
set -u
HERE=$(cd "$(dirname "$0")/../.." && pwd)
FIX=""
[ -n "${1:-}" ] && [ -f "$1/internal/system/testdata/updatestream/verdicts.txt" ] && FIX=$(cd "$1/internal/system/testdata/updatestream" && pwd)
REC="$HERE/buildroot-external/package/recovery-system/external/overlay/base"
FW="$REC/bin/fwinstall.sh"
CGI="$REC/www/cgi-bin/lite_unavailable.cgi"

fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

bash -n "$FW" && ok "fwinstall.sh parses" || bad "fwinstall.sh does not parse"
for fn in mbr_part zip_stream_probe zip_stream_run zip_stream_carve zip_stream_rootfs image_platform zip_stream_prepare zip_stream_verify stream_env_get fwinstall_stream_rootfs fwinstall_stream_bootfs zip_stream_keep zip_stream_keep_head check_marker_get zip_stream_checked; do
  grep -q "^$fn()\$" "$FW" || bad "$fn() is not in fwinstall.sh"
done
[ "$fails" = 0 ] && ok "the stream functions are there"

fp=$(sed -n '/^fwprepare()$/,/^}$/p' "$FW")
fi=$(sed -n '/^fwinstall()$/,/^}$/p' "$FW")
# fwprepare: the new branch before upstream's, which is still there and still unpacks
echo "$fp" | awk '/zip_stream_probe "\$\{filename\}"/ && !a { a = NR } /echo -ne "zip identified, "$/ && !b { b = NR } END { exit !(a && b && a < b) }' \
  && ok "fwprepare asks zip_stream_probe before upstream's zip branch" || bad "the stream branch is not before upstream's zip branch"
echo "$fp" | grep -q 'unzip_firmware_retry "${filename}" "${TMPDIR}"' && ok "upstream's branch still unpacks what the probe does not take (sparse, OpenCCU #4741)" || bad "upstream's unpacking is gone"
echo "$fp" | grep -q 'zip_stream_verify "${filename}"' && ok "the image is verified in fwprepare, before the update is linked" || bad "no zip_stream_verify in fwprepare"
echo "$fp" | awk '/zip_stream_verify "\$\{filename\}"/ && !v { v = NR } /ln -sfn "\$\{TMPDIR\}" \/usr\/local\/.firmwareUpdate/ && !l { l = NR } END { exit !(v && l && v < l) }' \
  && ok "and the link comes after it" || bad "the update is linked before the image is verified"
echo "$fp" | grep -q '\[\[ ! -f "${TMPDIR}/${STREAM_ENV}" \]\]' && ok "a streamed update needs no update_script" || bad "the update_script rule does not know the stream description"

# nothing is removed in the stream branch: the archive stays for the retry
sp=$(sed -n '/^zip_stream_prepare()$/,/^}$/p; /^zip_stream_verify()$/,/^}$/p' "$FW")
echo "$sp" | grep -q 'rm -f "${filename}"\|rm -f "${zip}"' && bad "the stream path removes the archive" || ok "the stream path keeps the archive"
echo "$sp" | grep -q 'resize_rootfs "${ROOTFS_SIZE}" "${STREAM_ROOT_SIZE}"' && ok "a rootfs of another size is resized as upstream does, before the image is read" || bad "zip_stream_prepare does not resize the rootfs"
echo "$sp" | awk '/rm -rf "\$\{TMPDIR\}"/ && !r { r = NR } /resize_rootfs "/ && !z { z = NR } END { exit !(r && z && r < z) }' && ok "and nothing of the update lies in the userfs while it is moved" || bad "the update directory is not removed before the resize"
# verify: checksum, then platform, then the description
sv=$(sed -n '/^zip_stream_verify()$/,/^}$/p' "$FW")
echo "$sv" | awk '/STREAM_GOT.*!=.*STREAM_SHA256/ && !c { c = NR } /image_platform/ && !p { p = NR } />"\$\{TMPDIR\}\/\$\{STREAM_ENV\}"/ && !e { e = NR } END { exit !(c && p && e && c < p && p < e) }' \
  && ok "zip_stream_verify: the checksum, the platform, then the description fwinstall reads" || bad "zip_stream_verify's order"
# the marker: asked with the file's own checksum of step 2, the full pass in the other branch; the
# write's comparison is in fwinstall_stream_rootfs whatever the marker said; a finished install
# removes it
echo "$sv" | grep -q 'if zip_stream_checked "${zip}" "$(echo "${CHKSUM:-}" | awk' && ok "zip_stream_verify asks the marker with the checksum fwprepare computed of the file" || bad "zip_stream_verify does not ask zip_stream_checked with CHKSUM"
echo "$sv" | awk '/zip_stream_checked/ && !m { m = NR } /^  else$/ && m && !e { e = NR } /zip_stream_run "\$\{zip\}" zip_stream_carve/ && !r { r = NR } END { exit !(m && e && r && m < e && e < r) }' \
  && ok "and reads the whole image when the marker does not fit" || bad "the full pass is not the marker's other branch"
sed -n '/^zip_stream_checked()$/,/^}$/p' "$FW" | grep -q 'CHECK_SHA256)" = "${sum}"' && ok "zip_stream_checked compares the archive's sha256" || bad "zip_stream_checked does not compare CHECK_SHA256"
sed -n '/^write_end()$/,/^}$/p' "$FW" | grep -q 'rm -f "${CHECK_MARKER}"' && ok "a finished install removes the marker" || bad "write_end leaves the marker"
# install: every check before the first write, the rootfs before the boot partition, the checksum again
sr=$(sed -n '/^fwinstall_stream_rootfs()$/,/^}$/p' "$FW")
echo "$sr" | awk '/different size than provided image/ { s = NR } /incorrect hardware platform/ { p = NR } /is gone/ { g = NR } /zip_stream_run/ && !w { w = NR } END { exit !(s && p && g && w && s < w && p < w && g < w) }' \
  && ok "fwinstall_stream_rootfs: sizes, platform and the archive are checked before the write" || bad "a check comes after the write in fwinstall_stream_rootfs"
echo "$sr" | awk '/zip_stream_run/ && !w { w = NR } /STREAM_GOT.*!=.*STREAM_SHA256/ && !c { c = NR } END { exit !(w && c && w < c) }' \
  && ok "and the stream's checksum is compared again after it" || bad "no second checksum comparison"
echo "$fi" | awk '/fwinstall_stream_rootfs$/ && !r { r = NR } /fwinstall_stream_bootfs$/ && !b { b = NR } END { exit !(r && b && r < b) }' \
  && ok "fwinstall: the rootfs before the boot partition (the recovery lives there)" || bad "the boot partition is not written after the rootfs"
grep -q "tee /proc/self/fd/3" "$FW" && ok "the checksum copy leaves through a file descriptor (no fifo, nothing in the background)" || bad "zip_stream_run has no fd 3 copy"
grep -q 'mkfifo' "$FW" && bad "a fifo in fwinstall.sh" || ok "no fifo"
grep -q "'') s=\$(cat \"\$R/sys/class/block/\$part/size\"" "$CGI" && ok "the status CGI takes the partition's size for a dd without if=" || bad "lite_unavailable.cgi does not know a streamed write"

# --- the containers ----------------------------------------------------------------------------------
PKGS="busybox zip unzip bsdextrautils fdisk file util-linux"
apt='export DEBIAN_FRONTEND=noninteractive; for try in 1 2 3; do
  apt-get -qq update >/tmp/apt.log 2>&1 && apt-get -qq install -y --no-install-recommends PKGS >>/tmp/apt.log 2>&1 && break
  [ $try = 3 ] && { echo "apt failed 3 times:"; tail -n 20 /tmp/apt.log; exit 3; }
  sleep $((try * 10))
done'
run() { # <name> <docker options...> -- <packages> <inner arguments>
  name=$1; shift
  opts=""
  while [ "$1" != "--" ]; do opts="$opts $1"; shift; done
  shift
  pk=$1; shift
  out="${TMPDIR:-/tmp}/lite-stream.$$"
  # shellcheck disable=SC2086
  if docker run --rm $opts -v "$HERE:/fork:ro" debian:trixie-slim \
       sh -c "$(printf '%s' "$apt" | sed "s/PKGS/$pk/"); bash /fork/scripts/testcases/lite-fwinstall-stream-inner.sh /fork $*" >"$out" 2>&1; then
    sed 's/^/     /' "$out"; ok "$name"
  elif grep -q '^skip: ' "$out"; then
    sed 's/^/     /' "$out"; echo "skip $name"
  else
    sed 's/^/     /' "$out"; bad "$name"
  fi
  rm -f "$out"
}
if [ "${LITE_STREAM_NO_DOCKER:-0}" = 1 ]; then
  echo "skip the container parts (LITE_STREAM_NO_DOCKER=1)"
elif ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
  echo "skip the container parts: docker is not available"
else
  fx=""
  [ -n "$FIX" ] && fx="-v $FIX:/fixtures:ro"
  [ -n "$FIX" ] || echo "note: no occulited fixtures (give occulited's source as the argument)"
  # shellcheck disable=SC2086
  run "which zips are taken (the container's tools)" $fx -- "$PKGS" gnu probe
  # shellcheck disable=SC2086
  run "which zips are taken (busybox's tools)" $fx -- "$PKGS" busybox probe
  if [ ! -e /dev/loop-control ]; then
    echo "skip the installs: no loop devices on this host (/dev/loop-control)"
  else
    # privileged for losetup, mount and partprobe; /dev of the host so the partition nodes appear
    run "the installs on a loop-device disk (the container's tools)" --privileged -v /dev:/dev -- "$PKGS parted e2fsprogs dosfstools" gnu disk
    run "the installs on a loop-device disk (busybox's tools)" --privileged -v /dev:/dev -- "$PKGS parted e2fsprogs dosfstools" busybox disk
  fi
fi

echo; [ "$fails" -eq 0 ] && { echo "lite-fwinstall-stream-test: all checks passed"; exit 0; }
echo "lite-fwinstall-stream-test: $fails check(s) failed"; exit 1
