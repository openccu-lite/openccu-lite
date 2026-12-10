#!/bin/sh
# openccu-lite: the recovery's kernel has what kernel/6.18/lite-recovery.config says.
#
# The recovery system is a nested Buildroot build (package/recovery-system) whose kernel takes the
# fragments of its own config (package/recovery-system/external/configs/recovery_<board>.config).
# Its build directory is named by a hash of that config and the recovery's Buildroot.config (as
# recovery-system.mk computes RECOVERY_SYSTEM_CONFIG_HASH), so a warm tree can hold the directories
# of earlier configs beside the current one; only the current one is checked. The check itself is
# scripts/lite-kernel-fragment-guard.sh on the nested build directory, with lite-recovery.config.
#
# Usage: scripts/lite-recovery-kernel-guard.sh <build dir> <buildroot .config>
#        (the lite post-build passes $BUILD_DIR and $BR2_CONFIG)
# A product without the recovery (BR2_PACKAGE_RECOVERY_SYSTEM not y) passes. One with it but
# without a current recovery build directory, or with a recovery that has no kernel .config, fails.
set -u

BUILD=${1:?usage: lite-recovery-kernel-guard.sh <build dir> <buildroot .config>}
CONFIG=${2:?usage: lite-recovery-kernel-guard.sh <build dir> <buildroot .config>}
top=$(cd "$(dirname "$0")/.." && pwd)
EXT="$top/buildroot-external/package/recovery-system/external"
FRAG="$top/buildroot-external/kernel/6.18/lite-recovery.config"
me=lite-recovery-kernel-guard

[ -d "$BUILD" ] || { echo "$me: $BUILD is not a directory" >&2; exit 2; }
[ -f "$CONFIG" ] || { echo "$me: $CONFIG not found" >&2; exit 2; }
grep -q '^BR2_PACKAGE_RECOVERY_SYSTEM=y$' "$CONFIG" || exit 0

cfg=$(sed -n 's/^BR2_PACKAGE_RECOVERY_SYSTEM_CONFIG_FRAGMENT_FILE="\(.*\)"$/\1/p' "$CONFIG")
[ -n "$cfg" ] || { echo "$me: ERROR: the recovery is on, but $CONFIG names no BR2_PACKAGE_RECOVERY_SYSTEM_CONFIG_FRAGMENT_FILE" >&2; exit 1; }
[ -f "$EXT/configs/$cfg" ] || { echo "$me: ERROR: the recovery config $EXT/configs/$cfg not found" >&2; exit 1; }
hash=$(cat "$EXT/Buildroot.config" "$EXT/configs/$cfg" | sha256sum | cut -c 1-16)

n=0
dir=""
for d in "$BUILD"/recovery-system-*-"$hash"; do
	[ -d "$d" ] || continue
	n=$((n + 1))
	dir=$d
done
if [ "$n" != 1 ]; then
	echo "$me: ERROR: $n recovery build directories for $cfg (recovery-system-*-$hash) under $BUILD, want 1" >&2
	exit 1
fi

BR2_CONFIG="$dir/output/.config" "$top/scripts/lite-kernel-fragment-guard.sh" "$dir/output/build" "$FRAG"
