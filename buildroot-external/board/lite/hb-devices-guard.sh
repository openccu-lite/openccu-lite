#!/bin/sh
# openccu-lite: no homebrew device in the image (task 521). OpenCCU-Base#414 brings the homebrew
# (HB-) devices into the firmware: their descriptions under src/devicetypes/rftypes, their pictures
# and their WebUI device descriptions, which package/openccu-base would install as /firmware/rftypes,
# /www/config/img/devices and keys of /www/config/devdescr/DEVDB.tcl. openccu-lite takes them as an
# addon (lite-addon-homebrew), so openccu-base-paths.txt prunes the hb-*/hb_* files right after the
# extract; this guard stops the build when one reaches the image all the same - an upstream rename
# that the exclusions no longer match shows up as a red build, not as devices in the image.
#
# The wired homebrew devices (HBW-, hs485d's descriptions in /firmware/hs485types) come with the
# same addon (task 592), so the guard catches hbw-*/hbw_* names as well, should OpenCCU-Base ever
# add them.
#
# It stops on a file or link named hb-*, hb_*, hbw-* or hbw_* (any case) under /firmware or
# /www/config/img/devices, and on an HB-/HBW- device type or such a picture named in DEVDB.tcl.
#
# Usage: hb-devices-guard.sh TARGET_DIR    (board/lite/post-build.sh)
set -eu
target=${1:?usage: hb-devices-guard.sh TARGET_DIR}
lite_hb=$(
	for d in firmware www/config/img/devices; do
		[ -d "${target}/${d}" ] && (cd "${target}" && find "${d}" \( -type f -o -type l \) \( -iname 'hb[-_]*' -o -iname 'hbw[-_]*' \))
	done | head -n 5
)
if [ -n "${lite_hb}" ]; then
	echo "hb-devices-guard: ERROR: the image holds homebrew device files (OpenCCU-Base#414; they come as an addon): ${lite_hb}" >&2
	exit 1
fi
lite_devdb="${target}/www/config/devdescr/DEVDB.tcl"
if [ -f "${lite_devdb}" ]; then
	lite_hb=$(grep -Eio '(^|[^A-Za-z0-9_.-])hbw?[-_][A-Za-z0-9_.-]*' "${lite_devdb}" | head -n 5 | tr '\n' ' ' || :)
	if [ -n "${lite_hb}" ]; then
		echo "hb-devices-guard: ERROR: /www/config/devdescr/DEVDB.tcl names homebrew devices (OpenCCU-Base#414; they come as an addon): ${lite_hb}" >&2
		exit 1
	fi
fi
