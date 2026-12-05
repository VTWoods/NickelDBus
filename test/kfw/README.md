# NickelDBus `kfw` Integration & D-Bus RPC Tests

This directory contains POSIX `sh` integration tests using [`wolffshots/kfw`](https://github.com/wolffshots/kfw) to verify NickelDBus on Kobo OS 6.0 (Qt 6.5.2).

## Prerequisites

1. Build `Kobo.tgz` (containing `imageformats/libndb.so` with embedded `qndb` and D-Bus policy Qt Resources) using `kobuild:nickel-qt6` and `make clean all strip kobo`.
2. Have a synced `kfw` checkout with an indexed 6.0 firmware (`kfw sync` run manually; never schedule `kfw sync` on cron).

## Scripts

- **`dbus-rpc-test.sh`** — Runs against a live `kfw vm` to verify first-boot self-provisioning (D-Bus system policy, `/usr/bin/qndb`, `/mnt/onboard/.adds/nickeldbus` version file), `org.freedesktop.DBus.NameHasOwner`, and live `qndb` RPCs (`ndbVersion`, `ndbFirmwareVersion`, `ndbCurrentView`, `ndbNickelWidgets`, `ndbSignalConnected`, `mwcToast`, `ndbNickelClassDetails`, `ndbWifiKeepalive`, `imgSizeForType`).
- **`integration-test.sh`** — Full standalone 6.0 qualification suite (`kfw check -qt 6`, `kfw test -fw 6.0.279225`, `kfw vm` boot with `FAT=1`, live `dbus-rpc-test.sh`, plain reboot persistence, and clean uninstall verifying zero stray files or symlinks).
- **`coinstall-test.sh`** — Installs NickelDBus alongside NickelMenu on 6.0 (`FAT=1`), verifies simultaneous loading with zero `.failsafe` rollbacks, live `qndb` RPCs, and independent uninstall of both mods.

## Usage

```sh
# Standalone integration suite (from NickelDBus repo root)
KFW=/path/to/kfw/kfw FAT=1 sh test/kfw/integration-test.sh Kobo.tgz

# Co-installation with NickelMenu
KFW=/path/to/kfw/kfw FAT=1 sh test/kfw/coinstall-test.sh Kobo.tgz /path/to/NickelMenu/Kobo.tgz
```
