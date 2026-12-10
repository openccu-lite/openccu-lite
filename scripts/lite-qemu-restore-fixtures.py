#!/usr/bin/env python3
"""openccu-lite (task 537): the synthetic fixtures of the QEMU backup/restore round trip.

  lite-qemu-restore-fixtures.py <outdir>            writes the files below into <outdir>
  lite-qemu-restore-fixtures.py --sbk <outdir> <signature>
                                                    assembles <outdir>/ccu3.sbk from them

Nothing here comes from a real system: every name, address and serial is made up for the test.

- addon.tar.gz: a CCU addon package (update_script at its root) for the id `litebackup`. Its
  update_script puts a small program into /usr/local/addons/litebackup and its rc.d script into
  /usr/local/etc/config/rc.d; `start` runs a sleeper the test can find (`sleep 100537`), `info`
  names it, `uninstall` removes it. It carries no `.nobackup`, so a backup takes it along.
- ccu3-usr_local.tar.gz, ccu3-firmware_version: the inner archive and the version file of a CCU3
  backup (`.sbk`): rfd's address file (ids), rfd.conf, hmipserver's address file
  (hmip_address.conf) and a ReGa database (homematic.regadom) with two devices, three channels, the
  rooms Wohnzimmer and Büro and the function Heizung - the shape occulited's ReGa import reads. No
  occulited state, no LITE= line: occulited classifies the file as a CCU backup.
- ccu3-expect.json: what the device import must leave on the system - the radio files' sha256 (and
  rfd.conf's text: the system adapts its local module section to the hardware, so that file is
  compared outside that section) and the names, rooms and functions the metadata store must hold
  afterwards.

The `.sbk` itself needs the signature of usr_local.tar.gz under the factory key (`crypttool -s -t 0`,
what restoreBackup.sh compares): the test computes it in the guest, which has crypttool, and hands
it to --sbk, which writes the tar the way createBackup.sh does (signature, key_index,
firmware_version, usr_local.tar.gz).
"""

import gzip
import hashlib
import io
import json
import os
import sys
import tarfile

MTIME = 1764547200  # 2025-12-01, fixed: the archives are byte-identical on every run

ADDON_ID = "litebackup"

UPDATE_SCRIPT = """#!/bin/sh
# the litebackup test addon (openccu-lite task 537): installs and exits
A=/usr/local/addons/litebackup
mkdir -p $A /usr/local/etc/config/rc.d || exit 1
cp -f addon/run.sh addon/data.txt addon/VERSION $A/ || exit 1
chmod 0755 $A/run.sh
cp -f rc.d/litebackup /usr/local/etc/config/rc.d/litebackup || exit 1
chmod 0755 /usr/local/etc/config/rc.d/litebackup
exit 0
"""

RC_SCRIPT = """#!/bin/sh
# the litebackup test addon (openccu-lite task 537)
A=/usr/local/addons/litebackup
case "$1" in
  start) $A/run.sh </dev/null >/dev/null 2>&1 & echo started ;;
  stop) for p in $(pgrep -f "sleep 100537"); do kill $p; done; echo stopped ;;
  restart) $0 stop; $0 start ;;
  info)
    echo "Info: <b>litebackup</b> - the backup and restore test addon"
    echo "Name: litebackup"
    echo "Version: $(cat $A/VERSION)"
    echo "Operations: uninstall restart"
    ;;
  uninstall) $0 stop; rm -rf $A; rm -f /usr/local/etc/config/rc.d/litebackup ;;
esac
exit 0
"""

RUN_SH = """#!/bin/sh
exec sleep 100537
"""

ADDON_DATA = "litebackup data: kept by the backup, compared after the restore\n"

IDS = "BidCoS-Address=16712345\nSerialNumber=SYN0000537\n"

RFD_CONF = """# rfd.conf of the synthetic CCU3 backup (openccu-lite task 537): the local module and a LAN gateway nobody answers
Listen Port = 2001
Log Destination = Syslog
Log Identifier = rfd
Log Level = 1
Persist Keys = 1
PFMD = 1
Device Description Dir = /firmware/rftypes
Device Files Dir = /etc/config/rfd
Key File = /etc/config/keys
Address File = /etc/config/ids
Firmware Dir = /firmware
Replacemap File = /firmware/rftypes/replaceMap/rfReplaceMap.xml

[Interface 0]
Type = CCU2
ComPortFile = /dev/mmd_bidcos
AccessFile = /dev/null
ResetFile = /sys/class/gpio/gpio18/value

[Interface 1]
Type = HMLGW2
Serial Number = SYN0000540
Encryption Key = 00000000000000000000000000000000
IP Address = 10.0.2.202
"""

HMIP_ADDRESS = "Adapter.1.Address=3014F5AC94000000005370AC\n"

# ReGa's own shape, ISO-8859-1; names with umlauts as entities, as ReGa writes them
REGADOM = """<?xml version="1.0" encoding="iso-8859-1" ?>
<dom>
<interfacemap><count>2</count>
<oid>1035</oid><ifc><obj><id>1035</id><name>BidCos-RF</name><type>458753</type></obj><ifc-url>xmlrpc_bin://127.0.0.1:32001</ifc-url></ifc>
<oid>1036</oid><ifc><obj><id>1036</id><name>HmIP-RF</name><type>458753</type></obj></ifc>
</interfacemap>
<devicemap><count>2</count>
<oid>1555</oid><device><obj><id>1555</id><name>Thermostat Wohnzimmer</name><type>17</type><metadata><count>1</count><property>DEVDESC</property><value>[ADDRESS:&quot;SYN9000001&quot;,CHILDREN:{&quot;SYN9000001:1&quot;,&quot;SYN9000001:2&quot;},INTERFACE:&quot;SYN0000537&quot;,TYPE:&quot;HM-CC-TC&quot;]</value></metadata></obj></device>
<oid>1403</oid><device><obj><id>1403</id><name>Dimmer B&#252;ro</name><type>17</type><metadata><count>1</count><property>DEVDESC</property><value>[ADDRESS:&quot;0001D0000005B7&quot;,CHILDREN:{&quot;0001D0000005B7:3&quot;},INTERFACE:&quot;3014F5AC94&quot;]</value></metadata></obj></device>
</devicemap>
<channelmap><count>3</count>
<oid>1575</oid><channel><obj><id>1575</id><name>Wohnzimmer Klima</name><type>33</type><metadata><count>1</count><property>DEVDESC</property><value>[ADDRESS:&quot;SYN9000001:1&quot;,PARENT:&quot;SYN9000001&quot;,TYPE:&quot;WEATHER&quot;]</value></metadata></obj></channel>
<oid>1578</oid><channel><obj><id>1578</id><name>Wohnzimmer Heizung</name><type>33</type><metadata><count>1</count><property>DEVDESC</property><value>[ADDRESS:&quot;SYN9000001:2&quot;,PARENT:&quot;SYN9000001&quot;,TYPE:&quot;CLIMATECONTROL_REGULATOR&quot;]</value></metadata></obj></channel>
<oid>1410</oid><channel><obj><id>1410</id><name>B&#252;ro Licht</name><type>33</type><metadata><count>1</count><property>DEVDESC</property><value>[ADDRESS:&quot;0001D0000005B7:3&quot;,PARENT:&quot;0001D0000005B7&quot;]</value></metadata></obj></channel>
</channelmap>
<hssdpmap><count>3</count>
<oid>1576</oid><dp><obj><id>1576</id><name>BidCos-RF.SYN9000001:1.TEMPERATURE</name><type>393281</type></obj></dp>
<oid>1579</oid><dp><obj><id>1579</id><name>BidCos-RF.SYN9000001:2.SETPOINT</name><type>393281</type></obj></dp>
<oid>1411</oid><dp><obj><id>1411</id><name>HmIP-RF.0001D0000005B7:3.LEVEL</name><type>393281</type></obj></dp>
</hssdpmap>
<enummap><count>5</count>
<oid>101</oid><enum><obj><id>101</id><name>Rooms</name><type>3</type></obj><entype>1</entype><enel><count>2</count><oid>1019</oid><ot>3</ot><oid>1021</oid><ot>3</ot></enel></enum>
<oid>102</oid><enum><obj><id>102</id><name>Functions</name><type>3</type></obj><entype>1</entype><enel><count>1</count><oid>1301</oid><ot>3</ot></enel></enum>
<oid>1019</oid><enum><obj><id>1019</id><name>Wohnzimmer</name><type>3</type></obj><entype>2</entype><enel><count>2</count><oid>1575</oid><ot>33</ot><oid>1578</oid><ot>33</ot></enel></enum>
<oid>1021</oid><enum><obj><id>1021</id><name>B&#252;ro</name><type>3</type></obj><entype>2</entype><enel><count>1</count><oid>1410</oid><ot>33</ot></enel></enum>
<oid>1301</oid><enum><obj><id>1301</id><name>Heizung</name><type>3</type></obj><entype>2</entype><enel><count>1</count><oid>1578</oid><ot>33</ot></enel></enum>
</enummap>
</dom>
"""

FIRMWARE_VERSION = "VERSION=3.83.6\nPRODUCT=ccu3-ccu3\nPLATFORM=ccu3\n"

# the radio files the device import writes (relative to /usr/local/etc/config)
RADIO_FILES = {"ids": IDS, "rfd.conf": RFD_CONF, "hmip_address.conf": HMIP_ADDRESS}

# what the metadata store holds after the import: BidCos-RF is the interface the backup brings
# (its address), so its device and channels come with their names and memberships; HmIP-RF brings
# neither devices nor an identity here and stays foreign (left out)
EXPECT_OBJECTS = {
    "BidCos-RF.SYN9000001": {"name": "Thermostat Wohnzimmer", "enums": []},
    "BidCos-RF.SYN9000001:1": {"name": "Wohnzimmer Klima", "enums": ["room/wohnzimmer"]},
    "BidCos-RF.SYN9000001:2": {"name": "Wohnzimmer Heizung", "enums": ["function/heizung", "room/wohnzimmer"]},
}
EXPECT_ABSENT = ["HmIP-RF.0001D0000005B7:3"]
EXPECT_ENUMS = {"room": ["wohnzimmer"], "function": ["heizung"]}


def add(tf, name, data, mode=0o644):
    if isinstance(data, str):
        data = data.encode("iso-8859-1" if name.endswith(".regadom") else "utf-8")
    ti = tarfile.TarInfo(name)
    ti.size, ti.mode, ti.mtime = len(data), mode, MTIME
    ti.uid = ti.gid = 0
    ti.uname = ti.gname = "root"
    tf.addfile(ti, io.BytesIO(data))


def add_dir(tf, name):
    ti = tarfile.TarInfo(name)
    ti.type, ti.mode, ti.mtime = tarfile.DIRTYPE, 0o755, MTIME
    ti.uid = ti.gid = 0
    ti.uname = ti.gname = "root"
    tf.addfile(ti)


def targz(path, members):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as tf:
        for m in members:
            if m[1] is None:
                add_dir(tf, m[0])
            else:
                add(tf, *m)
    with open(path, "wb") as f:
        # mtime 0 and no file name in the gzip header: the same bytes every run
        with gzip.GzipFile(fileobj=f, mode="wb", mtime=0, filename="") as gz:
            gz.write(buf.getvalue())


def write_fixtures(out):
    os.makedirs(out, exist_ok=True)
    targz(os.path.join(out, "addon.tar.gz"), [
        ("update_script", UPDATE_SCRIPT, 0o755),
        ("addon", None),
        ("addon/run.sh", RUN_SH, 0o755),
        ("addon/data.txt", ADDON_DATA),
        ("addon/VERSION", "1.0.537\n"),
        ("rc.d", None),
        ("rc.d/" + ADDON_ID, RC_SCRIPT, 0o755),
    ])
    cfg = "usr/local/etc/config/"
    targz(os.path.join(out, "ccu3-usr_local.tar.gz"), [
        ("usr/local/", None),
        ("usr/local/etc/", None),
        (cfg, None),
        (cfg + "ids", IDS),
        (cfg + "rfd.conf", RFD_CONF),
        (cfg + "hmip_address.conf", HMIP_ADDRESS),
        (cfg + "homematic.regadom", REGADOM, 0o640),
        (cfg + "rfd/", None),
    ])
    with open(os.path.join(out, "ccu3-firmware_version"), "w") as f:
        f.write(FIRMWARE_VERSION)
    expect = {
        "radio": {k: hashlib.sha256(v.encode()).hexdigest() for k, v in RADIO_FILES.items()},
        # rfd.conf itself: the system adapts its local module section to the hardware at every
        # start (upstream's S61rfd) and adds the loopback line (D-29); the rest must stay
        "rfd_conf": RFD_CONF,
        "objects": EXPECT_OBJECTS,
        "absent": EXPECT_ABSENT,
        "enums": EXPECT_ENUMS,
        "addon": {"id": ADDON_ID, "data_sha256": hashlib.sha256(ADDON_DATA.encode()).hexdigest()},
    }
    with open(os.path.join(out, "ccu3-expect.json"), "w") as f:
        json.dump(expect, f, indent=1, sort_keys=True)
        f.write("\n")


def write_sbk(out, signature):
    # kept as crypttool printed it: restoreBackup.sh compares the strings as they are
    signature = signature.strip()
    if len(signature) != 32 or any(c not in "0123456789abcdefABCDEF" for c in signature):
        sys.exit(f"lite-qemu-restore-fixtures: '{signature}' is not crypttool's signature (32 hex digits)")
    inner = open(os.path.join(out, "ccu3-usr_local.tar.gz"), "rb").read()
    fw = open(os.path.join(out, "ccu3-firmware_version"), "rb").read()
    with tarfile.open(os.path.join(out, "ccu3.sbk"), "w", format=tarfile.GNU_FORMAT) as tf:
        add(tf, "signature", signature + "\n")
        add(tf, "key_index", "0\n")
        add(tf, "firmware_version", fw)
        add(tf, "usr_local.tar.gz", inner)


def main(argv):
    if len(argv) == 2 and not argv[1].startswith("-"):
        write_fixtures(argv[1])
    elif len(argv) == 4 and argv[1] == "--sbk":
        write_sbk(argv[2], argv[3])
    else:
        sys.exit(__doc__.split("\n\n")[1])


if __name__ == "__main__":
    main(sys.argv)
