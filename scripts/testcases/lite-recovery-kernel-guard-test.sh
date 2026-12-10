#!/bin/sh
# openccu-lite: the recovery kernels turn off what the image kernels turn off.
#   - kernel/6.18/lite-recovery.config turns off every option lite.config turns off ("is not set"
#     lines, the same set), and sets nothing else on;
#   - the recovery configs of the lite products (each config with the lite post-build and the
#     recovery on) list lite-recovery.config among their kernel fragments, last;
#   - lite-recovery-kernel-guard.sh against made-up build dirs: a product without the recovery
#     passes; the current recovery dir (named by the config hash as recovery-system.mk names it)
#     with XFS off passes, with XFS as a module fails and names it; a stale dir of another hash
#     beside it is not checked; no current dir, or a current dir without a kernel .config, fails;
#   - the lite post-build runs the guard.
#
# Usage: sh scripts/testcases/lite-recovery-kernel-guard-test.sh    (from the fork's checkout)
set -u
HERE=$(cd "$(dirname "$0")/../.." && pwd)
G="$HERE/scripts/lite-recovery-kernel-guard.sh"
K="$HERE/buildroot-external/kernel/6.18"
EXT="$HERE/buildroot-external/package/recovery-system/external"
[ -f "$G" ] || { echo "lite-recovery-kernel-guard.sh not found at $G"; exit 2; }
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }
off() { sed -n 's/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1/p' "$1" | sort; }

# the fragment
[ -f "$K/lite-recovery.config" ] && ok "lite-recovery.config exists" || bad "no kernel/6.18/lite-recovery.config"
[ "$(off "$K/lite.config")" = "$(off "$K/lite-recovery.config")" ] \
	&& ok "lite-recovery.config turns off what lite.config turns off: $(off "$K/lite.config" | tr '\n' ' ')" \
	|| bad "the options turned off differ: lite.config [$(off "$K/lite.config" | tr '\n' ' ')], lite-recovery.config [$(off "$K/lite-recovery.config" | tr '\n' ' ')]"
for o in CONFIG_IP_SCTP CONFIG_XFS_FS; do
	off "$K/lite-recovery.config" | grep -qx "$o" && ok "lite-recovery.config turns off $o" || bad "lite-recovery.config does not turn off $o"
done
grep -Eq '^CONFIG_' "$K/lite-recovery.config" && bad "lite-recovery.config sets an option on (only lite.config's off-switches belong there)" || ok "lite-recovery.config sets nothing on"

# the lite products' recovery configs
products=0
for cfg in "$HERE"/buildroot-external/configs/*.config; do
	grep -q 'board/lite/post-build\.sh' "$cfg" || continue
	grep -q '^BR2_PACKAGE_RECOVERY_SYSTEM=y$' "$cfg" || continue
	products=$((products + 1))
	p=$(basename "$cfg" .config)
	r=$(sed -n 's/^BR2_PACKAGE_RECOVERY_SYSTEM_CONFIG_FRAGMENT_FILE="\(.*\)"$/\1/p' "$cfg")
	[ -f "$EXT/configs/$r" ] || { bad "$p: its recovery config $r not found"; continue; }
	frags=$(sed -n 's/^BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES="\(.*\)"$/\1/p' "$EXT/configs/$r")
	last=""
	for f in $frags; do last=$f; done
	case "$last" in
		*/kernel/6.18/lite-recovery.config) ok "$p: $r ends its kernel fragments with lite-recovery.config" ;;
		*) bad "$p: $r does not end its kernel fragments with lite-recovery.config (last: ${last:-none})" ;;
	esac
done
[ "$products" -ge 3 ] && ok "$products lite products with the recovery checked" || bad "only $products lite products with the recovery found (expected rpi3, rpi4, ova at least)"

# the guard on made-up build dirs (the real recovery_rpi4.config, so the hash is the real one)
hash=$(cat "$EXT/Buildroot.config" "$EXT/configs/recovery_rpi4.config" | sha256sum | cut -c 1-16)
printf '%s\n' 'BR2_PACKAGE_RECOVERY_SYSTEM=y' 'BR2_PACKAGE_RECOVERY_SYSTEM_CONFIG_FRAGMENT_FILE="recovery_rpi4.config"' >"$T/br.config"
printf '%s\n' '# BR2_PACKAGE_RECOVERY_SYSTEM is not set' >"$T/br-none.config"
rec() { # <build dir> <hash> <kernel .config lines…>: a recovery build dir with a kernel config
	d="$1/recovery-system-1.24.1-1.3.0-2026.11-$2/output"; shift 2
	mkdir -p "$d/build/linux-custom"
	echo 'BR2_LINUX_KERNEL=y' >"$d/.config"
	printf '%s\n' "$@" >"$d/build/linux-custom/.config"
}
run() { out=$(sh "$G" "$@" 2>&1); rc=$?; }

mkdir -p "$T/none"
run "$T/none" "$T/br-none.config"
[ "$rc" = 0 ] && ok "a product without the recovery passes" || bad "no recovery: rc $rc: $out"

rec "$T/good" "$hash" CONFIG_EXT4_FS=y '# CONFIG_IP_SCTP is not set' '# CONFIG_XFS_FS is not set'
rec "$T/good" 0123456789abcdef CONFIG_XFS_FS=m CONFIG_IP_SCTP=m
run "$T/good" "$T/br.config"
[ "$rc" = 0 ] && ok "the current recovery with SCTP and XFS off passes (a stale dir with them on is not checked)" || bad "the good recovery: rc $rc: $out"

rec "$T/xfs" "$hash" '# CONFIG_IP_SCTP is not set' CONFIG_XFS_FS=m
run "$T/xfs" "$T/br.config"
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q 'CONFIG_XFS_FS on, which lite-recovery.config turns off' \
	&& ok "a recovery kernel with XFS as a module fails and names it" || bad "XFS on: rc $rc: $out"

rec "$T/stale" 0123456789abcdef '# CONFIG_IP_SCTP is not set' '# CONFIG_XFS_FS is not set'
run "$T/stale" "$T/br.config"
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q '0 recovery build directories' \
	&& ok "no recovery dir of the current config fails" || bad "no current dir: rc $rc: $out"

mkdir -p "$T/nokernel/recovery-system-1.24.1-1.3.0-2026.11-$hash/output/build/linux-headers-custom"
echo 'BR2_LINUX_KERNEL=y' >"$T/nokernel/recovery-system-1.24.1-1.3.0-2026.11-$hash/output/.config"
run "$T/nokernel" "$T/br.config"
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q 'no kernel .config' \
	&& ok "a current recovery without a kernel .config fails" || bad "no kernel config: rc $rc: $out"

grep -v '^[[:space:]]*#' "$HERE/buildroot-external/board/lite/post-build.sh" | grep -q 'lite-recovery-kernel-guard\.sh' \
	&& ok "the lite post-build runs the guard" || bad "the lite post-build does not run lite-recovery-kernel-guard.sh"

[ "$fails" = 0 ] && echo "all ok" || echo "$fails failed"
[ "$fails" = 0 ]
