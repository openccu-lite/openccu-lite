#!/bin/sh
# openccu-lite (task 537): the fixtures of the QEMU backup/restore round trip
# (scripts/lite-qemu-restore-fixtures.py) - written the same, byte for byte, on every run; the addon
# package has its update_script at the root and no .nobackup; the CCU3 backup's inner archive holds
# the radio files and the ReGa database, without occulited's state or a LITE= line (or occulited
# would take it for an openccu-lite backup); the expectation's sums are the files'; --sbk assembles
# the .sbk as createBackup.sh does and refuses what is no crypttool signature. And the two scripts
# that use them parse.
#
# Usage: sh scripts/testcases/lite-qemu-restore-fixtures-test.sh    (from the fork's checkout)
set -u
HERE=$(cd "$(dirname "$0")/../.." && pwd)
F="$HERE/scripts/lite-qemu-restore-fixtures.py"
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

python3 "$F" "$T/a" && python3 "$F" "$T/b" || { echo "the fixtures could not be written"; exit 1; }
for f in addon.tar.gz ccu3-usr_local.tar.gz ccu3-firmware_version ccu3-expect.json; do
  cmp -s "$T/a/$f" "$T/b/$f" && ok "$f is the same on every run" || bad "$f differs between two runs"
done
tar tzf "$T/a/addon.tar.gz" >"$T/addon.list" || bad "addon.tar.gz is no tar.gz"
grep -qx update_script "$T/addon.list" && ok "the addon has its update_script at the root" || bad "no update_script: $(cat "$T/addon.list")"
grep -q nobackup "$T/addon.list" && bad "the addon carries a .nobackup" || ok "and no .nobackup"
tar tzf "$T/a/ccu3-usr_local.tar.gz" >"$T/ccu3.list" || bad "ccu3-usr_local.tar.gz is no tar.gz"
for p in ids rfd.conf hmip_address.conf homematic.regadom; do
  grep -qx "usr/local/etc/config/$p" "$T/ccu3.list" && ok "the CCU3 backup holds $p" || bad "the CCU3 backup lacks $p"
done
grep -q occulite "$T/ccu3.list" && bad "the CCU3 backup holds occulited's state" || ok "and no occulited state"
grep -q '^LITE=' "$T/a/ccu3-firmware_version" && bad "its firmware_version has a LITE= line" || ok "and no LITE= line"
grep -q '^VERSION=3\.' "$T/a/ccu3-firmware_version" && ok "a 3.x version (restoreBackup.sh takes 2.x and 3.x)" || bad "no VERSION=3.x"
tar xzOf "$T/a/ccu3-usr_local.tar.gz" usr/local/etc/config/homematic.regadom | grep -q 'encoding="iso-8859-1"' \
  && ok "the regadom declares ISO-8859-1, as ReGa writes it" || bad "the regadom's declaration"
python3 - "$T/a" <<'PY' && ok "the expectation's sums are the files'" || bad "the expectation's sums"
import hashlib, json, sys, tarfile
d = sys.argv[1]
want = json.load(open(d + "/ccu3-expect.json"))["radio"]
with tarfile.open(d + "/ccu3-usr_local.tar.gz") as tf:
    for f, s in want.items():
        assert hashlib.sha256(tf.extractfile("usr/local/etc/config/" + f).read()).hexdigest() == s, f
PY

python3 "$F" --sbk "$T/a" 0123456789ABCDEF0123456789abcdef && ok "--sbk with a signature" || bad "--sbk refused a signature"
[ "$(tar tf "$T/a/ccu3.sbk" | tr '\n' ' ')" = "signature key_index firmware_version usr_local.tar.gz " ] \
  && ok "the .sbk holds signature, key_index, firmware_version, usr_local.tar.gz" || bad "the .sbk: $(tar tf "$T/a/ccu3.sbk" | tr '\n' ' ')"
[ "$(tar xOf "$T/a/ccu3.sbk" signature)" = 0123456789ABCDEF0123456789abcdef ] && ok "the signature as crypttool printed it" || bad "the signature: $(tar xOf "$T/a/ccu3.sbk" signature)"
[ "$(tar xOf "$T/a/ccu3.sbk" key_index)" = 0 ] && ok "key_index 0 (the factory key)" || bad "key_index"
tar xOf "$T/a/ccu3.sbk" usr_local.tar.gz | cmp -s - "$T/a/ccu3-usr_local.tar.gz" && ok "usr_local.tar.gz unchanged in it" || bad "usr_local.tar.gz changed"
for s in "" nothex xyz0123456789abcdef0123456789abc 0123456789abcdef; do
  python3 "$F" --sbk "$T/b" "$s" 2>/dev/null && bad "--sbk took '$s'" || ok "--sbk refuses '$s'"
done

for s in lite-qemu-test.sh lite-qemu-restore-test.sh; do
  bash -n "$HERE/scripts/$s" && ok "$s parses" || bad "$s does not parse"
done
grep -q 'LITE_QEMU_RESTORE_FROM' "$HERE/scripts/lite-qemu-test.sh" && ok "lite-qemu-test.sh has the round trip" || bad "lite-qemu-test.sh lacks LITE_QEMU_RESTORE_FROM"

[ "$fails" = 0 ] && echo "all ok" || echo "$fails failed"
[ "$fails" = 0 ]
