#!/bin/bash
# openccu-lite: the recovery's fwinstall.sh installing a release zip from the archive itself
# (task 530), on a loop-device disk. Run by lite-fwinstall-stream-test.sh inside a privileged
# container (it partitions, formats, mounts and overwrites a disk image of its own, replaces
# /usr/local by a link and writes /etc/fstab and /VERSION); do not run it on a real system.
#
#   $1  the fork's checkout (read only)
#   $2  "gnu" (the container's coreutils, Info-ZIP's unzip) or "busybox" (the recovery's
#       kind: unzip, dd, tee, sha256sum, hexdump, cat, head and awk are busybox applets)
#   $3  "probe": only the part that needs no privileges - which zips zip_stream_probe takes
#       (with occulited's fixtures when they are mounted at /fixtures); "disk": only the
#       installs on the loop device; nothing: both
#
# The disk is shaped like a card of the product: bootfs (FAT, 16 MiB, at sector 1 as genimage
# puts it - the partitions are whole MiB in size but do not start at MiB boundaries), rootfs
# (ext4, 32 MiB), userfs (ext4, 128 MiB) and free space behind it. The update is a zip like the
# release's: one image with the same three partitions, its sha256, the EULAs. fwinstall.sh runs
# whole and unchanged, under busybox ash (the recovery's shell), against the real paths it uses.
set -u
FORK=$1
KIND=${2:-gnu}
PART=${3:-all}
FW="$FORK/buildroot-external/package/recovery-system/external/overlay/base/bin/fwinstall.sh"
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

W=/tmp/stream; rm -rf "$W"; mkdir -p "$W"
DISK="$W/disk.img"
MiB=$((1024*1024))

# --- the tools --------------------------------------------------------------------------------------
if [ "$KIND" = busybox ]; then
  for a in unzip dd tee sha256sum hexdump cat head awk; do
    ln -sf /usr/bin/busybox "/usr/bin/$a" || { bad "busybox applet $a"; exit 1; }
  done
  [ "$(readlink -f /usr/bin/unzip)" = /usr/bin/busybox ] && [ "$(readlink -f /bin/dd)" = /usr/bin/busybox ] && ok "unzip, dd, tee, sha256sum, hexdump, cat, head, awk are busybox's" || bad "the applets are not busybox's"
fi
mkdir -p /lib /mnt /bootfs /rootfs /userfs
cp "$FORK/buildroot-external/package/recovery-system/external/overlay/base/lib/librecovery.sh" /lib/librecovery.sh

# --- an image: <file> <platform> <marker> [rootfs MiB] [boot MiB] [boot start sector] -------------------
# MBR, FAT boot partition with VERSION, ext4 rootfs with VERSION behind it, a small userfs
mkimage() {
  img=$1; platform=$2; marker=$3; root=${4:-32}; boot=${5:-16}; bs=${6:-1}
  rs=$((bs + boot * 2048)); us=$((rs + root * 2048))
  rm -f "$img" "$W/b.vfat" "$W/r.ext4"; rm -rf "$W/rootdir"
  truncate -s $(( (us + 8 * 2048) * 512 )) "$img"
  printf 'label: dos\nlabel-id: 0xdeedbeef\nstart=%d,size=%d,type=c,bootable\nstart=%d,size=%d,type=83\nstart=%d,size=%d,type=83\n' \
    "$bs" $((boot * 2048)) "$rs" $((root * 2048)) "$us" $((8 * 2048)) | sfdisk -q "$img" >/dev/null 2>&1 || return 1
  truncate -s $((boot * MiB)) "$W/b.vfat"; mkfs.vfat -n bootfs "$W/b.vfat" >/dev/null 2>&1 || return 1
  mount -o loop "$W/b.vfat" /mnt || return 1
  printf 'VERSION=9.9.9\nPRODUCT=%s\nPLATFORM=%s\n' "$platform" "$platform" >/mnt/VERSION
  echo "$marker" >/mnt/marker.txt; head -c 300000 /dev/urandom >/mnt/kernel.bin
  umount /mnt || return 1
  mkdir -p "$W/rootdir/bin"; printf 'VERSION=9.9.9\nPRODUCT=%s\nPLATFORM=%s\n' "$platform" "$platform" >"$W/rootdir/VERSION"
  echo "$marker" >"$W/rootdir/marker.txt"; head -c 2000000 /dev/urandom >"$W/rootdir/bin/blob"
  truncate -s $((root * MiB)) "$W/r.ext4"; mkfs.ext4 -q -F -L rootfs -d "$W/rootdir" "$W/r.ext4" >/dev/null 2>&1 || return 1
  dd if="$W/b.vfat" of="$img" bs=512 seek="$bs" conv=notrunc status=none || return 1
  dd if="$W/r.ext4" of="$img" bs=512 seek="$rs" conv=notrunc status=none || return 1
  # the boot loader's sectors, where the image has room for them: something to recognise
  if [ "$bs" -ge 2048 ]; then
    head -c $((2047 * 512)) /dev/urandom | dd of="$img" bs=512 seek=1 conv=notrunc status=none || return 1
  fi
}
# a release zip: <zip> <image> ["nosum" | "badsum"]
mkzip() {
  zip=$1; img=$2; how=${3:-}
  d="$W/zipdir"; rm -rf "$d"; mkdir -p "$d"; cp "$img" "$d/new-9.9.9.img"
  ( cd "$d" && sha256sum new-9.9.9.img >new-9.9.9.img.sha256 && echo de >EULA.de && echo en >EULA.en && echo lic >LICENSE )
  [ "$how" = nosum ] && rm -f "$d/new-9.9.9.img.sha256"
  [ "$how" = badsum ] && echo "0000000000000000000000000000000000000000000000000000000000000000  new-9.9.9.img" >"$d/new-9.9.9.img.sha256"
  rm -f "$zip"; ( cd "$d" && /usr/bin/zip -q "$zip" ./* ) || return 1
  rm -rf "$d"
}

# --- which zips are installed from the archive: zip_stream_probe, taken from fwinstall.sh ---------------
# a tiny image: <file> <sfdisk lines> [size in MiB]
tiny() { rm -f "$1"; truncate -s $(( ${3:-3} * MiB )) "$1"; printf 'label: dos\n%b' "$2" | sfdisk -q "$1" >/dev/null 2>&1; }
# probe <zip>: prints "yes <member> <boot start> <boot size> <root start> <root size>" or "no"
probe() {
  busybox sh -c ". '$W/probe-fn.sh'; if zip_stream_probe \"\$1\"; then echo \"yes \$STREAM_MEMBER \$STREAM_BOOT_START \$STREAM_BOOT_SIZE \$STREAM_ROOT_START \$STREAM_ROOT_SIZE\"; else echo no; fi" probe "$1" 2>&1
}
probes() {
  { echo 'STREAM_MIB=1048576'; sed -n '/^mbr_part()$/,/^}$/p; /^zip_stream_probe()$/,/^}$/p' "$FW"; } >"$W/probe-fn.sh"
  grep -q '^zip_stream_probe()$' "$W/probe-fn.sh" && grep -q '^mbr_part()$' "$W/probe-fn.sh" && ok "probe: both functions extracted" || { bad "probe: functions not found in $FW"; return; }
  P="$W/p"; mkdir -p "$P"; cd "$P" || return
  GOOD='start=1,size=2048,type=c,bootable\nstart=2049,size=2048,type=83\n'
  z() { rm -f "$P/$1"; /usr/bin/zip -q "$P/$1" "${@:2}"; }
  tiny a.img "$GOOD"; sha256sum a.img >a.img.sha256; echo de >EULA.de; echo en >EULA.en
  z good.zip a.img a.img.sha256 EULA.de EULA.en
  [ "$(probe "$P/good.zip")" = "yes a.img 512 $MiB $((MiB + 512)) $MiB" ] && ok "probe: the release's shape is taken, the partitions read from the image's table" || bad "probe good: $(probe "$P/good.zip")"
  z nosum.zip a.img EULA.de EULA.en
  [ "$(probe "$P/nosum.zip")" = no ] && ok "probe: no checksum in the archive: not taken" || bad "probe nosum: $(probe "$P/nosum.zip")"
  cp a.img b.img; sha256sum b.img >b.img.sha256; z two.zip a.img a.img.sha256 b.img b.img.sha256
  [ "$(probe "$P/two.zip")" = no ] && ok "probe: two images: not taken" || bad "probe two: $(probe "$P/two.zip")"
  cp a.img.sha256 keep.sha256; echo "not a checksum" >a.img.sha256; z garbage.zip a.img a.img.sha256
  [ "$(probe "$P/garbage.zip")" = no ] && ok "probe: a checksum file without a checksum: not taken" || bad "probe garbage: $(probe "$P/garbage.zip")"
  cp keep.sha256 a.img.sha256
  cp good.zip "with space.zip"
  [ "$(probe "$P/with space.zip")" = no ] && ok "probe: an archive path with a space: not taken" || bad "probe space: $(probe "$P/with space.zip")"
  mkdir -p sub; cp a.img "sub/my image.img"; ( cd sub && sha256sum "my image.img" >"my image.img.sha256" && /usr/bin/zip -q "$P/spacemember.zip" "my image.img" "my image.img.sha256" )
  [ "$(probe "$P/spacemember.zip")" = no ] && ok "probe: an image name with a space: not taken" || bad "probe spacemember: $(probe "$P/spacemember.zip")"
  # the partition tables that are not the release's
  t() { # <name> <sfdisk lines> <what>
    tiny a.img "$2" "${4:-3}"; sha256sum a.img >a.img.sha256; z "$1.zip" a.img a.img.sha256
    [ "$(probe "$P/$1.zip")" = no ] && ok "probe: $3: not taken" || bad "probe $1: $(probe "$P/$1.zip")"
  }
  t gpt 'start=1,size=6143,type=ee\n' "a protective MBR (GPT)"
  t linuxfirst 'start=2048,size=2048,type=83\nstart=4096,size=2048,type=83\n' "a first partition that is not FAT"
  t fatsecond 'start=2048,size=2048,type=c\nstart=4096,size=2048,type=c\n' "a second partition that is not Linux"
  t oddsize 'start=1,size=2048,type=c\nstart=2049,size=2047,type=83\n' "a partition that is not whole MiB in size"
  tiny a.img 'start=2048,size=2048,type=c,bootable\nstart=4096,size=2048,type=83\n'; sha256sum a.img >a.img.sha256; z aligned.zip a.img a.img.sha256
  [ "$(probe "$P/aligned.zip")" = "yes a.img $MiB $MiB $((2 * MiB)) $MiB" ] && ok "probe: partitions at MiB boundaries are taken as well" || bad "probe aligned: $(probe "$P/aligned.zip")"
  t onepart 'start=2048,size=2048,type=c\n' "no second partition"
  tiny a.img 'start=1,size=2048,type=c\nstart=2049,size=6144,type=83\n' 5; truncate -s 3M a.img; sha256sum a.img >a.img.sha256; z beyond.zip a.img a.img.sha256
  [ "$(probe "$P/beyond.zip")" = no ] && ok "probe: a rootfs that ends behind the image: not taken" || bad "probe beyond: $(probe "$P/beyond.zip")"
  truncate -s 3M a.img; dd if=/dev/zero of=a.img bs=512 count=1 conv=notrunc status=none; sha256sum a.img >a.img.sha256; z nombr.zip a.img a.img.sha256
  [ "$(probe "$P/nombr.zip")" = no ] && ok "probe: no partition table: not taken" || bad "probe nombr: $(probe "$P/nombr.zip")"
  head -c 300 /dev/urandom >a.img; sha256sum a.img >a.img.sha256; z short.zip a.img a.img.sha256
  [ "$(probe "$P/short.zip")" = no ] && ok "probe: an image shorter than a sector: not taken" || bad "probe short: $(probe "$P/short.zip")"
  head -c 5000 /dev/urandom >notazip.zip
  [ "$(probe "$P/notazip.zip")" = no ] && ok "probe: not a zip: not taken" || bad "probe notazip: $(probe "$P/notazip.zip")"
  [ ! -e /tmp/fwstream.mbr ] && ok "probe: the sector it read is removed" || bad "probe: /tmp/fwstream.mbr left behind"
  cd / || return
  # the fixtures occulited decides by as well (its internal/system/testdata/updatestream, mounted
  # at /fixtures when the outer test was given occulited's source): the same verdict on every zip
  if [ -f /fixtures/verdicts.txt ]; then
    n=0; wrong=0
    while read -r zip want; do
      [ -n "$zip" ] || continue
      n=$((n+1))
      got=$(probe "/fixtures/$zip")
      [ "$got" = "$want" ] || { bad "fixture $zip: $got, occulited's verdicts.txt says $want"; wrong=$((wrong+1)); }
    done </fixtures/verdicts.txt
    [ "$n" -ge 15 ] && [ "$wrong" = 0 ] && ok "probe: the same verdict as occulited on its $n fixtures" || bad "probe: $wrong of $n fixtures differ"
    for f in /fixtures/*.zip; do grep -q "^$(basename "$f") " /fixtures/verdicts.txt || bad "fixture $(basename "$f") has no verdict"; done
  else
    echo "skip the shared fixtures: no occulited source given, or it has none yet (internal/system/testdata/updatestream)"
  fi
}
# --- the marker of what the running system checked: zip_stream_checked, taken from fwinstall.sh ---------
# checked <zip> <sha256>: "yes" or "no" (STREAM_MEMBER and STREAM_SHA256 as the probe sets them)
checked() {
  busybox sh -c ". '$W/probe-fn.sh'; . '$W/marker-fn.sh'; CHECK_MARKER='$W/m/marker'; zip_stream_probe \"\$1\" || { echo noprobe; exit; }; if zip_stream_checked \"\$1\" \"\$2\"; then echo yes; else echo no; fi" checked "$1" "$2" 2>&1
}
markers() {
  sed -n '/^check_marker_get()$/,/^}$/p; /^zip_stream_checked()$/,/^}$/p' "$FW" >"$W/marker-fn.sh"
  grep -q '^zip_stream_checked()$' "$W/marker-fn.sh" && grep -q '^check_marker_get()$' "$W/marker-fn.sh" && ok "marker: both functions extracted" || { bad "marker: functions not found in $FW"; return; }
  M="$W/m"; mkdir -p "$M"; cd "$M" || return
  tiny a.img 'start=1,size=2048,type=c,bootable\nstart=2049,size=2048,type=83\n'; sha256sum a.img >a.img.sha256; echo de >EULA.de; echo en >EULA.en
  rm -f "$M/u.zip"; /usr/bin/zip -q "$M/u.zip" a.img a.img.sha256 EULA.de EULA.en
  ZS=$(sha256sum "$M/u.zip" | cut -d' ' -f1); IS=$(cut -d' ' -f1 a.img.sha256); SZ=$(stat -c%s "$M/u.zip")
  # mk [KEY=value ...]: the marker occulited writes for u.zip, with lines replaced
  mk() {
    rm -f "$M/marker"
    printf 'CHECK_FORMAT=1\nCHECK_ARCHIVE=%s\nCHECK_SIZE=%s\nCHECK_MTIME=1\nCHECK_SHA256=%s\nCHECK_MEMBER=a.img\nCHECK_MEMBER_SHA256=%s\n' "$M/u.zip" "$SZ" "$ZS" "$IS" >"$M/marker"
    for kv in "$@"; do sed -i "s|^${kv%%=*}=.*|$kv|" "$M/marker"; done
  }
  no() { # <what> [KEY=value ...]
    what=$1; shift; mk "$@"
    [ "$(checked "$M/u.zip" "$ZS")" = no ] && ok "marker: $what: the full pass" || bad "marker $what: $(checked "$M/u.zip" "$ZS")"
  }
  mk
  [ "$(checked "$M/u.zip" "$ZS")" = yes ] && ok "marker: the archive, its size, its sha256, the image and its checksum fit: taken" || bad "marker good: $(checked "$M/u.zip" "$ZS")"
  [ "$(checked "$M/u.zip" "$(echo "$ZS" | tr 0-9a-f 1-9a-f0)")" = no ] && ok "marker: the file hashes to something else: the full pass" || bad "marker: another file hash is taken"
  [ "$(checked "$M/u.zip" "")" = no ] && ok "marker: no checksum of the file: the full pass" || bad "marker: taken without the file's checksum"
  ln -s "$M" "$W/mlink"; mk "CHECK_ARCHIVE=$W/mlink/u.zip"
  [ "$(checked "$M/u.zip" "$ZS")" = yes ] && ok "marker: the same file through a link (the recovery's /usr/local) is the same file" || bad "marker link: $(checked "$M/u.zip" "$ZS")"
  rm -f "$M/marker"
  [ "$(checked "$M/u.zip" "$ZS")" = no ] && ok "marker: none there: the full pass" || bad "marker: taken without a marker"
  no "another format" CHECK_FORMAT=2
  no "another archive" "CHECK_ARCHIVE=$M/other.zip"
  no "no archive named" "CHECK_ARCHIVE="
  no "another size" "CHECK_SIZE=$((SZ + 1))"
  no "another sha256 of the archive" "CHECK_SHA256=$(printf '%064d' 0)"
  no "a sha256 in capitals" "CHECK_SHA256=$(echo "$ZS" | tr a-f A-F | sed 's/^./A/')"
  no "another image name" CHECK_MEMBER=b.img
  no "another checksum of the image" "CHECK_MEMBER_SHA256=$(printf '%064d' 0)"
  no "a value with a shell's characters" 'CHECK_SHA256=$(id)'
  mk; mv "$M/marker" "$M/real"; ln -s "$M/real" "$M/marker"
  [ "$(checked "$M/u.zip" "$ZS")" = no ] && ok "marker: a link in its place: the full pass" || bad "marker: a link is taken"
  rm -f "$M/marker"; mk; chown 1000 "$M/marker"
  [ "$(checked "$M/u.zip" "$ZS")" = no ] && ok "marker: not root's file: the full pass" || bad "marker: another user's file is taken"
  rm -f "$M/marker"; mkdir "$M/marker"
  [ "$(checked "$M/u.zip" "$ZS")" = no ] && ok "marker: a directory in its place: the full pass" || bad "marker: a directory is taken"
  rmdir "$M/marker"
  cd / || return
}
if [ "$PART" != disk ]; then probes; markers; fi
if [ "$PART" = probe ]; then
  rm -rf "$W"
  echo; [ "$fails" -eq 0 ] && { echo "lite-fwinstall-stream-inner ($KIND, probe): all checks passed"; exit 0; }
  echo "lite-fwinstall-stream-inner ($KIND, probe): $fails check(s) failed"; exit 1
fi

# --- the disk ---------------------------------------------------------------------------------------
LOOP=""
cleanup() {
  umount /mnt 2>/dev/null; umount /userfs 2>/dev/null; umount /rootfs 2>/dev/null; umount /bootfs 2>/dev/null
  [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null
  rm -rf "$W"
}
trap cleanup EXIT
# the partition nodes of the new loop device, with the new table's sizes: a node left from the
# disk before (the same loop number) may still be there while the kernel reads the table
nodes() {
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ "$(blockdev --getsize64 "${LOOP}p3" 2>/dev/null)" = $((128 * MiB)) ] && [ "$(blockdev --getsize64 "${LOOP}p2" 2>/dev/null)" = $((32 * MiB)) ] && [ "$(blockdev --getsize64 "${LOOP}p1" 2>/dev/null)" = $((16 * MiB)) ] && return 0
    partprobe "$LOOP" >/dev/null 2>&1
    for p in /sys/class/block/"$(basename "$LOOP")"/"$(basename "$LOOP")"p*; do
      [ -e "$p/dev" ] || continue
      [ -b "/dev/$(basename "$p")" ] || mknod "/dev/$(basename "$p")" b "$(cut -d: -f1 "$p/dev")" "$(cut -d: -f2 "$p/dev")" 2>/dev/null
    done
    sleep 0.3
  done
  return 1
}
# newdisk <platform> [boot start sector]: a fresh card running "old", everything mounted as in the recovery
newdisk() {
  umount /userfs 2>/dev/null; umount /rootfs 2>/dev/null; umount /bootfs 2>/dev/null
  [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null
  BS=${2:-1}; RS=$((BS + 16 * 2048))
  mkimage "$W/old.img" "$1" old 32 16 "$BS" || { bad "setup: the old image"; return 1; }
  rm -f "$DISK"; cp "$W/old.img" "$DISK"; truncate -s $((200 * MiB)) "$DISK"
  # the userfs: 128 MiB instead of the image's 8
  printf 'label: dos\nlabel-id: 0xdeedbeef\nstart=%d,size=32768,type=c,bootable\nstart=%d,size=65536,type=83\nstart=%d,size=262144,type=83\n' "$BS" "$RS" $((RS + 65536)) | sfdisk -q "$DISK" >/dev/null 2>&1 || { bad "setup: sfdisk"; return 1; }
  LOOP=$(losetup -fP --show "$DISK" 2>/dev/null) || { bad "setup: losetup"; return 1; }
  nodes || { bad "setup: no partition nodes for $LOOP"; return 1; }
  mkfs.ext4 -q -F -L userfs "${LOOP}p3" >"$W/setup.log" 2>&1 || { bad "setup: mkfs userfs: $(tr '\n' ' ' <"$W/setup.log")"; return 1; }
  sync; blkid -p "${LOOP}p1" "${LOOP}p2" "${LOOP}p3" >/dev/null 2>&1
  [ "$(blkid --label bootfs 2>/dev/null)" = "${LOOP}p1" ] && [ "$(blkid --label rootfs 2>/dev/null)" = "${LOOP}p2" ] && [ "$(blkid --label userfs 2>/dev/null)" = "${LOOP}p3" ] \
    || { echo "skip: the labels bootfs/rootfs/userfs do not lead to $LOOP (another such disk on this host)"; exit 0; }
  grep -q 'LABEL=userfs' /etc/fstab 2>/dev/null || printf 'LABEL=bootfs /bootfs vfat ro 0 0\nLABEL=rootfs /rootfs ext4 ro 0 0\nLABEL=userfs /userfs ext4 defaults,noatime 0 2\n' >>/etc/fstab
  mount /bootfs && mount /rootfs && mount -o rw /userfs || { bad "setup: mount"; return 1; }
  mkdir -p /userfs/tmp; echo "the user's data" >/userfs/keep
  # the recovery's /usr/local is the userfs; this is the test's own container, nothing else
  # shellcheck disable=SC2114
  rm -rf /usr/local; ln -s /userfs /usr/local
  printf 'VERSION=1.0\nPRODUCT=%s\nPLATFORM=%s\n' "$1" "$1" >/VERSION
  rm -f /tmp/.runningFirmwareUpdate; rmdir /tmp/.recoveryActionLock 2>/dev/null
  return 0
}
sum_part() { dd if="$1" bs=1M status=none | sha256sum | cut -d' ' -f1; }
# root_is <image> [start sector] [size MiB] [blob]: the rootfs partition holds the image's rootfs.
# Not by checksum: fwinstall mounts the partition read-only at its end, and the kernel then sets
# the journal's checksum feature in the journal superblock - two bytes, upstream's way as well.
# So: at most 16 bytes differ, and the files in it are the image's.
root_is() {
  n=$(dd if="$1" bs=512 skip="${2:-32769}" count=$((${3:-32} * 2048)) status=none | cmp -l "${LOOP}p2" - 2>/dev/null | wc -l)
  [ "$n" -le 16 ] && [ "$(sha256sum </rootfs/bin/blob | cut -d' ' -f1)" = "$(sha256sum <"${4:-$W/new.blob}" | cut -d' ' -f1)" ]
}
sum_img() { dd if="$1" bs=512 skip="$2" count=$(($3 * 2048)) status=none | sha256sum | cut -d' ' -f1; } # image, start sector, size MiB
# run fwinstall.sh under busybox ash; the output into $W/run.log, its exit code printed
fw() { busybox sh "$FW" "$@" >"$W/run.log" 2>&1; echo $?; }
log1() { tr '\n' ' ' <"$W/run.log" | cut -c1-900; }

mkimage "$W/new.img" rpi3 new || { bad "setup: the new image"; exit 1; }
NEW_BOOT=$(sum_img "$W/new.img" 1 16); NEW_ROOT=$(sum_img "$W/new.img" 32769 32)
cp "$W/rootdir/bin/blob" "$W/new.blob"

# --- 1: the release zip: nothing unpacked, rootfs then bootfs, the archive kept ----------------------
case1() {
newdisk rpi3 || return
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
[ "$OLD_BOOT" != "$NEW_BOOT" ] && [ "$OLD_ROOT" != "$NEW_ROOT" ] && ok "1 setup: the card runs the old image" || bad "1 setup: old and new do not differ"
mkzip /userfs/tmp/update.zip "$W/new.img" || { bad "1 setup: zip"; return; }
used0=$(df -B1 /userfs | awk 'END { print $3 }')
rc=$(fw /userfs/tmp/update.zip)
[ "$rc" = 0 ] && ok "1 the update ran: rc 0" || { bad "1 rc $rc: $(log1)"; return; }
grep -q 'zip identified, new-9.9.9.img is read from the archive' "$W/run.log" && ok "1 the image is read from the archive" || bad "1 not streamed: $(log1)"
grep -q 'unarchiving' "$W/run.log" && bad "1 the zip was unpacked" || ok "1 nothing unpacked"
grep -q 'OK (sha256sum, streamed)' "$W/run.log" && ok "1 the image's sha256 matched before anything was written" || bad "1 no checksum line: $(log1)"
root_is "$W/new.img" && ok "1 the rootfs partition is the image's" || bad "1 the rootfs partition differs from the image's"
[ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "1 the boot partition is the image's" || bad "1 the boot partition differs from the image's"
awk '/flashing rootfs/ && !r { r = NR } /flashing bootfs/ && !b { b = NR } END { exit !(r && b && r < b) }' "$W/run.log" && ok "1 the rootfs first, then the boot partition" || bad "1 order: $(grep -n flashing "$W/run.log" | tr '\n' ' ')"
[ "$(grep -c 'bytes in .* s (.* MB/s)' "$W/run.log")" = 2 ] && ok "1 both writes report their rate" || bad "1 rates: $(grep -c 'MB/s' "$W/run.log")"
grep -q 'Finished firmware update successfully' "$W/run.log" && ok "1 finished" || bad "1 not finished: $(log1)"
[ -f /userfs/tmp/update.zip ] && ok "1 the archive stays on the userfs" || bad "1 the archive is gone"
[ "$(ls /userfs/tmp/update.zip-dir | LC_ALL=C sort | tr '\n' ' ')" = "bootfs.part head.bin stream.env " ] && ok "1 the update directory holds the kept boot partition, the head and the description only" || bad "1 update directory: $(ls -la /userfs/tmp/update.zip-dir | tr '\n' ' ')"
[ "$(readlink /usr/local/.firmwareUpdate)" = /userfs/tmp/update.zip-dir ] && ok "1 the update link names the directory" || bad "1 link: $(readlink /usr/local/.firmwareUpdate)"
used1=$(df -B1 /userfs | awk 'END { print $3 }')
[ $((used1 - used0)) -lt $((20 * MiB)) ] && ok "1 the update took $(( (used1 - used0) / MiB )) MiB of the userfs (the image is 56)" || bad "1 the update took $(( (used1 - used0) / MiB )) MiB of the userfs"
[ "$(cat /userfs/keep)" = "the user's data" ] && ok "1 the user's data is untouched" || bad "1 the user's data"
grep -q ' /rootfs ' /proc/mounts && grep -q ' /bootfs ' /proc/mounts && ok "1 rootfs and bootfs are mounted again" || bad "1 not mounted again"
[ "$(cat /rootfs/marker.txt 2>/dev/null)" = new ] && [ "$(cat /bootfs/marker.txt 2>/dev/null)" = new ] && ok "1 both filesystems are the new ones" || bad "1 the markers: $(cat /rootfs/marker.txt /bootfs/marker.txt 2>&1 | tr '\n' ' ')"
[ ! -e /tmp/.runningFirmwareUpdate ] && ok "1 the lock is gone" || bad "1 the lock stayed"

# --- 2: the retry of a write that was cut short: fwinstall alone, from the directory and the archive --
umount /rootfs; dd if=/dev/zero of="${LOOP}p2" bs=1M count=8 seek=3 conv=notrunc status=none
[ "$(dd if="$W/new.img" bs=512 skip=32769 count=65536 status=none | cmp -l "${LOOP}p2" - 2>/dev/null | wc -l)" -gt 1000 ] && ok "2 setup: the rootfs is half written" || bad "2 setup"
rc=$(fw)
[ "$rc" = 0 ] && ok "2 the retry ran: rc 0" || bad "2 rc $rc: $(log1)"
grep -q 'found (new-9.9.9.img, from the archive)' "$W/run.log" && ok "2 from the archive again" || bad "2 $(log1)"
root_is "$W/new.img" && [ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "2 both partitions are the image's" || bad "2 the partitions differ from the image's"

# --- 3: the archive gone before the retry: refused before anything is written -------------------------
before=$(sum_part "${LOOP}p2")
mv /userfs/tmp/update.zip /userfs/tmp/away.zip
rc=$(fw)
[ "$rc" = 1 ] && grep -q 'ERROR: the archive /userfs/tmp/update.zip is gone' "$W/run.log" && ok "3 the archive gone: refused" || bad "3 rc $rc: $(log1)"
[ "$(sum_part "${LOOP}p2")" = "$before" ] && ok "3 nothing written" || bad "3 the rootfs changed"
}
case1

# refused <case> <words in the log>: rc 1, the words, both partitions as before, the upload removed
refused() {
  [ "$rc" = 1 ] && ok "$1 refused: rc 1" || bad "$1 rc $rc: $(log1)"
  grep -q "$2" "$W/run.log" && ok "$1 says: $2" || bad "$1 $(log1)"
  [ "$(sum_part "${LOOP}p1")" = "$OLD_BOOT" ] && [ "$(sum_part "${LOOP}p2")" = "$OLD_ROOT" ] && ok "$1 both partitions untouched" || bad "$1 a partition was written"
  grep -q 'flashing' "$W/run.log" && bad "$1 a write was started" || ok "$1 no write started"
  [ ! -e /userfs/tmp/update.zip ] && [ ! -e /userfs/tmp/update.zip-dir ] && ok "$1 the refused upload and its directory are removed" || bad "$1 left behind: $(ls /userfs/tmp | tr '\n' ' ')"
  [ ! -e /usr/local/.firmwareUpdate ] && ok "$1 no update linked" || bad "$1 an update is linked"
}

# --- 4: an image that does not match its checksum ---------------------------------------------------
case4() {
newdisk rpi3 || return
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkzip /userfs/tmp/update.zip "$W/new.img" badsum || { bad "4 setup"; return; }
rc=$(fw /userfs/tmp/update.zip)
refused 4 'ERROR: (sha256sum of new-9.9.9.img)'
}
case4

# --- 5: the archive damaged inside the image's data (its listing intact) ------------------------------
case5() {
newdisk rpi3 || return
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkzip /userfs/tmp/update.zip "$W/new.img" || { bad "5 setup"; return; }
size=$(stat -c%s /userfs/tmp/update.zip)
printf 'damaged-damaged-damaged-damaged-' | dd of=/userfs/tmp/update.zip bs=1 seek=$((size / 2)) conv=notrunc status=none
rc=$(fw /userfs/tmp/update.zip)
[ "$rc" = 1 ] && ok "5 refused: rc 1" || bad "5 rc $rc: $(log1)"
grep -q 'ERROR: (reading new-9.9.9.img from the archive)\|ERROR: (sha256sum of new-9.9.9.img)' "$W/run.log" && ok "5 says that the image could not be read or does not match" || bad "5 $(log1)"
[ "$(sum_part "${LOOP}p1")" = "$OLD_BOOT" ] && [ "$(sum_part "${LOOP}p2")" = "$OLD_ROOT" ] && ok "5 both partitions untouched" || bad "5 a partition was written"
}
case5

# --- 6: an image for another board ------------------------------------------------------------------
case6() {
newdisk rpi3 || return
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkimage "$W/other.img" rpi4 other || { bad "6 setup"; return; }
mkzip /userfs/tmp/update.zip "$W/other.img" || { bad "6 setup: zip"; return; }
rc=$(fw /userfs/tmp/update.zip)
refused 6 'ERROR: incorrect hardware platform (rpi4 != rpi3)'
}
case6

# --- 7: an image whose boot partition has another size ----------------------------------------------
case7() {
newdisk rpi3 || return
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkimage "$W/other.img" rpi3 other 32 8 || { bad "7 setup"; return; }
mkzip /userfs/tmp/update.zip "$W/other.img" || { bad "7 setup: zip"; return; }
rc=$(fw /userfs/tmp/update.zip)
refused 7 'ERROR: bootfs partition has different size than provided image'
}
case7

# --- 8: no room for the kept boot partition ---------------------------------------------------------
case8() {
newdisk rpi3 || return
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkzip /userfs/tmp/update.zip "$W/new.img" || { bad "8 setup"; return; }
avail=$(df -B1 /userfs | awk 'END { print $4 }')
head -c $((avail - 10 * MiB)) /dev/zero >/userfs/fill
rc=$(fw /userfs/tmp/update.zip)
refused 8 "ERROR: $((16 * MiB + 512)) bytes required!"
rm -f /userfs/fill
}
case8

# --- 9: a zip without the image's checksum goes upstream's way: unpacked ------------------------------
case9() {
newdisk rpi3 || return
mkzip /userfs/tmp/update.zip "$W/new.img" nosum || { bad "9 setup"; return; }
rc=$(fw /userfs/tmp/update.zip)
grep -q 'zip identified, unarchiving' "$W/run.log" && ok "9 unpacked as upstream does" || bad "9 $(log1)"
grep -q 'read from the archive' "$W/run.log" && bad "9 streamed without a checksum" || ok "9 not streamed"
[ "$rc" = 0 ] && root_is "$W/new.img" && [ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "9 and installed: both partitions are the image's" || bad "9 rc $rc: $(log1)"
# OpenCCU #4741: the image is unpacked as a sparse file where dd has conv=sparse (GNU's here; the
# recovery's busybox has it by its patch, the container's busybox has not and writes every block)
if [ "$KIND" = gnu ]; then
  # shellcheck disable=SC2046 # two numbers, split on purpose
  set -- $(sed -n 's/.*[^0-9]\([0-9][0-9]*\) bytes image (\([0-9][0-9]*\) bytes allocated).*/\1 \2/p' "$W/run.log" | head -n 1)
  [ -n "${2:-}" ] && [ "$2" -lt "$1" ] && ok "9 the image unpacked sparse: $2 of $1 bytes allocated" || bad "9 not unpacked sparse: $(log1)"
fi
}
case9

# --- 10: a board with boot loader sectors (ova): written from the kept head, the partition table kept --
case10() {
newdisk ova 2048 || return
mkimage "$W/ova.img" ova new 32 16 2048 || { bad "10 setup"; return; }
cp "$W/rootdir/bin/blob" "$W/ova.blob"
mkzip /userfs/tmp/update.zip "$W/ova.img" || { bad "10 setup: zip"; return; }
mbr0=$(dd if="$LOOP" bs=512 count=1 status=none | sha256sum | cut -d' ' -f1)
want=$(dd if="$W/ova.img" bs=512 skip=1 count=2047 status=none | sha256sum | cut -d' ' -f1)
[ "$(dd if="$LOOP" bs=512 skip=1 count=2047 status=none | sha256sum | cut -d' ' -f1)" != "$want" ] && ok "10 setup: the card has the old boot loader sectors" || bad "10 setup"
rc=$(fw /userfs/tmp/update.zip)
[ "$rc" = 0 ] && ok "10 the update ran: rc 0" || { bad "10 rc $rc: $(log1)"; return; }
grep -q 'updating bootloader (GRUB)... OK' "$W/run.log" && ok "10 the boot loader is updated" || bad "10 $(log1)"
[ "$(dd if="$LOOP" bs=512 skip=1 count=2047 status=none | sha256sum | cut -d' ' -f1)" = "$want" ] && ok "10 sectors 1..2047 are the image's" || bad "10 the boot loader sectors differ"
[ "$(dd if="$LOOP" bs=512 count=1 status=none | sha256sum | cut -d' ' -f1)" = "$mbr0" ] && ok "10 the card's partition table is untouched" || bad "10 sector 0 changed"
root_is "$W/ova.img" $((2048 + 32768)) 32 "$W/ova.blob" && [ "$(sum_part "${LOOP}p1")" = "$(sum_img "$W/ova.img" 2048 16)" ] && ok "10 both partitions are the image's" || bad "10 the partitions differ"
[ "$(stat -c%s /userfs/tmp/update.zip-dir/head.bin)" = $((2048 * 512)) ] && ok "10 the kept head is the image's first MiB" || bad "10 head.bin: $(stat -c%s /userfs/tmp/update.zip-dir/head.bin)"
[ "$(cat /userfs/keep)" = "the user's data" ] && ok "10 the user's data is untouched" || bad "10 the user's data"
}
case10

# --- 11-14: S90AutoUpdate after a write that did not finish (task 534) --------------------------------
# The recovery's boot script whole, under busybox ash: /bin/fwinstall.sh runs the fork's, /sbin/reboot
# only counts. A write is cut short by an unzip that gives up after 3 MiB of the image while the
# install streams it into the rootfs (/tmp/break-stream: how many times).
S90="$FORK/buildroot-external/package/recovery-system/external/overlay/base/etc/init.d/S90AutoUpdate"
printf '#!/bin/sh\nexec busybox sh %s "$@"\n' "$FW" >/bin/fwinstall.sh; chmod 0755 /bin/fwinstall.sh
printf '#!/bin/sh\necho reboot >>/tmp/reboots\n' >/sbin/reboot; chmod 0755 /sbin/reboot
if [ "$(readlink -f /usr/bin/unzip)" = /usr/bin/busybox ]; then REAL_UNZIP="busybox unzip"; else mv /usr/bin/unzip /usr/bin/unzip.real; REAL_UNZIP=/usr/bin/unzip.real; fi
rm -f /usr/bin/unzip
cat >/usr/bin/unzip <<UNZIP
#!/bin/sh
n=\$(cat /tmp/break-stream 2>/dev/null || echo 0)
if [ "\$n" -gt 0 ] && [ "\$1" = -p ] && [ "\${3%.img}" != "\$3" ] && [ -f /tmp/.fwinstall-writing ]; then
  echo \$((n - 1)) >/tmp/break-stream
  $REAL_UNZIP "\$@" | head -c 3145728
  exit 1
fi
exec $REAL_UNZIP "\$@"
UNZIP
chmod 0755 /usr/bin/unzip
s90() { rm -f /tmp/reboots; busybox sh "$S90" "$@" >"$W/s90.log" 2>&1; echo $?; }
reboots() { [ -f /tmp/reboots ] && wc -l </tmp/reboots | tr -d ' ' || echo 0; }
state() { sed -n "s/^$1=//p" /tmp/.recoveryWriteFailed 2>/dev/null; }
# stage <case>: a fresh card, the release zip linked as occulited links it, no state of a case before
stage() {
  newdisk rpi3 || return 1
  rm -f /tmp/.fwinstall-writing /tmp/.recoveryWriteFailed /tmp/.recoveryWaiting /tmp/fwinstall.log /tmp/break-stream
  mkzip /userfs/tmp/update.zip "$W/new.img" || { bad "$1 setup: zip"; return 1; }
  ln -sfn /userfs/tmp/update.zip /usr/local/.firmwareUpdate
  OLD_BOOT=$(sum_part "${LOOP}p1")
  return 0
}

case11() {
stage 11 || return
echo 1 >/tmp/break-stream
rc=$(s90 start)
[ "$(reboots)" = 1 ] && ok "11 cut short once: the retry installed it and the system reboots" || bad "11 reboots $(reboots), rc $rc: $(tr '\n' ' ' <"$W/s90.log" | cut -c1-600)"
grep -q 'Second attempt after a write that did not finish' /tmp/fwinstall.log && grep -q 'Finished firmware update successfully' /tmp/fwinstall.log && ok "11 the second attempt's log ends finished" || bad "11 log: $(tr '\n' ' ' </tmp/fwinstall.log | cut -c1-600)"
root_is "$W/new.img" && [ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "11 both partitions are the image's" || bad "11 the partitions differ"
[ ! -e /usr/local/.recoveryMode ] && [ ! -e /usr/local/.firmwareUpdate ] && [ ! -e /usr/local/.recoveryWriteFailed ] && [ ! -e /tmp/.recoveryWriteFailed ] && [ ! -e /tmp/.recoveryWaiting ] && ok "11 the markers and the state are gone" || bad "11 left: $(ls -a /usr/local/ /tmp | tr '\n' ' ')"
grep -l 'a second attempt follows' /userfs/var/recovery/*.log >/dev/null 2>&1 && ok "11 the first run's log is kept on the userfs" || bad "11 no kept log of the first run"
}
case11

case12() {
stage 12 || return
echo 2 >/tmp/break-stream
rc=$(s90 start)
[ "$rc" = 0 ] && [ "$(reboots)" = 0 ] && ok "12 cut short twice: no reboot, it waits" || bad "12 rc $rc, reboots $(reboots): $(tr '\n' ' ' <"$W/s90.log" | cut -c1-600)"
[ "$(state failures)" = 2 ] && [ "$(state partition)" = rootfs ] && ok "12 the state: two failures, the rootfs" || bad "12 state: $(tr '\n' ' ' </tmp/.recoveryWriteFailed 2>&1)"
case "$(state error)" in ERROR:*) ok "12 the error line starts at its word: $(state error)" ;; *) bad "12 error line: $(state error)" ;; esac
cmp -s /tmp/.recoveryWriteFailed /usr/local/.recoveryWriteFailed && ok "12 the state is kept on the userfs" || bad "12 the userfs copy differs"
[ -e /tmp/.recoveryWaiting ] && [ -e /usr/local/.recoveryMode ] && [ -L /usr/local/.firmwareUpdate ] && ok "12 waiting; the boot marker and the update link stay" || bad "12 markers: $(ls -a /usr/local /tmp | tr '\n' ' ')"
[ -f /userfs/tmp/update.zip ] && ok "12 the archive stays for another attempt" || bad "12 the archive is gone"
[ "$(sum_part "${LOOP}p1")" = "$OLD_BOOT" ] && ok "12 the boot partition was not touched (the rootfs comes first)" || bad "12 the boot partition changed"
grep -q 'the system stays in its recovery system' /tmp/fwinstall.log && ok "12 the log says it stays in the recovery" || bad "12 log: $(tail -c 400 /tmp/fwinstall.log)"
grep -q 'is read from the archive\|from the archive' /tmp/fwinstall.log && ok "12 both attempts from the archive" || bad "12 not from the archive"

# 13: a boot while it waits (the userfs state only): no attempt, the page again
rm -f /tmp/.recoveryWriteFailed /tmp/.recoveryWaiting /tmp/fwinstall.log /tmp/break-stream
before=$(sum_part "${LOOP}p2")
rc=$(s90 start)
[ "$(reboots)" = 0 ] && [ -e /tmp/.recoveryWaiting ] && [ "$(state failures)" = 2 ] && ok "13 a boot while it waits: no attempt, waiting again" || bad "13 reboots $(reboots): $(tr '\n' ' ' <"$W/s90.log" | cut -c1-400)"
[ "$(sum_part "${LOOP}p2")" = "$before" ] && ! grep -q flashing /tmp/fwinstall.log && ok "13 nothing written" || bad "13 a write ran"

# 14: "Install again" on the page (S90AutoUpdate again), the card fine now: installed, the state gone
rm -f /tmp/.recoveryWaiting
rc=$(s90 again)
[ "$(reboots)" = 1 ] && root_is "$W/new.img" && [ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "14 install again: installed, reboot" || bad "14 reboots $(reboots), rc $rc: $(tr '\n' ' ' <"$W/s90.log" | cut -c1-600)"
[ ! -e /usr/local/.recoveryWriteFailed ] && [ ! -e /tmp/.recoveryWriteFailed ] && [ ! -e /usr/local/.recoveryMode ] && [ ! -e /usr/local/.firmwareUpdate ] && ok "14 the state and the markers are gone" || bad "14 left: $(ls -a /usr/local /tmp | tr '\n' ' ')"
}
case12

# 15: refused before anything is written (another board's image): as upstream - markers gone, reboot
case15() {
newdisk rpi3 || return
rm -f /tmp/.fwinstall-writing /tmp/.recoveryWriteFailed /tmp/.recoveryWaiting /tmp/fwinstall.log /tmp/break-stream
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkimage "$W/other.img" rpi4 other || { bad "15 setup"; return; }
mkzip /userfs/tmp/update.zip "$W/other.img" || { bad "15 setup: zip"; return; }
ln -sfn /userfs/tmp/update.zip /usr/local/.firmwareUpdate
rc=$(s90 start)
[ "$(reboots)" = 1 ] && ok "15 refused: the old system reboots" || bad "15 reboots $(reboots): $(tr '\n' ' ' <"$W/s90.log" | cut -c1-400)"
[ ! -e /tmp/.recoveryWriteFailed ] && [ ! -e /tmp/.recoveryWaiting ] && [ ! -e /usr/local/.firmwareUpdate ] && [ ! -e /usr/local/.recoveryMode ] && ok "15 no state, the markers gone" || bad "15 left: $(ls -a /usr/local /tmp | tr '\n' ' ')"
[ "$(sum_part "${LOOP}p1")" = "$OLD_BOOT" ] && [ "$(sum_part "${LOOP}p2")" = "$OLD_ROOT" ] && ok "15 both partitions untouched" || bad "15 a partition was written"
grep -q 'rebooting into the normal system' /tmp/fwinstall.log && ok "15 the log says so, as before" || bad "15 log: $(tail -c 300 /tmp/fwinstall.log)"
}
case15

# --- what the running system checked before the reboot (the marker beside the update link) ------------
# marker_for <zip> [KEY=value ...]: the marker occulited leaves for the archive, with lines replaced
marker_for() {
  z=$1; shift
  printf 'CHECK_FORMAT=1\nCHECK_ARCHIVE=/usr/local/tmp/%s\nCHECK_SIZE=%s\nCHECK_MTIME=1\nCHECK_SHA256=%s\nCHECK_MEMBER=new-9.9.9.img\nCHECK_MEMBER_SHA256=%s\n' \
    "$(basename "$z")" "$(stat -c%s "$z")" "$(sha256sum "$z" | cut -d' ' -f1)" "$(/usr/bin/unzip -p "$z" new-9.9.9.img.sha256 | cut -d' ' -f1)" >/usr/local/.firmwareUpdate.checked
  for kv in "$@"; do sed -i "s|^${kv%%=*}=.*|$kv|" /usr/local/.firmwareUpdate.checked; done
}

# 16: the marker fits the archive: the image is not read in full before the write, the install is the same
case16() {
newdisk rpi3 || return
rm -f /tmp/.fwinstall-writing
mkzip /userfs/tmp/update.zip "$W/new.img" || { bad "16 setup: zip"; return; }
marker_for /userfs/tmp/update.zip
rc=$(fw /userfs/tmp/update.zip)
[ "$rc" = 0 ] && ok "16 the update ran: rc 0" || { bad "16 rc $rc: $(log1)"; return; }
grep -q "OK (the archive's sha256 is the one checked before the reboot)" "$W/run.log" && ok "16 the archive is the one that was checked" || bad "16 no such line: $(log1)"
grep -q 'OK (sha256sum, streamed)' "$W/run.log" && bad "16 the image was read in full all the same" || ok "16 no pass over the whole image before the write"
root_is "$W/new.img" && ok "16 the rootfs partition is the image's" || bad "16 the rootfs partition differs from the image's"
[ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "16 the boot partition is the image's" || bad "16 the boot partition differs from the image's"
[ "$(ls /userfs/tmp/update.zip-dir | LC_ALL=C sort | tr '\n' ' ')" = "bootfs.part head.bin stream.env " ] && ok "16 the update directory holds what it always holds" || bad "16 update directory: $(ls -la /userfs/tmp/update.zip-dir | tr '\n' ' ')"
[ "$(sum_part /userfs/tmp/update.zip-dir/bootfs.part)" = "$NEW_BOOT" ] && ok "16 the kept boot partition is the image's" || bad "16 the kept boot partition differs"
grep -q 'Finished firmware update successfully' "$W/run.log" && ok "16 finished" || bad "16 not finished: $(log1)"
[ ! -e /usr/local/.firmwareUpdate.checked ] && ok "16 the marker is used up" || bad "16 the marker stayed"
}
case16

# 17: the write still compares the image with the archive's checksum. occulited's full check refuses
# an archive whose image does not match it before the reboot, so it never leaves a marker for one; a
# marker that fits such an archive all the same (a fault in that check, a hand-made marker) is taken
# as the marker says, and the write's own comparison refuses the image while it is written
case17() {
newdisk rpi3 || return
rm -f /tmp/.fwinstall-writing
mkzip /userfs/tmp/update.zip "$W/new.img" badsum || { bad "17 setup: zip"; return; }
marker_for /userfs/tmp/update.zip
rc=$(fw /userfs/tmp/update.zip)
[ "$rc" = 1 ] && ok "17 refused: rc 1" || bad "17 rc $rc: $(log1)"
grep -q "OK (the archive's sha256 is the one checked before the reboot)" "$W/run.log" && ok "17 the first pass was left out" || bad "17 $(log1)"
grep -q 'ERROR: (sha256sum of the image while it was written)' "$W/run.log" && ok "17 the write's own comparison refuses it" || bad "17 $(log1)"
}
case17

# 18: a marker that does not fit the file (the archive changed after it was checked): the full pass
case18() {
newdisk rpi3 || return
rm -f /tmp/.fwinstall-writing
OLD_BOOT=$(sum_part "${LOOP}p1"); OLD_ROOT=$(sum_part "${LOOP}p2")
mkzip /userfs/tmp/checked.zip "$W/new.img" || { bad "18 setup: zip"; return; }
marker_for /userfs/tmp/checked.zip CHECK_ARCHIVE=/usr/local/tmp/update.zip
rm -f /userfs/tmp/checked.zip
# what lies there now is another archive of the same name, whose image does not match its checksum
mkzip /userfs/tmp/update.zip "$W/new.img" badsum || { bad "18 setup: zip"; return; }
rc=$(fw /userfs/tmp/update.zip)
refused 18 'ERROR: (sha256sum of new-9.9.9.img)'
rm -f /usr/local/.firmwareUpdate.checked
}
case18

# 19: a marker for the right file with another checksum: the full pass, and the install as ever
case19() {
newdisk rpi3 || return
rm -f /tmp/.fwinstall-writing
mkzip /userfs/tmp/update.zip "$W/new.img" || { bad "19 setup: zip"; return; }
marker_for /userfs/tmp/update.zip "CHECK_SHA256=$(printf '%064d' 0)"
rc=$(fw /userfs/tmp/update.zip)
[ "$rc" = 0 ] && grep -q 'OK (sha256sum, streamed)' "$W/run.log" && ok "19 the image is read in full, the update runs" || bad "19 rc $rc: $(log1)"
root_is "$W/new.img" && [ "$(sum_part "${LOOP}p1")" = "$NEW_BOOT" ] && ok "19 both partitions are the image's" || bad "19 the partitions differ from the image's"
}
case19

# An image with a larger rootfs is not a case here: upstream's resize_rootfs rewrites the partition
# table and formats the new partition at once, and on a loop device without udev the partition's
# node is not always back in time ("/dev/loopNp2 does not exist"). The stream path calls it as
# upstream's zip branch does, before anything is read (the outer test checks the call).

echo; [ "$fails" -eq 0 ] && { echo "lite-fwinstall-stream-inner ($KIND): all checks passed"; exit 0; }
echo "lite-fwinstall-stream-inner ($KIND): $fails check(s) failed"; exit 1
