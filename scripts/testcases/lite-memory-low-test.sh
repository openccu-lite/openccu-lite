#!/bin/sh
# openccu-lite (occulited task 212): MemoryLow= on a unit in system.slice protects it only as far
# as system.slice itself carries protection (cgroup v2's effective low), so the slice's MemoryLow=
# must be at least the sum of its units'. This test adds the units' values from the lite overlay's
# drop-ins and compares them with the slice's.
#
# Usage: sh scripts/testcases/lite-memory-low-test.sh    (from the fork's checkout)
set -u
HERE=$(cd "$(dirname "$0")/../.." && pwd)
U="$HERE/buildroot-external/overlay/lite/usr/lib/systemd/system"
[ -d "$U" ] || { echo "the lite overlay's units not found under $HERE"; exit 2; }
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails+1)); }

# a size as systemd writes it (K, M, G; plain bytes) in MiB; anything else (a percentage) is refused
mib() {
	case "$1" in
	*[0-9]K) echo $(( ${1%K} / 1024 )) ;;
	*[0-9]M) echo "${1%M}" ;;
	*[0-9]G) echo $(( ${1%G} * 1024 )) ;;
	*[!0-9]*|'') echo x ;;
	*) echo $(( $1 / 1048576 )) ;;
	esac
}

slice=$(sed -n 's/^MemoryLow=//p' "$U"/system.slice.d/*.conf 2>/dev/null | tail -1)
[ -n "$slice" ] && ok "system.slice carries MemoryLow=$slice" || bad "system.slice has no MemoryLow="
sum=0
for f in "$U"/*.service.d/*.conf "$U"/*.service; do
	[ -f "$f" ] || continue
	v=$(sed -n 's/^MemoryLow=//p' "$f" | tail -1)
	[ -n "$v" ] || continue
	m=$(mib "$v")
	if [ "$m" = x ]; then bad "$f: MemoryLow=$v is not a size"; continue; fi
	sum=$((sum + m))
	ok "$(basename "$(dirname "$f")")/$(basename "$f"): MemoryLow=$v"
done
for unit in occulited lighttpd; do
	grep -qs '^MemoryLow=' "$U/$unit.service.d/"*.conf && ok "$unit.service is protected" || bad "$unit.service has no MemoryLow="
done
s=$(mib "${slice:-0}")
if [ "$s" = x ] || [ "$s" -lt "$sum" ]; then bad "system.slice's MemoryLow=$slice is below its units' sum, ${sum}M"; else ok "system.slice ${s}M >= the units' ${sum}M"; fi

[ "$fails" -eq 0 ] && { echo "lite-memory-low-test: all ok"; exit 0; }
echo "lite-memory-low-test: $fails failed"; exit 1
