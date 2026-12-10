<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/openccu-lite-dark@2x.png">
    <img src="docs/images/openccu-lite-light@2x.png" alt="openccu-lite" width="428">
  </picture>
</h1>

[![stable release](https://img.shields.io/github/v/release/openccu-lite/openccu-lite?label=stable)](https://github.com/openccu-lite/openccu-lite/releases/latest)
[![beta](https://openccu-lite.github.io/openccu-lite/beta.svg)](https://github.com/openccu-lite/openccu-lite/releases)
[![upstream versions](https://img.shields.io/endpoint?url=https://openccu-lite.github.io/openccu-lite/badge.json)](https://openccu-lite.github.io/openccu-lite/en.html)
[![severe CVEs](https://img.shields.io/endpoint?url=https://openccu-lite.github.io/openccu-lite/cve-badge.json)](https://openccu-lite.github.io/openccu-lite/cve-en.html)
[![security advisories](https://img.shields.io/endpoint?url=https://openccu-lite.github.io/openccu-lite/advisory-badge.json)](https://github.com/openccu-lite/openccu-lite/security/advisories)

[:globe_with_meridians: Website](https://openccu-lite.github.io/#en) · [:de: Deutsches README](README.md)

openccu-lite is a firmware for Homematic central units, a fork of the [OpenCCU project](https://github.com/OpenCCU/OpenCCU).
It brings the radio stack of [OpenCCU-Base](https://github.com/OpenCCU/OpenCCU-Base) (rfd, hs485d, multimacd and the HMIPServer) and a
[newly developed interface](docs/walkthrough/README.md) (a German walkthrough) for managing the system. Everything
else comes as an addon: what pairs and manages the devices, programs and system variables, integrations and tools.
Home Assistant, ioBroker, Node-RED and other software can be connected to the central unit.

openccu-lite has no ReGaHSS, and with it no old CCU WebUI and no Homematic scripts. **Programs (*If … Then … Else*)
and system variables come with the addon [Logic](https://github.com/openccu-lite/lite-addon-logic)**, which also imports
them from a CCU; it is still in beta for now. System internals such as the init system, the logging and the radio module
detection have been redesigned from the ground up.

**Contents:** [Focus](#focus) · [Installation](#installation) ·
[Switching from (Open)CCU to openccu-lite](#switching-from-openccu-to-openccu-lite) · [Updates](#updates) ·
[Addons: only what is needed](#addons-only-what-is-needed) · [Documentation](#documentation) ·
[Bugs and help](#bugs-and-help) · [Credits](#credits) · [License](#license) · [Disclaimer](#disclaimer)

## Focus

- **Stable.** Fewer parts means less that can fail and less to maintain. A high coverage by automated tests, also on
  real hardware, safeguards every release.
- **Secure.** Addons and system services run isolated from each other with restricted rights, and every service gets
  only the rights it needs. Security follows a [threat model](docs/threat-model.md), and a daily
  [CVE report](https://openccu-lite.github.io/openccu-lite/cve-en.html) shows which known vulnerabilities affect the
  released versions. Vulnerabilities found are published as
  [security advisories](https://github.com/openccu-lite/openccu-lite/security/advisories) with mitigations. Details:
  [Security](docs/security.md).
- **Private.** No telemetry. In the [local key mode](docs/lokaler-schluesselmodus.md) a central unit can run without an
  internet connection and without depending on eQ-3's key server; other outgoing connections (update checks) happen
  only with the user's consent. Details: [Privacy](docs/privacy.md).
- **Flexible.** Which radio module serves which interface can be chosen freely. That allows special
  setups, for example separate radio modules for BidCos-RF and HmIP-RF, or an HmIP-only mode without BidCos. The
  walkthrough shows [examples](docs/walkthrough/README.md#beispiele-für-funk-konfigurationen) (German).
- **Minimal.** openccu-lite ships only what the central unit fundamentally needs. Everything else comes as an addon, and
  only what you actually want to use. That keeps the image small, makes updates faster and lowers the maintenance
  effort.
- **Fast.** Boot time, update time and the start sequence have been optimised on purpose: the services are systemd
  units with explicit dependencies instead of rigid start scripts. What does not depend on each other starts in
  parallel, and when a service hangs, that is detected and reported instead of holding up the start. Details:
  [Start, update and recovery](docs/boot.en.md).
- **Free.** How you put your system together and which software runs on it is up to you. For pairing, control, the
  connection to other systems and automation on the system there are several alternatives each, which can also be
  used side by side; your own integrations use documented APIs with tokens and pushed events. openccu-lite is free
  software, except for eQ-3's components under their license (HMSL).
  Contributions and pull requests are welcome.
- **Transparent.** The system shows what it does instead of deciding quietly: firmware updates for HmIP devices are
  deployed only when you want them. Uploads, updates, reboots and restores show their progress and the time left. The
  Status page gathers the warnings with the way to fix them, the service messages (which can be
  [suppressed](docs/service-messages.md)), the load and the state of the
  components, and a log viewer shows the journal live, across earlier boots as well. Details:
  [walkthrough](docs/walkthrough/README.md) (German).
- **Modern.** A newly developed web interface instead of the old CCU WebUI: fast, usable on a phone too, with a
  light and a dark design, in German and English. Updates come straight from the interface if wanted, with a choice
  of channel. Backups run automatically if wanted, to network targets as well, can be encrypted, and old ones are
  pruned by a rule. Users have graded rights, login works with a passkey or through your own identity provider (OIDC)
  as well, and the system gets certificates by ACME if wanted (e.g. Let's Encrypt or a CA of your own).

## Installation

The releases are at [github.com/openccu-lite/openccu-lite/releases](https://github.com/openccu-lite/openccu-lite/releases).
Which hardware has proven itself and what speaks against a VM: [recommendations](docs/recommendations.de.md#hardware) (German).

- **Raspberry Pi 3/4:** unpack the release's `.zip` and write the `.img` inside it to the SD card.
- **Virtual machine:** import the `.ova` (Proxmox, VMware, VirtualBox and so on). The image boots with a BIOS, which
  is what the `.ova` sets up, and with UEFI; for UEFI, switch Secure Boot off (the boot loader is not signed). An
  existing VM can be switched to UEFI once it runs a version that supports it: an update brings the UEFI boot
  loader along. On Proxmox, `qm importovf` leaves the disk at the image's own size, with almost no room for data:
  grow it before the first start, e.g. `qm resize <vmid> sata0 8G` (the data partition takes the new space at the
  next start), or let the script below set the VM up, which does it. The image brings the QEMU guest agent: switch on
  the VM's *QEMU Guest Agent* option (Proxmox: *Options*; then stop the VM and start it again) and the host can shut
  the system down cleanly, show its IP address and take consistent backups. *System → Hardware* shows the
  hypervisor and whether the agent runs.
- **Proxmox by script:** as root on the Proxmox VE host, a script creates the VM in one step (`--help` lists the
  options; `--bios ovmf` creates it with UEFI instead of SeaBIOS):
  `bash -c "$(wget -qLO - https://raw.githubusercontent.com/openccu-lite/openccu-lite/main/scripts/install-proxmox.sh)"`

## Switching from (Open)CCU to openccu-lite

Step by step with screenshots, with Logic and the connected software (in German):
[Umstieg von einer CCU3 oder OpenCCU auf openccu-lite](docs/umstieg.md). The recommended way is an update over the
existing system.
Read first: [recommendations for the switch](docs/recommendations.de.md#umstieg-von-ccu3-oder-openccu) (German), above
all on the copy and the radio module.

- **Update:** in the WebUI under *Settings → Control panel → CCU maintenance → Perform software update*, upload
  `openccu-lite-<product>-<version>.zip`; on an original CCU3, the `-ccu3.tgz`.
- **Comes along:** pairings, keys, addons, names, rooms and functions. Programs and system variables are taken over by
  the addon [Logic](https://github.com/openccu-lite/lite-addon-logic).
- **Dropped:** Homematic scripts and addons that need the ReGa, such as CUxD.
- **Back up first:** a backup is a must; for a quick way back, also take a snapshot of the VM or a copy of the SD card
  ([how](docs/switching.md#a-copy-of-the-whole-system-first)).
- **New hardware:** install fresh and import the old system's backup.

Everything else, including the way back: [Switching from and to OpenCCU](docs/switching.md).

## Updates

Not every system needs every update: install major versions (a new HMIPServer), minor and patch versions only when
needed ([recommendations](docs/recommendations.de.md#updates), German).

### How to update

On the web interface's *Updates* page: *Check now*, *Download and stage*, *Reboot and install*. Before the reboot the
file is checked in full (checksums, the right hardware); what the recovery system would refuse is refused while the
system still runs. Over SSH the same works with `occulited update check` and `occulited update install`, which also
writes a backup to the configured backup targets first
([commands and options](https://github.com/openccu-lite/occulited/blob/master/docs/config.md)). What happens step by
step: [Start, update and recovery](docs/boot.en.md#the-update). Without a click and
without the console, from Ansible or with Renovate for example, it goes through the HTTP API:
[Updating from a pipeline](docs/update-pipeline.md).

Which versions are offered is configurable: **stable** (finished releases only, the default), **beta** (beta and
release candidate versions as well) or **dev** (everything, development builds too).

### What is planned

- **Every new HMIPServer from eQ-3 brings a new release** of openccu-lite, so that new HmIP devices and eQ-3's fixes
  arrive quickly. A new HMIPServer always raises the major version.
- **The interface processes rfd, hs485d and multimacd** come from an
  [own fork of OpenCCU-Base](https://github.com/openccu-lite/OpenCCU-Base). It is meant to stay as close to OpenCCU as
  possible; a [comparison](https://openccu-lite.github.io/OpenCCU-Base/) shows which of OpenCCU's changes are already in.
- **The radio module drivers from piVCCU** (such as `generic_raw_uart` and `hb_rf_eth`) come from an
  [own fork](https://github.com/openccu-lite/piVCCU). It is meant to stay as close as possible to
  [Alexander Reinert's original](https://github.com/alexreinert/piVCCU).
- **From Buildroot 2027.02 on, openccu-lite is based on Buildroot's LTS versions.** They get security updates for
  longer; in between the system stays on a maintained base, and their point releases can be taken over with little
  effort.
- Whether the components are current (Buildroot, kernel, firmware, Java, HMIPServer, OpenCCU-Base) is shown by an
  [overview](https://openccu-lite.github.io/openccu-lite/en.html) renewed every day.

## Addons: only what is needed

The firmware itself stays small on purpose. Whatever is needed beyond that can be installed as an addon from the
built-in addon catalogue with one click.

### Pairing and managing devices: a free choice

What the devices are paired and configured with, and what manages the direct links, is a free choice. The following
programs **can** be installed as addons on openccu-lite, and are then integrated into its web interface, **but they do
not have to be**: they run just as well on another computer.

- [Homematic Manager](https://github.com/hobbyquaker/homematic-manager) - managing devices and direct links; also as an
  application for Windows, macOS and Linux
- [OpenCCU-Loom](https://github.com/SukramJ/openccu-loom) - managing devices and direct links, Home Assistant, MQTT,
  Matter, MCP server, an alarm system and much more

### Automation

There are several ways to automate, side by side. Which one fits is everyone's own choice, several at once too:

- **If-then programs:** [Logic](https://github.com/openccu-lite/lite-addon-logic) (addon, beta), conditions and activities
  picked from drop-down lists as on the CCU; imports a CCU's existing programs and system variables
- **Flows in Node-RED:** [RedMatic](https://github.com/rdmtc/RedMatic) (addon)
- **External software:** Home Assistant with [Homematic(IP) Local](https://github.com/SukramJ/homematicip_local) and
  [OpenCCU-Loom](https://github.com/SukramJ/openccu-loom), ioBroker with [ioBroker.hm-rpc](https://github.com/ioBroker/ioBroker.hm-rpc),
  Node-RED with [node-red-contrib-ccu](https://github.com/rdmtc/node-red-contrib-ccu#openccu-lite), …

### More addons

- [hm2mqtt.js](https://github.com/hobbyquaker/hm2mqtt.js) - MQTT connection, Home Assistant auto discovery, follows the
  [mqtt-smarthome](https://github.com/mqtt-smarthome/mqtt-smarthome) spec 2.0
- [ccu-addon-mui](https://github.com/firsttris/ccu-addon-mui) - managing devices and direct links, a modern user
  interface with charts
- [ccu-addon-battery](https://github.com/hobbyquaker/ccu-addon-battery) - detecting battery changes, battery statistics
- [ccu-addon-longpressdim](https://github.com/homematic-community/ccu-addon-longpressdim) - dimming with a long key press across
  interface boundaries
- [ccu-addon-mosquitto](https://github.com/homematic-community/ccu-addon-mosquitto) - MQTT broker

### openccu-lite only

These addons cannot be installed on a CCU3 or on OpenCCU.

- [lite-addon-alarm](https://github.com/openccu-lite/lite-addon-alarm) - an alarm system: areas, perimeter and full
  protection, entry and exit delays, sirens and lights with a time limit, alarm memory and alarm log (pre-release)
- [lite-addon-forwarder](https://github.com/openccu-lite/lite-addon-forwarder) - forwarding events and system data to
  InfluxDB, Prometheus, Elasticsearch, SQL databases, syslog, Loki, webhooks and more
- [lite-addon-homebrew](https://github.com/openccu-lite/lite-addon-homebrew) - homebrew devices (`HB-*`, AskSin++):
  device descriptions, pictures and device database from OpenCCU-Base, replaces JP-HB-Devices
- [lite-addon-nut](https://github.com/openccu-lite/lite-addon-nut) - a NUT client: shuts the system down in time when the
  UPS reports a power failure
- [lite-addon-shell](https://github.com/openccu-lite/lite-addon-shell) - a root shell and the system's files in the
  browser, through the system's own SSH server with a sign-in per session
- [lite-addon-snmp](https://github.com/openccu-lite/lite-addon-snmp) - an SNMP agent with data from the Homematic devices
  and interfaces, traps
- [lite-addon-sync](https://github.com/openccu-lite/lite-addon-sync) - cloud accounts (OneDrive, Google Drive, Dropbox, S3,
  WebDAV) as encrypted backup targets, plus copying a folder of the system to an account or an SSH server
- [lite-addon-tailscale](https://github.com/openccu-lite/lite-addon-tailscale) - remote access to the system over a
  Tailscale network, also with your own Headscale
- [lite-addon-tools](https://github.com/openccu-lite/lite-addon-tools) - debugging and admin tools for the command line
  (SSH): tcpdump, nmap, strace, htop, mtr, socat, tmux, nano and more
- [lite-addon-wireguard](https://github.com/openccu-lite/lite-addon-wireguard) - remote access to the system over a
  WireGuard VPN

More addons are in the catalogue. How addons work on openccu-lite, and how an existing CCU addon can be adapted, is
described in [Addons](docs/addons.md).

## Documentation

**Getting started**
- [Switching from a CCU3 or OpenCCU, step by step](docs/umstieg.md): with screenshots, with Logic, RedMatic, ioBroker,
  Home Assistant and Node-RED (German)
- [Walkthrough of the web interface](docs/walkthrough/README.md): every page with a picture (German)
- [Switching from and to OpenCCU](docs/switching.md)
- [Logic: programs and system variables](https://github.com/openccu-lite/lite-addon-logic/blob/main/docs/en/guide.md),
  with a chapter for coming from a CCU (beta)
- [ioBroker: moving from a CCU to openccu-lite](docs/iobroker.md): hm-rpc's openccu-lite mode, keeping the objects
- [Recommendations](docs/recommendations.de.md) (German)
- [What differs from OpenCCU](docs/aenderungen.md) (German)
- [Radio modules and multimacd: every option](docs/radio.en.md)

**Operation**
- [Local key mode for HmIP](docs/lokaler-schluesselmodus.md): offline-capable, radio module swaps without eQ-3's key
  server (German)
- [Certificates](docs/tls-acme.md) (your own or automatically via ACME)
- [Suppressing service messages](docs/service-messages.md): permanently or until they are gone, and what applications
  see then
- [Start, update and recovery](docs/boot.en.md): the system start, editing units, the recovery system, the course of
  an update
- [Updating from a pipeline](docs/update-pipeline.md): API token, shell script, Ansible playbook, Renovate
- [occulite-backup](https://github.com/openccu-lite/occulite-backup): download the backups of one or more systems from
  cron or a timer

**Security and privacy**
- [Security](docs/security.md) and [threat model](docs/threat-model.md)
- [Privacy](docs/privacy.md): what the system sends to the outside

**For addon developers and own programs**
- [Addons on openccu-lite](docs/addons.md)
- [Porting kit: from ReGa to openccu-lite](docs/porting-from-rega.md)
- [ccu-addon-kit](https://github.com/hobbyquaker/ccu-addon-kit): settings page, service control and Go building blocks
  for addons
- [occulite-client](https://github.com/openccu-lite/occulite-client): the client for openccu-lite's APIs (npm)
- [occulited](https://github.com/openccu-lite/occulited): the system service; its
  [documentation](https://github.com/openccu-lite/occulited/tree/master/docs) describes the metadata, system and auth
  APIs, `occulited.json`, the addon manifest and the catalogue

## Bugs and help

Bugs and wishes, for the firmware and for occulited alike: this repository's
[issue tracker](https://github.com/openccu-lite/openccu-lite/issues) ([SUPPORT.md](SUPPORT.md)); security problems as
described in [SECURITY.md](SECURITY.md). OpenCCU's tracker and forum section are for OpenCCU, please do not report
openccu-lite's problems there.

## Credits

openccu-lite stands on the work of others. Thanks to:

- **[Jens Maus](https://github.com/jens-maus)** for his work on [OpenCCU](https://github.com/OpenCCU/OpenCCU).
- **[Alexander Reinert](https://github.com/alexreinert)** for his drivers from
  [piVCCU](https://github.com/alexreinert/piVCCU).
- **[Mathias Dzionsko](https://github.com/mdzio)** for the Go module
  [go-hmccu](https://github.com/mdzio/go-hmccu).
- **Michael Gernoth** for [hmcfgusb](https://git.zerfleddert.de/cgi-bin/gitweb.cgi/hmcfgusb), which updates the firmware
  of the HM-CFG-USB.

## License

Apache-2.0 for everything written here; the `occu` components keep eQ-3's terms.

## Disclaimer

openccu-lite is provided WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, including but not limited to the warranty of
fitness for its intended or a particular purpose and of non-infringement. IN NO EVENT shall the authors or copyright
holders be liable for any damage or other claim, whether arising from the performance of a contract, a tort or
otherwise in connection with the software or any other use of the software.
