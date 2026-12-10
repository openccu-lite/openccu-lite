#!/bin/sh
#
# openccu-lite: post-build steps shared by every lite product
#
# Runs after board/post-build.sh and the upstream board's post-build.sh; each
# lite product lists it last in BR2_ROOTFS_POST_BUILD_SCRIPT.
#

# Stop on error
set -e

# /VERSION: upstream's PRODUCT/PLATFORM, VARIANT=lite, the base's firmware version and LITE=
# (D-17, D-31, D-44, task 396) - the script says why
sh "$(dirname "$0")/version-file.sh" "${TARGET_DIR}"

# The firmware's own ReGa consumers. There is no ReGaHss here, so these
# would fail on every invocation; delete them rather than leave them to
# fail silently (roadmap task 12).
rm -f "${TARGET_DIR}/bin/updateDCVars.tcl"
# triggerAlarm.tcl has callers that stay in the image (cronBackup.sh, on both of its failure
# paths), so the systemd overlay ships a shell stand-in under the same name that writes the
# alarm to the journal (D-41, task 22). Only upstream's ReGa version is deleted.
if ! grep -q "openccu-lite" "${TARGET_DIR}/bin/triggerAlarm.tcl" 2>/dev/null; then
  rm -f "${TARGET_DIR}/bin/triggerAlarm.tcl"
fi
rm -f "${TARGET_DIR}/bin/checkHmIPconsistency.tcl"
rm -f "${TARGET_DIR}/bin/checkHmIPdevices.sh"
rm -f "${TARGET_DIR}/bin/checkPortForwarding.sh"

# The addon update check moves into the system service (D-23).
rm -f "${TARGET_DIR}/bin/checkAddonUpdates.sh"
# So does the firmware update check (B-244): occulited's update check (internal/sysupdate) replaced
# upstream's checkFirmwareUpdate.sh, which asked GitHub for OpenCCU's releases and could download
# one. Nothing starts it here (no cron line, no unit, not on the helper's program list), and a
# script that talks to the internet whenever anyone runs it does not belong in the image.
rm -f "${TARGET_DIR}/bin/checkFirmwareUpdate.sh"

# hss_led leaves the image (D-63, task 95): its health check needs ReGaHss, so it could only show
# red here, and occulited's status LED controller is the LED's one writer after the boot. Its udev
# rule gave the hssled group the rpi_rf_mod LEDs; the controller writes through its root helper.
# The starts in S06InitSystem and S47InitRFHardware test for the binary and do nothing without it.
rm -f "${TARGET_DIR}/bin/hss_led"
rm -f "${TARGET_DIR}/lib/udev/rules.d/82-hss_led.rules"

# eq3configd leaves the image (task 163, the maintainer 2026-09-18: "drop eq3configd, reply to
# 43439 from occulited ... no network configuration anymore with Netfinder on openccu-lite").
# occulited answers the discovery on UDP 43439 itself, with the type eQ3-HmIP-CCU3-App-lite, and
# refuses every other opcode: an openccu-lite system's network is changed on its Network page and
# nowhere else. What the daemon's unit did besides starting it - /var/ids, /etc/config/ids on a
# first start with a radio, and crypttool.cfg - is `occulited radio run`'s now. `eq3configcmd`
# stays: occu-update-rf-hardware flashes the coprocessors with it. The `eq3cfg` user stays in
# openccu-base's user table, which the classic products share, and is unused here.
rm -f "${TARGET_DIR}/bin/eq3configd"

# ssdpd leaves the image (D-108, task 165): occulited announces the system over SSDP itself and
# serves the UPnP description at the same path, /upnp/basic_dev.cgi. The Tcl CGI behind that path
# was already dead here - lighttpd proxies everything that is not /api or /addons to occulited, so
# the URL answered with the UI page instead of XML. The `ssdp` user stays in openccu-base's user
# table, which the classic products share; nothing on this image uses it.
rm -f "${TARGET_DIR}/bin/ssdpd"
rm -rf "${TARGET_DIR}/www/upnp"

# monit is not installed (D-23), so its configuration is dead weight.
rm -f "${TARGET_DIR}/etc/monitrc"

# No internet check (D-90): the box connects to the internet only when the user asks for it.
# checkInternet reached out to google.com three ways at every network start and DHCP renewal, and
# only wrote /var/status/hasInternet, which nothing here reads. eQ3StartNetwork and dhcp.script call
# it only where it is installed.
rm -f "${TARGET_DIR}/bin/checkInternet"

# occulited owns the firewall (task 157, D-105): its rules load at boot from occu-firewall.service,
# so OpenCCU's libfirewall and what sources it leave the image. eQ3StartNetwork calls setfirewall.tcl
# only where it is installed.
rm -f "${TARGET_DIR}/bin/setfirewall.tcl" "${TARGET_DIR}/lib/libfirewall.tcl" \
	"${TARGET_DIR}/lib/libsecuritylevel.tcl" "${TARGET_DIR}/bin/enforcesecuritylevel.tcl"

# hmipserver runs HMIPServer.jar with the ESHBridge, and HMServer.jar for the virtual devices alone
# when HmIP is set to none (occulited's radio plan, task 147; OpenCCU's S62HMServer took it whenever
# no HmIP module was found).
# openccu-base is OpenCCU-Base pruned to package/openccu-base/openccu-base-paths.txt, which lists
# HMServer.jar (B-313) and neither HMServer's FreeMarker pages nor the measurement templates (tasks
# 329, 335): the overlay's four group pages, which occulited reads, are the only pages. The build
# stops when HMServer.jar is missing - hmipserver would loop with HmIP set to none - or when anything
# else shows up there again.
if [ ! -s "${TARGET_DIR}/opt/HMServer/HMServer.jar" ]; then
	echo "post-build (lite): ERROR: /opt/HMServer/HMServer.jar is missing - HmIP set to none needs it for VirtualDevices (B-313)" >&2
	exit 1
fi
if [ -e "${TARGET_DIR}/opt/HMServer/measurement" ]; then
	echo "post-build (lite): ERROR: /opt/HMServer/measurement is in the image - openccu-base is not openccu-lite-base's" >&2
	exit 1
fi
lite_pages=$(cd "${TARGET_DIR}/opt/HMServer/pages" && ls | sort | tr '\n' ' ')
if [ "${lite_pages}" != "GroupChooseDialog.ftl GroupConfigureDialog.ftl GroupEditPage.ftl GroupListPage.ftl " ]; then
	echo "post-build (lite): ERROR: /opt/HMServer/pages holds ${lite_pages}- only the overlay's four group pages belong there" >&2
	exit 1
fi

# The CA bundle ships prebuilt (D-89): the boot copies it instead of running
# update-ca-certificates, unless the user has added certificates (lite-ca-certificates).
sh "$(dirname "$0")/ca-prebuilt.sh" "${TARGET_DIR}" "${HOST_DIR:-}"

# No Node.js in the image (D-18), so the Home Assistant WebUI proxy
# cannot run.
rm -f "${TARGET_DIR}/bin/ha-proxy.js"
rm -f "${TARGET_DIR}/etc/init.d/S51ha-proxy"

# The journal is the one log (D-59, task 84). lighttpd's error log goes to syslog, which is
# journald's /dev/log here, instead of /var/log/lighttpd-error.log on the /var tmpfs; the access
# log is the lite overlay's conf.d/access_log.conf, off until the Log page switches it on.
# server.errorlog is set in upstream's lighttpd.conf itself, so it is replaced here rather than by
# a copy of that file. The build stops when the line is gone, so a rebase that moves it is noticed
# instead of shipping the file log again. (Measured on lighttpd 1.4.82: errorlog-use-syslog wins
# over a server.errorlog file anyway, but the file name would stay in the shipped config.)
LIGHTTPD_CONF="${TARGET_DIR}/etc/lighttpd/lighttpd.conf"
if grep -q '^server\.errorlog[[:space:]]*=' "${LIGHTTPD_CONF}"; then
	sed -i 's|^server\.errorlog[[:space:]]*=.*$|server.errorlog-use-syslog = "enable"|' "${LIGHTTPD_CONF}"
elif ! grep -q '^server\.errorlog-use-syslog[[:space:]]*=[[:space:]]*"enable"' "${LIGHTTPD_CONF}"; then
	echo "post-build (lite): no server.errorlog line to replace in ${LIGHTTPD_CONF}" >&2
	exit 1
fi

# task 410: lighttpd itself refuses a control character in a URL (400) before anything behind it reads the
# URL: addon pages, ingress sockets and classic RPC, not only occulited, whose net/http refuses them anyway.
# url-invalid-utf8-reject is set as well, but made no measured difference on lighttpd 1.4.85. url-path-2f-decode
# stays disabled, the gate relies on it. The line is upstream's, so it is replaced here, and the build stops
# when it is gone.
if grep -q '^server\.http-parseopts[[:space:]]*=' "${LIGHTTPD_CONF}"; then
	sed -i 's|^server\.http-parseopts[[:space:]]*=.*$|server.http-parseopts = ( "url-ctrls-reject" => "enable", "url-path-2f-decode" => "disable", "url-invalid-utf8-reject" => "enable" )|' "${LIGHTTPD_CONF}"
else
	echo "post-build (lite): no server.http-parseopts line to replace in ${LIGHTTPD_CONF}" >&2
	exit 1
fi

# buildroot's lighttpd package creates both log files at every boot through tmpfiles.d (its
# lighttpd_tmpfiles.conf has nothing else); with the logs in the journal they would only be empty
# files that look like a log.
rm -f "${TARGET_DIR}/usr/lib/tmpfiles.d/lighttpd.conf"

# lighttpd runs sandboxed as www-data (the lite lighttpd.service): its pid file goes into the
# unit's own runtime directory /run/lighttpd, the one place under /run it may write, instead of
# upstream's /var/run/lighttpd.pid, which the unit had to create for it as root. The line is
# upstream's lighttpd.conf's, so it is replaced here rather than by a copy of that file, and the
# build stops when it is gone, as for server.errorlog above. Nothing on a lite image reads the
# pid file: systemd tracks the angel, and occulited's Services page asks systemd.
if grep -q '^server\.pid-file[[:space:]]*=' "${LIGHTTPD_CONF}"; then
	sed -i 's|^server\.pid-file[[:space:]]*=.*$|server.pid-file = "/run/lighttpd/lighttpd.pid"|' "${LIGHTTPD_CONF}"
elif ! grep -q '^server\.pid-file[[:space:]]*=[[:space:]]*"/run/lighttpd/lighttpd.pid"' "${LIGHTTPD_CONF}"; then
	echo "post-build (lite): no server.pid-file line to replace in ${LIGHTTPD_CONF}" >&2
	exit 1
fi

# Slow-client and request-size limits (B-254). Upstream's lighttpd.conf keeps a 1200 s read and
# write idle and no request-size limit - values from a CCU where the ReGa's own behaviour dwarfed
# them. On lite lighttpd is a thin proxy to occulited, which answers in milliseconds and pings its
# long-lived streams every 15-30 s (the change stream, the RPC WebSocket, the log follow), so tight
# idle limits cost nothing and close the Slowloris door: a client that opens a connection and then
# sends or reads nothing is dropped in a minute, not twenty. lighttpd's own defaults (60 s read,
# 360 s write) are used, well above the 30 s ping.
#
# server.max-request-size caps the request lighttpd buffers before the backend even sees it (it is
# unset = unlimited upstream). It is a generous global backstop of 2.25 GiB - above the uploads
# other than a backup (a 2 GiB system image plus multipart overhead) so no upload route breaks and
# no addon backend under /addons/ is squeezed - while occulited enforces the tight per-endpoint
# caps (a 64 KiB JSON cap, the staged uploads' own limits). A backup is larger than this on real
# systems (3 to 5 GB): occulited's own lighttpd fragment (conf.d/occulited.conf) raises the ceiling
# for the two routes that take one to 16 GiB and streams them with minimal buffering (occulited
# B-141). The point here is only that "unlimited" is gone.
#
# These three lines are upstream's lighttpd.conf's own, so they are edited here rather than by a
# copy of the whole file, and the build stops when one is gone, as for server.errorlog above.
for lite_lighttpd_idle in max-read-idle:60 max-write-idle:360; do
	lite_opt="server.${lite_lighttpd_idle%%:*}"
	lite_val="${lite_lighttpd_idle##*:}"
	if grep -q "^${lite_opt}[[:space:]]*=" "${LIGHTTPD_CONF}"; then
		sed -i "s|^${lite_opt}[[:space:]]*=.*\$|${lite_opt} = ${lite_val}|" "${LIGHTTPD_CONF}"
	else
		echo "post-build (lite): no ${lite_opt} line to set in ${LIGHTTPD_CONF}" >&2
		exit 1
	fi
done
if grep -q '^#server\.max-request-size[[:space:]]*=' "${LIGHTTPD_CONF}"; then
	sed -i 's|^#server\.max-request-size[[:space:]]*=.*$|server.max-request-size = 2359296|' "${LIGHTTPD_CONF}"
elif ! grep -q '^server\.max-request-size[[:space:]]*=[[:space:]]*2359296' "${LIGHTTPD_CONF}"; then
	echo "post-build (lite): no #server.max-request-size line to set in ${LIGHTTPD_CONF}" >&2
	exit 1
fi

# No request body in RAM before the backend sees it. Upstream's lighttpd.conf streams a request
# body to the backend (server.stream-request-body = 1) except when the request carries no
# Content-Length: a chunked body is then buffered whole, into server.upload-dirs - /dev/shm first,
# a tmpfs of half the RAM - before any backend, session or scope has seen the request, and
# server.max-request-size (2.25 GiB above) is the only bound. An anonymous client on the LAN could
# take the RAM that way, and one such spill (a large upload on a 2 GB VM) swapped the system into
# the ground. The exception was for backends that cannot read a chunked body (the ReGa); on lite
# every backend can (occulited is Go, the addons' servers behind /addons/ read as they go), so it
# goes, and the overflow directory - what lighttpd still buffers when a backend is slower than the
# client - is one on the userfs that lighttpd's own user can write, made by lighttpd-prepare.service
# before every start: the shared /usr/local/tmp is root's (the "Permission denied" in the journal
# of that night), and /dev/shm is RAM. Both lines are upstream's lighttpd.conf's own, edited with the
# same guards as above.
if grep -q '^\$REQUEST_HEADER\["Content-Length"\] == "" { server\.stream-request-body = 0 }' "${LIGHTTPD_CONF}"; then
	sed -i '/^\$REQUEST_HEADER\["Content-Length"\] == "" { server\.stream-request-body = 0 }/d' "${LIGHTTPD_CONF}"
fi
if grep -q 'stream-request-body = 0' "${LIGHTTPD_CONF}"; then
	echo "post-build (lite): a stream-request-body = 0 line is left in ${LIGHTTPD_CONF}" >&2
	exit 1
fi

# And no body on the SD card in normal use (B-358). With upstream's streaming mode 1 lighttpd reads
# from a backend as fast as the loopback delivers and puts whatever the client has not taken yet
# beyond 64 KiB into a temp file in server.upload-dirs - and with every backend behind mod_proxy on
# the loopback that is every answer above 64 KiB: the shell's and the addons' scripts and
# stylesheets, and the Status page's 230 KiB radio health answer every ten seconds. Measured on a
# Pi 3 with three tabs open (the shell, Homematic Manager, Node-RED): 256 MB of temp files an hour
# created, written and unlinked in /usr/local/tmp/lighttpd - most are gone before the kernel writes
# them out, but each is a create and an unlink in the ext4 journal (60 % of what the journal wrote
# under that load), and what lives longer reaches the card. Four changes, which only work together:
#
# - server.stream-response-body = 2 and server.stream-request-body = 2 (minimal buffering): lighttpd
#   stops reading from the backend, or from the client, while 64 KiB wait for the other side, so a
#   slow client holds the backend's write instead of a growing temp file - a multi-GB backup
#   download over a slow line was copied to the userfs once more before - and an upload arrives only
#   as fast as the backend stores it. Global rather than per URL: over HTTP/2 the stream's window is
#   opened before the URL conditions apply, which is how a backup upload still left 45 MB in the
#   upload directory with mode 2 set on its two routes alone. occulited has no write timeout and
#   answers each request in its own goroutine, the addons' servers behind /addons/ write as their
#   sockets allow: a held write blocks nothing else.
# - Mode 2 alone still wrote 24 of 29 MB of a page load to temp files: mod_proxy asks the backend to
#   close the connection after its answer, and when the backend has closed lighttpd drains what the
#   kernel's socket buffers still hold (megabytes on the loopback) in one go, past the 64 KiB limit.
#   So the first upload directory is /run/lighttpd-buffer, a tmpfs of 16 MiB of the web server's own
#   that lighttpd.service mounts (TemporaryFileSystem=): the tail of an answer waits there, in RAM,
#   bounded - not /dev/shm or /tmp, which are half the RAM (the reason the directory went to the
#   userfs: an anonymous client could take the RAM with a body).
# - server.upload-temp-file-size = 1 MiB instead of upstream's 16 MiB. lighttpd appends to a temp
#   file until it has that size and frees it only when all of it is sent, so with 16 MiB files an
#   answer to a slow client kept 17 MB in the directory although lighttpd was never more than
#   64 KiB ahead of the client: a 56 MB backup read at 1 MB/s filled a 16 MiB tmpfs and put the
#   other 37 MB on the userfs. With 1 MiB files the same read holds 1.1 MB.
# - /usr/local/tmp/lighttpd stays as the second directory: when the tmpfs is full lighttpd goes on
#   in the next one (ENOSPC, chunk.c), so whatever does not fit in 16 MiB - many big answers at
#   once, an upload a backend cannot store as fast as it arrives over HTTP/1.1 - lands on the userfs
#   as before and never in more RAM.
for lite_lighttpd_stream in stream-request-body stream-response-body; do
	lite_opt="server.${lite_lighttpd_stream}"
	if grep -q "^${lite_opt}[[:space:]]*=[[:space:]]*1[[:space:]]*\$" "${LIGHTTPD_CONF}"; then
		sed -i "s|^${lite_opt}[[:space:]]*=.*\$|${lite_opt} = 2|" "${LIGHTTPD_CONF}"
	elif ! grep -q "^${lite_opt} = 2\$" "${LIGHTTPD_CONF}"; then
		echo "post-build (lite): no ${lite_opt} = 1 line to set to 2 in ${LIGHTTPD_CONF}" >&2
		exit 1
	fi
done
if grep -q '^server\.upload-dirs[[:space:]]*=' "${LIGHTTPD_CONF}"; then
	sed -i 's|^server\.upload-dirs[[:space:]]*=.*$|server.upload-dirs = ( "/run/lighttpd-buffer", "/usr/local/tmp/lighttpd" )|' "${LIGHTTPD_CONF}"
else
	echo "post-build (lite): no server.upload-dirs line to set in ${LIGHTTPD_CONF}" >&2
	exit 1
fi
if grep -q '^server\.upload-temp-file-size[[:space:]]*=' "${LIGHTTPD_CONF}"; then
	sed -i 's|^server\.upload-temp-file-size[[:space:]]*=.*$|server.upload-temp-file-size = 1048576|' "${LIGHTTPD_CONF}"
else
	echo "post-build (lite): no server.upload-temp-file-size line to set in ${LIGHTTPD_CONF}" >&2
	exit 1
fi

# No mod_cgi on a lite image: the addons' CGIs run through occulited (conf.d/occulited.conf proxies
# all of /addons/ to it), the lite modules.conf loads neither the module nor conf.d/cgi.conf, and
# the base overlay's cgi.conf (".cgi" to tclsh, X-Sendfile from /usr/local/tmp) would only be a
# fragment nothing includes. The recovery system keeps its own copy for its own CGIs.
rm -f "${TARGET_DIR}/etc/lighttpd/conf.d/cgi.conf"

# Files that name log files nothing writes here: lighttpd's annotated sample configuration, which
# nothing loads, and logrotate's entry for busybox syslogd - neither logrotate nor syslogd's files
# exist on a lite image.
rm -f "${TARGET_DIR}/etc/lighttpd/lighttpd.annotated.conf"
rm -f "${TARGET_DIR}/etc/logrotate.d/syslogd.conf"
rmdir "${TARGET_DIR}/etc/logrotate.d" 2>/dev/null || true

# No smartd on any lite product, and smartctl only where the product builds smartmontools, for the
# storage panel's SMART read (task 111). The script says why, and stops the build when a smartd file
# is left.
sh "$(dirname "$0")/no-smartd.sh" "${TARGET_DIR}" "${BR2_CONFIG}"

# The boot splash shows the openccu-lite logo, and so does the recovery system's (task 112). The
# script stops the build when a product with psplash names another image.
sh "$(dirname "$0")/psplash-logo.sh" "${BR2_CONFIG}"

# The two guards of the 3.89.9 rebase (task 126, pitfalls 1 and 2). package/openccu-base installs
# the real tclrega.so and /bin/ReGaHss with BR2_PACKAGE_OPENCCU_BASE_REGAHSS and the complete WebUI
# with BR2_PACKAGE_OPENCCU_BASE_WEBUI; the lite configs switch both off, and merge_config.sh drops a
# symbol it does not know without a word. Nothing would fail at build time: the real tclrega asks a
# ReGaHss that does not run, and every addon settings page would refuse every session. So the build
# stops here when /lib/tclrega.so is not package/occulited's shim (it names the session directory)
# or when ReGaHss, its init script or a WebUI tree is in the image. Of the WebUI, /www/config and
# /www/webui hold exactly the files addons read on a CCU (task 331), checked below.
#
# /www/rega goes as a whole (task 179, the maintainer, 2026-09-19): its one file, OpenCCU-Base's
# licenseinfo.htm (upstream builds it without the WebUI too, #4183), is eQ-3's CCU3 list of 2018 and
# names packages this image does not ship. lite's licence information is the SBOM,
# /usr/share/openccu-lite/sbom.cdx.json.gz (post-build-sbom.sh), which occulited's /licenses shows.
LITE_TCLREGA="${TARGET_DIR}/lib/tclrega.so"
if [ ! -f "${LITE_TCLREGA}" ] || ! grep -q "/var/run/occulite/sessions" "${LITE_TCLREGA}"; then
	echo "post-build (lite): ERROR: /lib/tclrega.so is missing or not package/occulited's shim" >&2
	exit 1
fi
for lite_rega in bin/ReGaHss etc/init.d/S70ReGaHss www/api www/ise www/pda; do
	if [ -e "${TARGET_DIR}/${lite_rega}" ] || [ -L "${TARGET_DIR}/${lite_rega}" ]; then
		echo "post-build (lite): ERROR: /${lite_rega} is in the image - ReGaHss or the WebUI came back" >&2
		exit 1
	fi
done
# The WebUI's files that addons read on a CCU, at the CCU's paths (task 331, package/openccu-base),
# and nothing else of the WebUI under /www/config and /www/webui.
sh "$(dirname "$0")/webui-files-guard.sh" "${TARGET_DIR}"
# No homebrew device (OpenCCU-Base#414) in /firmware, among the pictures or in DEVDB.tcl: they come
# as an addon (task 521; openccu-base-paths.txt prunes them, this catches what the prune misses).
sh "$(dirname "$0")/hb-devices-guard.sh" "${TARGET_DIR}"
rm -f "${TARGET_DIR}/www/rega/licenseinfo.htm"
rmdir "${TARGET_DIR}/www/rega" 2>/dev/null || true
if [ -e "${TARGET_DIR}/www/rega" ]; then
	lite_rega_extra=$(cd "${TARGET_DIR}/www/rega" && find . -mindepth 1 | head -n 5)
	echo "post-build (lite): ERROR: /www/rega is in the image, with: ${lite_rega_extra}" >&2
	exit 1
fi

# And the guard: no shipped configuration names a log file outside its documented exceptions.
"$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lite-log-guard.sh" "${TARGET_DIR}"

# And the out-of-tree kernel modules (the radio drivers under /lib/modules/<kernel>/updates) must be
# signed with the key of the kernel beside them: the kernel enforces signatures, and a kernel tree
# rebuilt from scratch has a new key that the module packages do not follow by themselves - an image
# built so boots without its radio (1.0.0-dev.21). Rebuild those packages after a kernel dirclean.
"$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lite-module-sig-guard.sh" "${TARGET_DIR}"

# And the Pi kernel maps USB buffers directly (task 333): B-91's dwc_otg patch copies received bytes
# below the DMA mapping layer, which a kernel with CONFIG_DMA_BOUNCE_UNALIGNED_KMALLOC would undo
# with stale bounce-buffer data. A kernel bump that brings the option back stops here.
"$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lite-kernel-dma-guard.sh" "${BUILD_DIR}"

# And the lite kernel fragments hold in the kernel that was built: an option of kernel/6.18/lite.config
# or lite-systemd.config that Kconfig dropped (a dependency missing) or that another fragment turned
# off stops here - the systemd basics, the confinement namespaces, the cgroup controllers including
# the io controller occulited's write accounting reads.
"$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lite-kernel-fragment-guard.sh" "${BUILD_DIR}"

# And the recovery that the image carries has its kernel as kernel/6.18/lite-recovery.config says:
# what lite.config turns off for the image (SCTP, XFS) does not come back with the recovery kernel,
# whose config lists upstream's fragments.
"$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lite-recovery-kernel-guard.sh" "${BUILD_DIR}" "${BR2_CONFIG}"

# And the binaries carry what the build flags promise: PIE, RELRO (full for lighttpd and its
# modules, busybox, chronyd, sshd, systemd, the tclrega shim), a non-executable stack, the stack
# protector and FORTIFY; occulited a static executable. A package rebuilt without them - a bump, a
# copied recipe, a warm tree that was never reconfigured after lite-hardening.mk changed - fails
# the build here rather than shipping.
"$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lite-hardening-guard.sh" "${TARGET_DIR}"

# And occulited is the pinned commit (its version, occulited task 16): a warm tree that kept the
# binary of an earlier pin stops here.
lite_top="$(cd "$(dirname "$0")/../../.." && pwd)"
"${lite_top}/scripts/lite-occulited-version-guard.sh" "${TARGET_DIR}" \
	"${lite_top}/buildroot-external/package/occulited/occulited.mk"

# And the boot partition's U-Boot script is this commit's boot.cmd (task 325): host-uboot-tools
# makes images/boot.scr in its build step, which a warm tree does not rerun for a changed boot.cmd
# (the first dev.39 images kept rootdelay). The top-level Makefile rebuilds the package when they
# differ; a build started past it (make -C build-<product>) stops here instead of shipping the old
# script. Products without a boot script (the ova) pass.
"${lite_top}/scripts/lite-bootscr-check.sh" --guard "${BASE_DIR}"
