# NickelDBus Qt 6 (Kobo OS 6.0) On-Device Integration Test Plan

This document defines the on-device integration test plan for **NickelDBus on Kobo OS 6.0 (Qt 6.5.2)**.

Local checks (`test/kfw/integration-test.sh` and `test/kfw/coinstall-test.sh`) already validate static ELF/Qt 6 metadata (`kfw test`), `libnickel` symbol presence (`kfw check -qt 6`), clean emulator boot, failsafe disarm, first-boot self-provisioning (D-Bus system policy, `/usr/bin/qndb`, `/mnt/onboard/.adds/nickeldbus` version file), basic `qndb` RPCs, reboot persistence, clean uninstall via `uninstall_flag`, and co-installation with NickelMenu.

However, **local emulator tests are insufficient** to qualify a release on real hardware because they do not exercise:
- Interactive Qt 6 dialog rendering, custom widgets, and touch/keyboard input on a real e-ink display — including `ConfirmationDialog` presets, flexible dialogs, `NDBProgressBar` (`ConfirmationDialog::addWidget`), and the **high-risk `TypeLineEdit` dialog** (`ConfirmationDialogFactory::showTextEditDialog`, 256-byte `calloc(1, 256)` placement construction of `N3ConfirmationTextEditField`, `TouchLineEdit`, `TouchCheckBox("showPassword")`, on-screen keyboard, and `commitRequested()`).
- Live view transitions and reading signals: `ndbViewChanged(QString)` (`QStackedWidget::currentChanged` + 10 ms `QTimer` + `N3Dialog::content()` unwrapping) and `rvPageChanged(int)` (`ReadingView::pageChanged(int)`) while turning real book pages.
- Real filesystem sync and content import (`N3FSSyncManager::sync(QList<QString> const&)` Qt 6 container ABI and `fssGotNumFilesToProcess`/`fssParseProgress`/`fssFinished` signals, plus `pfmRescanBooks`/`pfmRescanBooksFull` and `pfmDoneProcessing`).
- Runtime C++ ABI, vtable, and overload assumptions in NickelMenu-backed D-Bus methods (`bwmOpenBrowser` 4-argument 6.0 overload with CSS injection, `ns*` vtable-patched `Settings` subclasses).
- Real hardware subsystems: USB mass storage gadget mode (`PlugManager::gadgetMode()` guard in `NDB_DBUS_USB_ASSERT`, `pfmAboutToConnect`, zero open handles on `/mnt/onboard`), Wi-Fi radio & `WirelessManager` signals, `WifiWatchdog::aboutToKillWifi(PermissionRequest*)` keepalive, and power management (`pwrSleep`/`pwrReboot`/`pwrShutdown`).

---

## Verification Modes

Each test case is explicitly tagged with one of the following modes, prioritizing **Telnet automation and screenshots** wherever possible:

| Tag | Meaning |
|---|---|
| **Automated (Telnet)** | Triggered and verified entirely over Telnet via `tools/kobo-shell` (`qndb`, `dbus-send`, filesystem state, `logread`, `Kobo eReader.conf`, etc.). |
| **Automated (Telnet + Screenshot)** | Setup, D-Bus calls, UI taps (`tools/kobo-touch`), log/state verification, and visual verification using Kobo's built-in `FeatureSettings.Screenshots` capture (`tools/kobo-power -s`), all driven over Telnet using the calibrated `.env`. |
| **Semi-Automated (Telnet + Manual UI/HW)** | Setup and log/filesystem/screenshot verification use Telnet, but a physical interaction or hardware observation is required (e.g., tapping `NickelMenu → Telnet` after a reboot, typing on the on-screen keyboard, waking from sleep). |
| **Manual** | Cannot be verified automatically via Telnet (e.g., physical USB mass storage host mount, early boot power-off failsafe interrupt). |

---

## Agent Execution Protocol

If an autonomous agent is executing this plan end-to-end, follow these rules:

1. **Always pass `--json`** to `./tools/kobo-shell`, `./tools/kobo-power`, `./tools/kobo-touch`, and `./tools/kobo-calibrate --detect` so outputs are machine-readable and errors fail fast.
2. **Always invoke `qndb` with `LC_ALL=C.UTF-8`:** Prefix remote `qndb` invocations with `LC_ALL=C.UTF-8 qndb ...` so Qt 6's `QTextStream` / UTF-8 codec works consistently over BusyBox Telnet.
3. **Keep NickelMenu's `/mnt/onboard/.adds/nm/00_telnet` intact:** NickelDBus has no UI menu of its own, so this plan runs with NickelMenu co-installed to provide the **NickelMenu → Telnet** launcher after every reboot. Never remove `libnm.so` or `00_telnet` during the run.
4. **Check `.env` before starting:** Run `./tools/kobo-calibrate --detect --json`. If `env_exists` is `false`, **pause and ask the user** to run `./tools/kobo-calibrate --host <ip>` interactively (physical corner taps require a human). Do not proceed until `.env` exists and `FS-03` passes.
5. **Never tap blindly — screenshot, locate, tap, verify:** Capture a PNG (`./tools/kobo-power -s ./shots/<name>.png --json`), read the image to determine the target button's pixel `(x, y)`, then invoke `./tools/kobo-touch <x> <y> --json`.
6. **Capture toasts in the same shell command:** Nickel toasts (`mwcToast`) expire quickly (use `3000` ms for screenshot tests, or chain the call and screenshot in a single command):
   ```sh
   ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcToast 3000 'Title' 'Subtitle'" --json && sleep 0.4 && ./tools/kobo-power -s ./shots/<toast>.png --json
   ```
7. **Signal waiting pattern over Telnet:** Because `tools/kobo-shell` runs commands synchronously, whenever a signal is triggered by a separate tap or command, start `qndb -s <signal> -t <ms>` in the background inside the same or preceding shell command redirecting to `/tmp/ndb_sig.out`, trigger the UI/RPC event, then read `/tmp/ndb_sig.out`:
   ```sh
   ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -s dlgConfirmResult -t 15000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
   ```
   When a single `qndb` command both triggers and waits for a signal, combine them directly: `LC_ALL=C.UTF-8 qndb -m <method> [args] -s <signal> -t <ms>`.
8. **Present every screenshot to the user after each test case:** Immediately after completing each test case that captures one or more screenshots, display/present each captured PNG (`./shots/<file>.png`) to the user along with the Test ID, PASS/FAIL verdict, and a brief note on what was observed — do not batch screenshots until the end of the run.
9. **Confirm before advancing to the next phase:** At the end of every phase (Phase 0 through Phase 5), summarize the phase's PASS/FAIL results and explicitly ask the user whether to proceed to the next phase before starting it.
10. **Pause cleanly after reboots and on `Manual`/`Semi-Automated` steps:** Because `xinetd` Telnet is launched from NickelMenu, after any reboot ask the user to tap **NickelMenu → Telnet**, then run `./tools/kobo-shell --wait 60 --json`. Similarly, pause for physical steps (`FS-05` early power-off, `CORE-05` USB host mount, `HW-03` sleep/shutdown wake).
11. **Health-check after every test:** Confirm Nickel is still alive and still owns the D-Bus service (`./tools/kobo-shell "pidof nickel && dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" --json`; note that BusyBox `ps | grep nickel` returns empty on Kobo 6.0). Always pass **single-line** (`;`-separated) shell commands to `./tools/kobo-shell`, as multi-line scripts can break Telnet marker framing. If Nickel crashes or any Phase 0 gate fails, **stop immediately**, dump `./tools/kobo-shell "logread | tail -n 100"`, and report.
12. **Per-phase & post-run cleanup:** After **each phase** (and especially **before** running `SYNC-01`/`SYNC-02`), remove temporary `/mnt/onboard/screen_*.png` files (`./tools/kobo-shell "rm -f /mnt/onboard/screen_*.png" --json`) so Nickel does not import them into **My Books**. After `HW-04` (which must run last since it uninstalls NickelDBus), follow the **Post-Run Device Cleanup & Restore** section at the end of Phase 6.
13. **Track progress in `.test-runs/progress.md`:** Record PASS/FAIL/SKIPPED status, screenshot paths, and the current resume point in `.test-runs/progress.md` (git-ignored) after each test case so multi-session runs can resume cleanly.

---

## Telnet Test Harness Primitives

The Telnet helper tools live in the **[KoboAgentTools](https://github.com/VTWoods/KoboAgentTools)** submodule at `tools/`. Initialize it before running the plan if you did not clone with `--recurse-submodules`:

```sh
git submodule update --init tools
```

It provides four pure-stdlib Python 3 Telnet helpers (compatible with Python 3.13+/3.14+) that share calibration values stored in `.env` (git-ignored) at the repository root:

- `tools/kobo-shell` — runs remote shell commands, binary-safe `--push` / `--pull` (via `openssl base64` / BusyBox `base64`), and `--wait <secs>` over Kobo 6.0's `xinetd` Telnet server (default port `23`).
- `tools/kobo-calibrate` — interactive calibration wizard that connects over Telnet, detects `/dev/input/event*` nodes, records three corner taps (top-left, top-right, bottom-right), infers MT protocol (`A`/`B` via `ABS_MT_SLOT` + `SYN_MT_REPORT` — Kobo 6.0's `cyttsp5_mt` uses Protocol `A`) and axis orientation (`SWAP_XY`, `INVERT_X`, `INVERT_Y`), and saves `KOBO_HOST`, `KOBO_PORT`, and all touch/power settings to `.env`.
- `tools/kobo-power` — injects a `KEY_POWER` press/release over Telnet using `PWR_DEV` from `.env`; pass `-s <out.png>` / `--screenshot <out.png>` to wait for a newly created `/mnt/onboard/screen_*.png` to finish flushing its PNG `IEND` trailer, pull it, and validate CRC32s before writing `OUT_PNG`.
- `tools/kobo-touch` — injects a calibrated touchscreen tap (`./tools/kobo-touch <x> <y>`) using screenshot pixel coordinates mapped via `.env` (supports `--raw` for rotated screens and `--dry-run`).

### One-Time Setup (Required Before Starting)

Complete these steps **once** before starting Phase 0. All subsequent test cases rely on NickelMenu's `Telnet` item, NickelDBus `Kobo.tgz` installed, `Screenshots=true`, and `.env` being populated and verified.

1. **Install NickelMenu (for Telnet) and NickelDBus `Kobo.tgz` over USB** (also back up untouched stock `Kobo eReader.conf` to `./backups/Kobo eReader.conf.bak` before editing it):
   - If NickelMenu is not already installed on the Kobo, install a Kobo 6.0 NickelMenu `Kobo.tgz` first, reboot, and reconnect over USB.
   - Connect the Kobo via USB, tap **Connect**, and:
     - Copy NickelDBus `Kobo.tgz` → `.kobo/Kobo.tgz`
     - Ensure `.adds/nm/00_telnet` exists using Kobo OS 6.0's built-in `xinetd` + `in.telnetd` (`/etc/xinetd.d/telnet` is already enabled on port `23`; Kobo 6.0 removed BusyBox `tcpsvd`):
       ```text
       menu_item :main :Telnet :cmd_spawn :quiet:/usr/bin/pkill -x xinetd || true; exec /usr/sbin/xinetd -dontfork
         chain_success :dbg_toast :Started Telnet server on port 23.
       ```
     - Copy `.kobo/Kobo/Kobo eReader.conf` to `./backups/Kobo eReader.conf.bak` on your host.
   - Safely eject and unplug the Kobo; let it unpack `Kobo.tgz` and boot to the home screen.
   - Ensure Wi-Fi is connected, then tap **NickelMenu → Telnet** on the Kobo (toast: `Started Telnet server on port 23.`).

2. **Enable `Screenshots=true` and `ForceWifiOn=true`** in `Kobo eReader.conf` via Telnet (single-line command; takes effect after the reboot in `FS-02`; `ForceWifiOn=true` keeps Wi-Fi/Telnet alive during multi-step test phases instead of idling off):

   ```sh
   export KOBO_HOST=<kobo-ip>   # e.g. 10.0.0.99
   ./tools/kobo-shell 'CONF="/mnt/onboard/.kobo/Kobo/Kobo eReader.conf"; if grep -q "^Screenshots=" "$CONF"; then sed -i "s/^Screenshots=.*/Screenshots=true/" "$CONF"; elif grep -q "^\[FeatureSettings\]" "$CONF"; then sed -i "/^\[FeatureSettings\]/a Screenshots=true" "$CONF"; else printf "\n[FeatureSettings]\nScreenshots=true\n" >> "$CONF"; fi; if grep -q "^ForceWifiOn=" "$CONF"; then sed -i "s/^ForceWifiOn=.*/ForceWifiOn=true/" "$CONF"; elif grep -q "^\[DeveloperSettings\]" "$CONF"; then sed -i "/^\[DeveloperSettings\]/a ForceWifiOn=true" "$CONF"; else printf "\n[DeveloperSettings]\nForceWifiOn=true\n" >> "$CONF"; fi' --json
   ```

3. **Run calibration once to populate `.env`** (discovers `PWR_DEV` and `TOUCH_DEV`, records three corner taps, and writes `KOBO_HOST`, `KOBO_PORT=23`, and all power/touch calibration values to `.env`):

   ```sh
   ./tools/kobo-calibrate --host "$KOBO_HOST"
   ```

   *(If you already calibrated this device in a sibling repo such as `../NickelMenu/.env`, you can copy `.env` directly and verify it in `FS-03`.)*

   > **Note:** While `Screenshots=true` is active, short power-button presses take screenshots instead of sleeping the device. Remember to temporarily set `Screenshots=false` during `HW-03` (sleep test), and restore `./backups/Kobo eReader.conf.bak` once testing is finished.

### Helper Commands

```sh
# 1. Verify root Telnet shell and D-Bus service ownership
./tools/kobo-shell "id && dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" --json

# 2. Invoke a NickelDBus RPC via qndb
./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbVersion" --json

# 3. Tail or search NickelHook / NickelDBus logs
./tools/kobo-shell "logread | grep -E 'NickelHook|NickelDBus|libndb'"

# 4. Capture a device screenshot to the host (loads KOBO_HOST & PWR_DEV from .env)
./tools/kobo-power -s ./shots/ndb_shot.png --json

# 5. Send a calibrated tap at screenshot coordinates (loads touch config from .env)
./tools/kobo-touch 600 900 --json
```

---

## Phase 0: Pre-Flight & Failsafe Verification (Mandatory Safety Gate)

> **STOP GATE:** Do **not** proceed to Phase 1 until **every** test in Phase 0 passes. The goal of Phase 0 is to prove that Telnet access, `.env` calibration, backups, first-boot self-provisioning, and NickelHook's Qt 6 failsafe mechanisms all work reliably on this device.

### FS-01: Verify Root Telnet Shell, Self-Provisioning, D-Bus Ownership, & Pre-Test Backups
- **Mode:** `Automated (Telnet)`
- **Why needed:** Confirms root Telnet access, verifies `libndb.so` installed cleanly alongside NickelMenu with failsafe disarmed, verifies all first-boot self-provisioned artifacts (`com-github-shermp-nickeldbus.conf`, `/usr/bin/qndb`, `/mnt/onboard/.adds/nickeldbus`), confirms D-Bus service ownership on the system bus, and verifies the untouched stock backup exists on the host.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "id && ls -la /usr/local/Kobo/imageformats/ /usr/bin/qndb /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf /mnt/onboard/.adds/nickeldbus && test ! -e /usr/local/Kobo/libndb.so.failsafe && echo NO_FAILSAFE" --json
  ./tools/kobo-shell "test -f /usr/bin/qndb && test -x /usr/bin/qndb && cat /mnt/onboard/.adds/nickeldbus" --json
  ./tools/kobo-shell "dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbVersion && LC_ALL=C.UTF-8 qndb -m ndbFirmwareVersion" --json
  ./tools/kobo-shell "logread | grep -E 'NickelHook|NickelDBus|libndb'"
  test -s "./backups/Kobo eReader.conf.bak" && echo "BACKUP_OK"
  ```
- **Pass Criteria:**
  - `id` reports `uid=0(root)`.
  - `/usr/local/Kobo/imageformats/libndb.so` exists, `/usr/local/Kobo/libndb.so.failsafe` does **not** exist, and `logread` shows `failsafe: info: renaming ...` and `destroying failsafe after 3s` with zero `failsafe: error` lines.
  - `/usr/bin/qndb` exists and is executable (`0755`).
  - `/etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf` and `/mnt/onboard/.adds/nickeldbus` (containing the version string) both exist.
  - `NameHasOwner` returns `boolean true`, and `qndb -m ndbVersion` / `ndbFirmwareVersion` succeed (`6.0.*`).
  - `./backups/Kobo eReader.conf.bak` exists and is non-empty on the host.

### FS-02: Verify Reboot Persistence & Telnet Restart
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why needed:** Activates `Screenshots=true` and `ForceWifiOn=true` from One-Time Setup and verifies NickelDBus persists across a reboot, re-registers `com.github.shermp.nickeldbus` cleanly, and coexists with NickelMenu.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "sync && reboot" || true
  ```
  - Wait for the Kobo to finish rebooting, then tap **NickelMenu → Telnet** on the device.
  ```sh
  ./tools/kobo-shell --wait 60 --json
  ./tools/kobo-shell "id && pidof nickel && LC_ALL=C.UTF-8 qndb -m ndbVersion" --json
  ```
- **Pass Criteria:**
  - Device reboots cleanly with both NickelMenu and NickelDBus active.
  - `qndb -m ndbVersion` succeeds immediately after reboot.

### FS-03: Verify Built-in Screenshot Capture & Touch Calibration Baseline
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why needed:** Confirms `.env` calibration is accurate for both `tools/kobo-power -s` (screenshots) and `tools/kobo-touch` (taps) so all subsequent dialog, view, and visual tests run reliably over Telnet.
- **Preconditions:** One-time setup complete (`Screenshots=true` active after `FS-02` reboot and `.env` populated via `./tools/kobo-calibrate`).
- **Procedure:**
  ```sh
  # 1. Capture baseline home screen
  ./tools/kobo-power -s ./shots/00_home.png --json
  # 2. Measure the (x, y) pixel coordinates of "My Books" in ./shots/00_home.png, then tap it:
  ./tools/kobo-touch <x> <y> --json
  sleep 1
  ./tools/kobo-power -s ./shots/00_cal_mybooks.png --json
  ```
- **Pass Criteria:**
  - `./shots/00_home.png` opens cleanly with correct orientation/colors.
  - `./shots/00_cal_mybooks.png` shows the **My Books** view, confirming `tools/kobo-touch` coordinates match screenshot pixels accurately.

### FS-04: Verify In-Place `Kobo.tgz` Update & Failsafe Arm/Disarm Window
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why needed:** Verifies pushing NickelDBus `Kobo.tgz` via `tools/kobo-shell --push` and confirms firmware 6.0 unpacks it in-place, preserves `/usr/bin/qndb` and D-Bus policy, and disarms the 3-second failsafe cleanly.
- **Procedure:**
  ```sh
  ./tools/kobo-shell --push Kobo.tgz /mnt/onboard/.kobo/Kobo.tgz --json
  ./tools/kobo-shell "sync && reboot" || true
  ```
  - After reboot, tap **NickelMenu → Telnet**, then run:
  ```sh
  ./tools/kobo-shell --wait 60 --json
  ./tools/kobo-shell "test ! -f /mnt/onboard/.kobo/Kobo.tgz && ls -la /usr/local/Kobo/imageformats/libndb.so /usr/bin/qndb && test ! -e /usr/local/Kobo/libndb.so.failsafe && echo NO_FAILSAFE" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbVersion && logread | grep -E 'NickelHook|NickelDBus|libndb'"
  ```
- **Pass Criteria:**
  - `/mnt/onboard/.kobo/Kobo.tgz` was consumed.
  - `/usr/local/Kobo/imageformats/libndb.so` exists and `/usr/local/Kobo/libndb.so.failsafe` does **not** exist.
  - `qndb -m ndbVersion` succeeds and zero `failsafe: error` lines appear in `logread`.

### FS-05: Verify Failsafe Parking on Early Power-Off / Startup Interrupt
- **Mode:** `Manual`
- **Why needed:** Verifies the core crash-loop protection on Qt 6: if Nickel crashes or the device is powered off during the 3-second startup window while `libndb.so` is parked at `/usr/local/Kobo/libndb.so.failsafe`, Qt 6 must **not** load the parked `.failsafe` file on the next boot, and Nickel must boot cleanly without `libndb.so`.
- **Procedure:**
  1. Reboot the Kobo (`./tools/kobo-shell "reboot" || true`).
  2. Immediately force power off (hold power button) as soon as the boot animation/loading dots appear (within the 3-second `failsafe_delay` window).
  3. Power the Kobo back on normally, tap **NickelMenu → Telnet**, and verify:
     ```sh
     ./tools/kobo-shell --wait 60 --json
     ./tools/kobo-shell "test ! -e /usr/local/Kobo/imageformats/libndb.so && ls -la /usr/local/Kobo/libndb.so.failsafe" --json
     ./tools/kobo-shell "dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" --json
     ```
- **Pass Criteria:**
  - Kobo boots cleanly; `NameHasOwner` returns `boolean false` (proving Qt 6 ignored the parked `/usr/local/Kobo/libndb.so.failsafe`).
  - **Recovery for next test:** Clean up `/usr/local/Kobo/libndb.so.failsafe`, push `Kobo.tgz` via `./tools/kobo-shell --push Kobo.tgz /mnt/onboard/.kobo/Kobo.tgz --json`, reboot, and tap **NickelMenu → Telnet**.

### FS-06: Verify `uninstall_flag` Failsafe (`touch /mnt/onboard/.adds/nickeldbus_uninstall`)
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why needed:** Verifies that creating `/mnt/onboard/.adds/nickeldbus_uninstall` (which can always be done over USB mass storage without Telnet, matching NickelMenu's `uninstall` flag model) triggers `ndb_uninstall()` on next boot and removes **every** NickelDBus file without harming Nickel or NickelMenu.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "touch /mnt/onboard/.adds/nickeldbus_uninstall && sync && reboot" || true
  ```
  - Wait for reboot, tap **NickelMenu → Telnet**, and run:
  ```sh
  ./tools/kobo-shell --wait 60 --json
  ./tools/kobo-shell "test ! -f /usr/local/Kobo/imageformats/libndb.so && test ! -e /usr/bin/qndb && test ! -L /usr/bin/qndb && test ! -f /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf && test ! -f /mnt/onboard/.adds/nickeldbus && test ! -f /mnt/onboard/.adds/nickeldbus_uninstall && test -f /usr/local/Kobo/imageformats/libnm.so && echo CLEAN_UNINSTALL" --json
  ./tools/kobo-shell "dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" --json
  ```
- **Pass Criteria:**
  - Output prints `CLEAN_UNINSTALL` (zero stray `libndb.so`, `/usr/bin/qndb`, D-Bus policy, or `.adds/nickeldbus*` files; NickelMenu `libnm.so` remains intact).
  - `NameHasOwner` returns `boolean false`.
  - **Reinstall `Kobo.tgz`** via `./tools/kobo-shell --push Kobo.tgz /mnt/onboard/.kobo/Kobo.tgz --json && ./tools/kobo-shell "sync && reboot" || true`, then tap **NickelMenu → Telnet** before `FS-07`.

### FS-07: Verify Emergency Manual Removal Drill
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why needed:** Confirms manual removal of `libndb.so` over Telnet cleanly disables NickelDBus without affecting Nickel or NickelMenu.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "rm -f /usr/local/Kobo/imageformats/libndb.so /usr/local/Kobo/libndb.so.failsafe && sync && reboot" || true
  ```
  - After reboot, tap **NickelMenu → Telnet** and verify:
  ```sh
  ./tools/kobo-shell --wait 60 --json
  ./tools/kobo-shell "pidof nickel && dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" --json
  ```
- **Pass Criteria:**
  - Device boots cleanly into Nickel; `NameHasOwner` returns `boolean false`.

### FS-08: Pre-Execution Safety & Blast-Radius Review
- **Mode:** `Automated (Telnet)`
- **Why needed:** Verifies before entering Phases 1–6 that the `Kobo.tgz` archive cannot overwrite stock firmware files and that **every** test case in Phases 1–6 has a bounded, non-bricking failure mode with a verified rollback path.
- **Procedure:**
  ```sh
  # 1. Verify Kobo.tgz contains ONLY NickelDBus artifacts (no stock binaries, init scripts, or u-boot files)
  tar -tzf Kobo.tgz
  # 2. Verify pre-test backup from One-Time Setup is present on the host
  test -s "./backups/Kobo eReader.conf.bak" && echo "BACKUP_OK"
  ```
- **Test-Case Safety Audit (Phases 1–6):**

  | Test Group | Worst-Case Failure Mode | Can It Brick Device? | Verified Rollback |
  |---|---|---|---|
  | **CORE-01..04, VIEW-01..02** | `qndb` RPC error, missing signal, or `nickel` crash on call | **No** — read-only introspection, toasts, and in-RAM Qt signals | Reboot or create `/mnt/onboard/.adds/nickeldbus_uninstall` over USB |
  | **CORE-05 (USB mass storage)** | Dirty unmount if unplugged without ejecting | **No** — standard user-partition USB mount | Safely eject from host PC before unplugging |
  | **DLG-01..04 (Dialogs, ProgressBar, LineEdit)** | Segfault in `nickel` when creating/showing `N3ConfirmationTextEditField` or `NDBProgressBar` | **No** — crashes occur only on RPC invocation; zero flash/system writes | Reboot (or create `/mnt/onboard/.adds/nickeldbus_uninstall` to disable) |
  | **VIEW-03 (`bwmOpenBrowser`), SET-01..02 (`ns*`)** | Segfault on 4-arg browser overload or vtable mismatch, or flipped setting in `Kobo eReader.conf` | **No** — runtime/config state only | Restore `./backups/Kobo eReader.conf.bak` via `tools/kobo-shell --push` (or USB) + reboot |
  | **SYNC-01..02 (`n3fssSyncOnboard`, `pfmRescanBooks*`)** | Temporary `/mnt/onboard` unmount if `unplugged()` fails or slow library scan | **No** — runtime state only | Reboot cleanly remounts `/mnt/onboard` |
  | **HW-01..02 (`wfm*`, `ndbWifiKeepalive`)** | Wi-Fi left disabled (temporarily drops Telnet) or watchdog crash | **No** — toggleable via UI or `Kobo eReader.conf` | Re-enable Wi-Fi in UI (or reboot) |
  | **HW-03 (`pwrSleep`/`pwrReboot`/`pwrShutdown`)** | Device stays asleep or powered off | **No** — calls stock `N3PowerWorkflowManager` | Press physical power button (or hold 15s for hard reset) |
  | **HW-04 (Clean uninstall)** | Removes only NickelDBus files (`libndb.so`, `/usr/bin/qndb`, D-Bus policy, `.adds/nickeldbus`) | **No** — cannot delete stock system files | Re-copy `Kobo.tgz` over USB if you want NickelDBus reinstalled |

- **Pass Criteria:**
  - `tar -tzf Kobo.tgz` lists **only** `imageformats/libndb.so` (plus parent directory entries if any).
  - `./backups/Kobo eReader.conf.bak` exists and is non-empty.
  - All Phase 0 checks (`FS-01`–`FS-08`) have passed.
  - **Reinstall `Kobo.tgz`** via `./tools/kobo-shell --push Kobo.tgz /mnt/onboard/.kobo/Kobo.tgz --json && ./tools/kobo-shell "sync && reboot" || true`, tap **NickelMenu → Telnet**, and verify `LC_ALL=C.UTF-8 qndb -m ndbVersion` before starting Phase 1.

---

## Phase 1: Core D-Bus Introspection, CLI (`qndb`), & Diagnostics

### CORE-01: `qndb` CLI Flags, API Listing, Error Handling, & Signal Timeout
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** Verifies the bundled Qt 6 `qndb` binary's full CLI surface (`--help`, `--version`, `-a`/`--api`, parameter type validation, and `-t` signal timeout exit code) on real device firmware.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb --help && LC_ALL=C.UTF-8 qndb --version" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -a | head -n 40" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nonexistentMethod 2>&1; echo RC=\$?" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcToast notanint 'bad' 2>&1; echo RC=\$?" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -s pfmDoneProcessing -t 500 2>&1; echo RC=\$?" --json
  ```
- **Pass Criteria:**
  - `--help`, `--version`, and `-a` print cleanly and exit `0`; `-a` lists both methods and signals.
  - Non-existent method and invalid argument type fail with clear error messages and non-zero exit code (`RC=1`).
  - `-s pfmDoneProcessing -t 500` expires after ~500 ms with `timeout expired after 500 milliseconds` and exits `1` without hanging.

### CORE-02: System, Device, MetaObject, & Image Size RPCs
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** Exercises real hardware `Device::getCurrentDevice()`, `Device::userAgent()` regex parsing on live 6.0 firmware, `Image::sizeForType(Device const&, QString const&)` for all 3 cover types on real screen DPI, `QApplication::allWidgets()` inspection, and `dlsym` + `QMetaObject` reflection on live `libnickel.so.1.0.0`.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbVersion && LC_ALL=C.UTF-8 qndb -m ndbFirmwareVersion" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbNickelWidgets | head -n 30" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbNickelClassDetails _ZN11ReadingView16staticMetaObjectE | grep -E 'Showing meta|pageChanged'" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbNickelClassDetails invalidSymbol 2>&1; echo RC=\$?" --json
  ./tools/kobo-shell "for t in N3_FULL N3_LIBRARY_FULL N3_LIBRARY_GRID; do printf '%s: ' \"\$t\"; LC_ALL=C.UTF-8 qndb -m imgSizeForType \"\$t\"; done" --json
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m imgSizeForType INVALID_TYPE 2>&1; echo RC=\$?" --json
  ```
- **Pass Criteria:**
  - `ndbVersion` matches `NH_VERSION`; `ndbFirmwareVersion` returns the device's `6.0.*` version.
  - `ndbNickelWidgets` lists `Active Window`, `All Widgets`, and `Stacked Widgets` cleanly.
  - `ndbNickelClassDetails` resolves `ReadingView::staticMetaObject` (including `pageChanged(int)`) and rejects `invalidSymbol` with `InvalidArgs`.
  - `imgSizeForType` returns positive `width height` dimensions for `N3_FULL`, `N3_LIBRARY_FULL`, and `N3_LIBRARY_GRID`, and rejects `INVALID_TYPE` with `InvalidArgs`.

### CORE-03: Signal Connection Status (`ndbSignalConnected`)
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** Verifies that every `PlugWorkflowManager` and `WirelessManager` Qt signal actually connected against real hardware singletons on 6.0.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "for s in pfmAboutToConnect pfmDoneProcessing wmTryingToConnect wmNetworkConnected wmNetworkDisconnected wmNetworkForgotten wmNetworkFailedToConnect wmScanningStarted wmScanningFinished wmScanningAborted wmWifiEnabled wmLinkQualityForConnectedNetwork wmMacAddressAvailable bogusSignal; do printf '%s=' \"\$s\"; LC_ALL=C.UTF-8 qndb -m ndbSignalConnected \"\$s\"; done" --json
  ```
- **Pass Criteria:**
  - `pfmAboutToConnect`, `pfmDoneProcessing`, and all expected `wm*` signals report `1` (document any `wm*` signal that returns `0` if Kobo 6.0 removed/renamed it in `WirelessManager`).
  - `bogusSignal` returns `0`.

### CORE-04: Toast Notifications (`mwcToast` 2-arg, 3-arg, & Bounds Validation)
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** Verifies visual rendering of Qt 6 `QString` marshaling into `MainWindowController::toast(QString const&, QString const&, int)` on the real e-ink display.
- **Procedure:**
  ```sh
  # 1. 3-argument toast with screenshot
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcToast 3000 'NDB Toast Main' 'Subtitle OK'" --json && sleep 0.4 && ./tools/kobo-power -s ./shots/core04_toast_3arg.png --json
  sleep 3.5
  # 2. 2-argument toast with screenshot
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcToast 3000 'NDB Toast 2-Arg'" --json && sleep 0.4 && ./tools/kobo-power -s ./shots/core04_toast_2arg.png --json
  # 3. Invalid duration bounds (must fail with InvalidArgs)
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcToast 0 'Zero' 2>&1; echo RC1=\$?; LC_ALL=C.UTF-8 qndb -m mwcToast 5001 'TooLong' 2>&1; echo RC2=\$?" --json
  ```
- **Pass Criteria:**
  - `core04_toast_3arg.png` shows both `NDB Toast Main` and `Subtitle OK`; `core04_toast_2arg.png` shows `NDB Toast 2-Arg`.
  - Durations `0` and `5001` return `InvalidArgs` (`RC1=1`, `RC2=1`) without crashing Nickel.

### CORE-05: USB Mass Storage Unmount/Remount Safety & `pfmAboutToConnect` / `pfmDoneProcessing`
- **Mode:** `Manual`
- **Why Local Tests Are Insufficient:** Requires physical USB host connection so the Kobo unmounts `/mnt/onboard` and enters USB gadget mode (`PlugManager::gadgetMode() == true`). Verifies NickelDBus holds zero open file handles on `/mnt/onboard`, emits `pfmAboutToConnect` / `pfmDoneProcessing`, and blocks RPCs cleanly via `NDB_DBUS_USB_ASSERT` while connected.
- **Procedure:**
  1. Start background listeners for `pfmAboutToConnect` and `pfmDoneProcessing` (or `dbus-monitor --system "interface='com.github.shermp.nickeldbus'" > /tmp/ndb_usb_sigs.log &`):
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_usb_sigs.log; (dbus-monitor --system \"interface='com.github.shermp.nickeldbus'\" > /tmp/ndb_usb_sigs.log 2>&1 </dev/null &)" --json
     ```
  2. Connect Kobo via USB to a host PC and tap **Connect** on the device.
  3. While connected over USB, optionally test an RPC over Wi-Fi Telnet (if Wi-Fi stays up) to verify `NDB_DBUS_USB_ASSERT` rejects it with `cannot execute method while connected to computer`:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcToast 1000 'Blocked' 2>&1; echo RC=\$?" --json
     ```
  4. Safely eject the Kobo from the host PC and unplug. Wait for content import to finish.
  5. Stop `dbus-monitor` and inspect `/tmp/ndb_usb_sigs.log`:
     ```sh
     ./tools/kobo-shell "pkill -f 'dbus-monitor' || true; grep -E 'pfmAboutToConnect|pfmDoneProcessing' /tmp/ndb_usb_sigs.log; rm -f /tmp/ndb_usb_sigs.log" --json
     ```
- **Pass Criteria:**
  - Device cleanly enters and exits USB mass storage mode with no filesystem corruption or mount errors.
  - `pfmAboutToConnect` and `pfmDoneProcessing` were emitted on the D-Bus system bus.
  - If tested while connected, `mwcToast` was rejected by `NDB_DBUS_USB_ASSERT` (`RC=1`).

---

## Phase 2: Confirmation Dialogs, Progress Bar, & LineEdit Keyboard (High-Risk Qt 6 ABI)

### DLG-01: Preset Confirmation Dialogs & `dlgConfirmResult` Signal
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** Exercises `ConfirmationDialogFactory::getConfirmationDialog`, `setTitle`, `setText`, `setAcceptButtonText`, `setRejectButtonText`, `QDialog::open()`, `QDialog::finished` → `dlgConfirmResult(int)`, and `QDialog::deleteLater` on Qt 6.
- **Procedure:**
  1. **`dlgConfirmNoBtn` (close button → `0`):**
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -m dlgConfirmNoBtn 'NoBtn Title' 'Body text only' -s dlgConfirmResult -t 20000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
     sleep 0.8 && ./tools/kobo-power -s ./shots/dlg01_nobtn.png --json
     ```
     - Locate the `X` close button in `dlg01_nobtn.png`, tap it (`./tools/kobo-touch <x> <y> --json`), wait 1s, and verify `./tools/kobo-shell "cat /tmp/ndb_sig.out" --json` prints `dlgConfirmResult 0`.
  2. **`dlgConfirmAccept` (accept button → `1`):**
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -m dlgConfirmAccept 'Accept Title' 'Tap OK' 'OK' -s dlgConfirmResult -t 20000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
     sleep 0.8 && ./tools/kobo-power -s ./shots/dlg01_accept.png --json
     ```
     - Tap `OK` and verify `/tmp/ndb_sig.out` prints `dlgConfirmResult 1`.
  3. **`dlgConfirmReject` (reject button → `0`):**
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -m dlgConfirmReject 'Reject Title' 'Tap Cancel' 'Cancel' -s dlgConfirmResult -t 20000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
     sleep 0.8 && ./tools/kobo-power -s ./shots/dlg01_reject.png --json
     ```
     - Tap `Cancel` and verify `/tmp/ndb_sig.out` prints `dlgConfirmResult 0`.
  4. **`dlgConfirmAcceptReject` (both buttons):**
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -m dlgConfirmAcceptReject 'Choice' 'Pick one' 'Yes' 'No' -s dlgConfirmResult -t 20000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
     sleep 0.8 && ./tools/kobo-power -s ./shots/dlg01_accept_reject.png --json
     ```
     - Tap `Yes` and verify `/tmp/ndb_sig.out` prints `dlgConfirmResult 1`.
- **Pass Criteria:**
  - All 4 preset dialogs render cleanly on Qt 6 with accurate titles, bodies, and button labels.
  - `dlgConfirmResult` emits `1` on Accept and `0` on Reject/Close with zero crashes or leaked dialogs.

### DLG-02: Flexible Standard Dialog Lifecycle, Modal/Close Options, & Programmatic Close
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** Exercises the multi-step `dlgConfirmCreate(false)` builder API, `setRejectOnOutsideTap` (`dlgConfirmSetModal`), `showCloseButton` (`dlgConfirmShowClose`), double-create guard (`dialog already open`), and programmatic `dlgConfirmClose()`.
- **Procedure:**
  ```sh
  # 1. Create, customize (modal=true, showClose=false), and show
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmCreate false && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetTitle 'Flex Dialog' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetBody 'Modal without close X' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetModal true && LC_ALL=C.UTF-8 qndb -m dlgConfirmShowClose false && LC_ALL=C.UTF-8 qndb -m dlgConfirmShow" --json
  sleep 0.8 && ./tools/kobo-power -s ./shots/dlg02_flex_open.png --json
  # 2. Verify double-create is rejected while dialog is open
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmCreate false 2>&1; echo RC=\$?" --json
  # 3. Tap outside the dialog (e.g. top-left corner) and verify modal dialog stays open
  ./tools/kobo-touch 50 50 --json && sleep 0.5
  # 4. Close programmatically and wait for dlgConfirmResult
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmClose -s dlgConfirmResult -t 5000" --json
  sleep 0.5 && ./tools/kobo-power -s ./shots/dlg02_flex_closed.png --json
  ```
- **Pass Criteria:**
  - `dlg02_flex_open.png` shows `Flex Dialog` with **no** `X` close button.
  - Second `dlgConfirmCreate` fails (`RC=1`, `dialog already open`).
  - Tapping outside does not dismiss the modal dialog; `dlgConfirmClose` dismisses it cleanly and emits `dlgConfirmResult 1` (`dlg02_flex_closed.png` shows underlying screen).

### DLG-03: Custom `NDBProgressBar` Widget (`dlgConfirmSetProgress` — High Risk on Qt 6)
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** **High Qt 6 widget/QSS risk.** Exercises `ConfirmationDialog::addWidget(QWidget*)` with NickelDBus's custom `NDBProgressBar` (`QHBoxLayout` + `QProgressBar` + `QLabel` + device-specific QSS), dynamic value/format updates, and hiding (`-1 -1 -1`).
- **Procedure:**
  ```sh
  # 1. Open dialog with progress bar at 25/100
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmCreate false && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetTitle 'Progress Test' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetBody 'Step 1 of 4' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetProgress 0 100 25 && LC_ALL=C.UTF-8 qndb -m dlgConfirmShow" --json
  sleep 0.8 && ./tools/kobo-power -s ./shots/dlg03_prog_25.png --json
  # 2. Update progress bar with custom format (%v/%m) to 75/100
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmSetBody 'Step 3 of 4' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetProgress 0 100 75 '%v/%m'" --json
  sleep 0.5 && ./tools/kobo-power -s ./shots/dlg03_prog_75.png --json
  # 3. Hide progress bar (-- -1 -1 -1) and capture screenshot
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmSetProgress -- -1 -1 -1" --json
  sleep 0.5 && ./tools/kobo-power -s ./shots/dlg03_prog_hidden.png --json
  # 4. Close dialog
  ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmClose" --json
  ```
- **Pass Criteria:**
  - `dlg03_prog_25.png` renders a visible black-on-white progress bar at `25%`.
  - `dlg03_prog_75.png` updates to 75% width with label `75/100`.
  - `dlg03_prog_hidden.png` hides the progress bar cleanly; `dlgConfirmClose` closes the dialog with zero crashes.

### DLG-04: LineEdit & Password Dialog (`dlgConfirmCreate true` — Critical Risk on Qt 6)
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why Local Tests Are Insufficient:** **Critical Qt 6 ABI risk.** `NDBCfmDlg::createTextEditField()` manually allocates `calloc(1, 256)` bytes and calls `N3ConfirmationTextEditField::N3ConfirmationTextEditField(ConfirmationDialog*, KeyboardScript)` in-place, resolves `TouchLineEdit`, looks up `TouchCheckBox` named `"showPassword"`, and connects `SIGNAL(commitRequested())` to `SIGNAL(accepted())`. Any size increase (>256 bytes) or widget hierarchy change in Kobo 6.0 will corrupt the heap or break text/password input.
- **Procedure:**
  1. **Standard LineEdit with placeholder & text entry:**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmCreate true && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetTitle 'Text Input' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetAccept 'Submit' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetReject 'Cancel' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetLEPlaceholder 'Type hello...' && LC_ALL=C.UTF-8 qndb -m dlgConfirmShow" --json
     sleep 0.8 && ./tools/kobo-power -s ./shots/dlg04_le_open.png --json
     ./tools/kobo-shell "rm -f /tmp/ndb_sig_txt.out /tmp/ndb_sig_res.out; (LC_ALL=C.UTF-8 qndb -s dlgConfirmTextInput -t 60000 > /tmp/ndb_sig_txt.out 2>&1 </dev/null &); (LC_ALL=C.UTF-8 qndb -s dlgConfirmResult -t 60000 > /tmp/ndb_sig_res.out 2>&1 </dev/null &)" --json
     ```
     - Tap the text field on the device (or via `kobo-touch`), type `hello` on the on-screen keyboard, and tap **Submit** (or keyboard **Go**).
     - Verify captured signals:
       ```sh
       ./tools/kobo-shell "cat /tmp/ndb_sig_txt.out /tmp/ndb_sig_res.out" --json
       ```
  2. **Password mode (`dlgConfirmSetLEPassword true`) & Reject path:**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m dlgConfirmCreate true && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetTitle 'Password Input' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetAccept 'OK' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetReject 'Cancel' && LC_ALL=C.UTF-8 qndb -m dlgConfirmSetLEPassword true && LC_ALL=C.UTF-8 qndb -m dlgConfirmShow" --json
     sleep 0.8 && ./tools/kobo-power -s ./shots/dlg04_pw_open.png --json
     ./tools/kobo-shell "rm -f /tmp/ndb_sig_txt.out /tmp/ndb_sig_res.out; (LC_ALL=C.UTF-8 qndb -s dlgConfirmTextInput -t 30000 > /tmp/ndb_sig_txt.out 2>&1 </dev/null &); (LC_ALL=C.UTF-8 qndb -s dlgConfirmResult -t 30000 > /tmp/ndb_sig_res.out 2>&1 </dev/null &)" --json
     ```
     - Verify `dlg04_pw_open.png` displays the "Show password" checkbox (unchecked) and masks typed characters.
     - Tap **Cancel** and verify `/tmp/ndb_sig_txt.out` is `dlgConfirmTextInput ` (empty) and `/tmp/ndb_sig_res.out` is `dlgConfirmResult 0`.
- **Pass Criteria:**
  - Zero crashes or heap corruption on `dlgConfirmCreate true`.
  - Placeholder text renders; typing `hello` and accepting emits `dlgConfirmTextInput hello` and `dlgConfirmResult 1`.
  - Password mode shows the `showPassword` checkbox and masks text; cancelling emits empty `dlgConfirmTextInput` and `dlgConfirmResult 0`.

---

## Phase 3: View Tracking, Navigation, & Reading Signals

### VIEW-01: `ndbCurrentView`, `mwcHome`, & `ndbViewChanged` Signal
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** Exercises `MainWindowController::currentView()`, `QStackedWidget::currentChanged` + 10 ms `QTimer` debouncing, `N3Dialog::content()` unwrapping, and `mwcHome` navigation across real Kobo 6.0 views.
- **Procedure:**
  1. On Home screen, call `ndbCurrentView` (this also attaches the `QStackedWidget::currentChanged` watcher):
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbCurrentView" --json
     ```
  2. Start a background `ndbViewChanged` listener, then tap **My Books** (using coordinates from `FS-03`):
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -s ndbViewChanged -t 15000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
     ./tools/kobo-touch <mybooks_x> <mybooks_y> --json
     sleep 1.5
     ./tools/kobo-shell "cat /tmp/ndb_sig.out && LC_ALL=C.UTF-8 qndb -m ndbCurrentView" --json
     ```
  3. Trigger `mwcHome` while waiting for `ndbViewChanged`, and capture screenshot:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcHome -s ndbViewChanged -t 10000" --json
     sleep 0.5 && ./tools/kobo-power -s ./shots/view01_home.png --json
     ```
- **Pass Criteria:**
  - `ndbCurrentView` reports `HomePageView` on Home and the library view name on My Books.
  - `ndbViewChanged` fires on both transitions; `mwcHome` returns to Home (`view01_home.png`).

### VIEW-02: ReadingView Page Turn Signal (`rvPageChanged`)
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** Verifies that `ndbCurrentView()` detects `ReadingView`, connects `ReadingView::pageChanged(int)` → `rvPageChanged(int)`, and emits accurate page numbers as the user flips pages in a real EPUB/KEPUB book.
- **Procedure:**
  1. Open any sideloaded EPUB/KEPUB book on the device (tap it from Home or My Books).
  2. Call `ndbCurrentView` to attach `rvPageChanged`:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbCurrentView" --json
     ```
  3. Start a background `rvPageChanged` listener, tap the right edge of the screen to turn to the next page, and check the emitted page number:
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_sig.out; (LC_ALL=C.UTF-8 qndb -s rvPageChanged -t 15000 > /tmp/ndb_sig.out 2>&1 </dev/null &)" --json
     # Tap right side of screen (e.g. ~85% width, 50% height) to advance page
     ./tools/kobo-touch <right_x> <mid_y> --json
     sleep 1.5
     ./tools/kobo-shell "cat /tmp/ndb_sig.out" --json
     ./tools/kobo-power -s ./shots/view02_page_next.png --json
     ```
  4. Repeat tapping the left edge to turn back one page and confirm `rvPageChanged` emits the previous page number.
  5. Return to Home (`./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcHome" --json`).
- **Pass Criteria:**
  - `ndbCurrentView` returns `ReadingView`.
  - Forward and backward page turns each emit `rvPageChanged <int>` with the updated page number and zero crashes.

### VIEW-03: Web Browser (`bwmOpenBrowser` — Critical Risk on 6.0)
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** **Critical 6.0 risk.** Delegates to NickelMenu's `nm_action_nickel_browser`, which calls the 4-argument 6.0 overload `BrowserWorkflowManager::openBrowser(bool, QUrl const&, QString const&, bool)`. Exercises all overloads (default, modal, URL, and CSS injection).
- **Preconditions:** Wi-Fi connected.
- **Procedure:**
  1. **Modal default homepage:**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m bwmOpenBrowser true" --json
     sleep 2 && ./tools/kobo-power -s ./shots/view03_modal_home.png --json
     ```
     - Tap the modal close `X` button.
  2. **Modal URL + CSS injection:**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m bwmOpenBrowser true 'https://example.com' 'body{background:#000 !important;color:#fff !important;}'" --json
     sleep 4 && ./tools/kobo-power -s ./shots/view03_modal_css.png --json
     ```
     - Tap the modal close `X` button.
  3. **Non-modal browser + return via `mwcHome`:**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m bwmOpenBrowser" --json
     sleep 2 && ./tools/kobo-power -s ./shots/view03_nonmodal.png --json
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m mwcHome" --json
     ```
- **Pass Criteria:**
  - Modal browser opens with a close button (`view03_modal_home.png`) without crashing.
  - `view03_modal_css.png` renders `example.com` with inverted black background / white text, proving URL + CSS parameters match 6.0's ABI.
  - Non-modal browser opens and `mwcHome` exits cleanly back to Home.

---

## Phase 4: Content Rescan & Filesystem Sync (`N3FSSyncManager` & `PlugWorkflowManager`)

> **Reminder:** Clean up `/mnt/onboard/screen_*.png` (`./tools/kobo-shell "rm -f /mnt/onboard/screen_*.png" --json`) **before** starting Phase 4 so screenshots are not imported into **My Books**.

### SYNC-01: Targeted Filesystem Sync (`n3fssSyncOnboard` & `fss*` Signals — High Risk on Qt 6)
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** **High Qt 6 ABI risk.** Calls `_ZN15N3FSSyncManager4syncERK5QListI7QStringE` passing a `QStringList*` (`QList<QString>` in Qt 6) and connects `finished()`, `gotNumFilesToProcess(int)`, and `parseProgress(int)` signals. Any Qt 6 `QList` ABI mismatch will crash Nickel immediately on invocation.
- **Procedure:**
  1. Push a small valid test `.epub` (or create a minimal `.txt` ebook) to `/mnt/onboard/ndb_sync_test.txt`:
     ```sh
     ./tools/kobo-shell "printf 'NickelDBus sync test book\n' > /mnt/onboard/ndb_sync_test.txt" --json
     ```
  2. Monitor `fss*` signals while invoking `n3fssSyncOnboard`:
     ```sh
     ./tools/kobo-shell --timeout 45 "rm -f /tmp/ndb_fss.log; (dbus-monitor --system \"interface='com.github.shermp.nickeldbus'\" > /tmp/ndb_fss.log 2>&1 </dev/null &); sleep 0.3; LC_ALL=C.UTF-8 qndb -m n3fssSyncOnboard -s fssFinished -t 30000; sleep 0.5; pkill -f 'dbus-monitor' || true; grep -E 'fssGotNumFilesToProcess|fssParseProgress|fssFinished' /tmp/ndb_fss.log; rm -f /tmp/ndb_fss.log" --json
     ```
  3. Clean up `/mnt/onboard/ndb_sync_test.txt` and run `n3fssSyncOnboard` once more to purge it from the library:
     ```sh
     ./tools/kobo-shell --timeout 45 "rm -f /mnt/onboard/ndb_sync_test.txt && LC_ALL=C.UTF-8 qndb -m n3fssSyncOnboard -s fssFinished -t 30000" --json
     ```
- **Pass Criteria:**
  - `n3fssSyncOnboard` completes without crashing Nickel and emits `fssFinished` (plus `fssGotNumFilesToProcess` / `fssParseProgress` when processing the new file).

### SYNC-02: Full & Abbreviated Book Rescan (`pfmRescanBooks`, `pfmRescanBooksFull`, & `pfmDoneProcessing`)
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** Exercises NickelMenu's `rescan_books` / `rescan_books_full` via D-Bus (`PlugWorkflowManager::sync`, `onCancelAndConnect`, `unplugged`) and verifies `pfmDoneProcessing` fires on completion.
- **Procedure:**
  ```sh
  # 1. Abbreviated rescan
  ./tools/kobo-shell --timeout 45 "LC_ALL=C.UTF-8 qndb -m pfmRescanBooks -s pfmDoneProcessing -t 30000" --json
  # 2. Full rescan
  ./tools/kobo-shell --timeout 60 "LC_ALL=C.UTF-8 qndb -m pfmRescanBooksFull -s pfmDoneProcessing -t 45000" --json
  ./tools/kobo-shell "pidof nickel && test -d /mnt/onboard/.kobo && echo ONBOARD_OK" --json
  ```
- **Pass Criteria:**
  - Both `pfmRescanBooks` and `pfmRescanBooksFull` emit `pfmDoneProcessing` within timeout.
  - `/mnt/onboard` remains mounted and accessible (`ONBOARD_OK`) with zero Nickel crashes.

---

## Phase 5: Nickel Settings via D-Bus (`ns*` — Critical-Risk Vtable Patching)

### SET-01: Visual Settings (`nsDarkMode`, `nsInvert` — Critical Risk on Qt 6)
- **Mode:** `Automated (Telnet + Screenshot)`
- **Why Local Tests Are Insufficient:** **Critical Qt 6 / compiler ABI risk.** Delegates to NickelMenu's `nm_action_nickel_setting`, which manually overwrites the C++ vtable pointer of `ReadingSettings` and `FeatureSettings`. Also validates `ndbActionStrValid` rejecting invalid actions.
- **Procedure:**
  1. Open a book (`ReadingView`), then toggle Dark Mode via D-Bus and capture screenshots:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsDarkMode enable" --json && sleep 0.6 && ./tools/kobo-power -s ./shots/set01_dark_on.png --json
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsDarkMode disable" --json && sleep 0.6 && ./tools/kobo-power -s ./shots/set01_dark_off.png --json
     ```
  2. Return to Home (`qndb -m mwcHome`), toggle `nsInvert` on and off, and verify `Kobo eReader.conf` updates:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsInvert toggle && grep -i InvertScreen '/mnt/onboard/.kobo/Kobo/Kobo eReader.conf'" --json
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsInvert toggle && grep -i InvertScreen '/mnt/onboard/.kobo/Kobo/Kobo eReader.conf'" --json
     ```
  3. Verify invalid action string is rejected:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsDarkMode invalid 2>&1; echo RC=\$?" --json
     ```
- **Pass Criteria:**
  - Zero `unexpected vtable layout` or `ndbSettings failed` errors in `logread`.
  - `set01_dark_on.png` / `set01_dark_off.png` show `ReadingView` switching between dark and light mode immediately.
  - `InvertScreen` flips and restores cleanly; invalid action returns `InvalidArgs` (`RC=1`).

### SET-02: Persisted Settings (`nsScreenshots`, `nsLockscreen`, `nsForceWifi`, `nsAutoUSBGadget`)
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** **Critical Qt 6 ABI risk.** Exercises vtable-patched `FeatureSettings`, `PowerSettings`, and `DevSettings` subclasses through D-Bus.
- **Procedure:**
  1. Snapshot current values in `Kobo eReader.conf`:
     ```sh
     ./tools/kobo-shell "grep -E 'Screenshots|UnlockEnabled|ForceWifiOn|AutoUsbGadget' '/mnt/onboard/.kobo/Kobo/Kobo eReader.conf'" --json
     ```
  2. Toggle each setting twice (verifying the flip after the 1st toggle and restoration after the 2nd):
     ```sh
     ./tools/kobo-shell "for m in nsScreenshots nsLockscreen nsForceWifi nsAutoUSBGadget; do LC_ALL=C.UTF-8 qndb -m \"\$m\" toggle && echo \"\$m T1 OK\"; done; grep -E 'Screenshots|UnlockEnabled|ForceWifiOn|AutoUsbGadget' '/mnt/onboard/.kobo/Kobo/Kobo eReader.conf'" --json
     ./tools/kobo-shell "for m in nsScreenshots nsLockscreen nsForceWifi nsAutoUSBGadget; do LC_ALL=C.UTF-8 qndb -m \"\$m\" toggle && echo \"\$m T2 OK\"; done; grep -E 'Screenshots|UnlockEnabled|ForceWifiOn|AutoUsbGadget' '/mnt/onboard/.kobo/Kobo/Kobo eReader.conf'" --json
     ```
- **Pass Criteria:**
  - All 4 methods succeed on both toggles with zero `ndbSettings failed` errors.
  - `Kobo eReader.conf` shows every value flipped after Toggle 1 and restored to its original value after Toggle 2 (especially `Screenshots=true` and `ForceWifiOn=true`).

---

## Phase 6: Wireless, Keepalive, Power Management, & Clean Uninstall

### HW-01: Wi-Fi Control (`wfmSetAirplaneMode`, `wfmConnectWireless*`) & `wm*` Signals
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why Local Tests Are Insufficient:** Requires real Wi-Fi hardware, `WirelessWorkflowManager`, and live `WirelessManager` D-Bus signal emissions (`wmWifiEnabled`, `wmNetworkDisconnected`, `wmNetworkConnected`).
- **Procedure:**
  1. Verify invalid `wfmSetAirplaneMode` argument is rejected:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m wfmSetAirplaneMode invalid 2>&1; echo RC=\$?" --json
     ```
  2. Start a background `dbus-monitor`, disable Wi-Fi for 5 seconds, then re-enable and reconnect via a single on-device background script (so Telnet recovers automatically without needing manual UI taps):
     ```sh
     ./tools/kobo-shell "rm -f /tmp/ndb_wifi.log; (dbus-monitor --system \"interface='com.github.shermp.nickeldbus'\" > /tmp/ndb_wifi.log 2>&1 </dev/null &); ((sleep 1; LC_ALL=C.UTF-8 qndb -m wfmSetAirplaneMode disable; sleep 5; LC_ALL=C.UTF-8 qndb -m wfmSetAirplaneMode enable; sleep 2; LC_ALL=C.UTF-8 qndb -m wfmConnectWirelessSilently; sleep 10; pkill -f 'dbus-monitor' || true) >/tmp/ndb_wifi_cmd.log 2>&1 </dev/null &)" --json
     ```
  3. Wait ~20s, reconnect with `./tools/kobo-shell --wait 45 --json`, and inspect `/tmp/ndb_wifi.log` and `/tmp/ndb_wifi_cmd.log`:
     ```sh
     ./tools/kobo-shell "cat /tmp/ndb_wifi_cmd.log; grep -E 'wmWifiEnabled|wmNetworkConnected|wmNetworkDisconnected' /tmp/ndb_wifi.log; rm -f /tmp/ndb_wifi.log /tmp/ndb_wifi_cmd.log" --json
     ```
  4. Also invoke `wfmConnectWireless` while connected to verify it does not error:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m wfmConnectWireless" --json
     ```
- **Pass Criteria:**
  - Invalid argument returns `InvalidArgs` (`RC=1`).
  - Wi-Fi disables, re-enables, and reconnects automatically; Telnet recovers cleanly.
  - `/tmp/ndb_wifi.log` records `wmWifiEnabled` and network state transitions with zero Nickel crashes.

### HW-02: Wi-Fi Keepalive (`ndbWifiKeepalive` — High Risk on 6.0)
- **Mode:** `Automated (Telnet)`
- **Why Local Tests Are Insufficient:** **High 6.0 ABI risk.** Connects `WifiWatchdog::aboutToKillWifi(PermissionRequest*)` to `NDBDbus::onWWAboutToKillWifi(PermissionRequest*)`, which writes `*allow = false` (assuming `PermissionRequest` is a `bool` pointer). Only fires on real hardware when `ForceWifiOn=false` and Wi-Fi sits idle past Nickel's watchdog timeout (~60–120s).
- **Procedure:**
  1. Temporarily disable `ForceWifiOn` and enable `ndbWifiKeepalive true`:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsForceWifi disable && LC_ALL=C.UTF-8 qndb -m ndbWifiKeepalive true" --json
     ```
  2. Wait 90–120 seconds without touching the device, then verify Telnet/Wi-Fi is still alive and check `logread`:
     ```sh
     ./tools/kobo-shell "pidof nickel && (ip addr show wlan0 2>/dev/null || ip addr show) && (logread | grep -i -E 'Watchdog|Wifi|NickelDBus' | tail -n 30 || true)" --json
     ```
  3. Disable keepalive and restore `ForceWifiOn`:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m ndbWifiKeepalive false && LC_ALL=C.UTF-8 qndb -m nsForceWifi enable" --json
     ```
- **Pass Criteria:**
  - `ndbWifiKeepalive true` / `false` succeed with zero crashes (proving `*allow = false` does not corrupt `WifiWatchdog` state on 6.0).
  - Wi-Fi remains connected across the idle window while `ForceWifiOn=false`.

### HW-03: Power Management (`pwrSleep`, `pwrReboot`, `pwrShutdown`)
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why Local Tests Are Insufficient:** Exercises real `N3PowerWorkflowManager` hardware power states (`requestSleep`, `reboot`, `powerOff`) triggered over D-Bus.
- **Procedure:**
  1. **Sleep (Manual wake):** First disable `Screenshots=false` so the power button wakes normally:
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m nsScreenshots disable && LC_ALL=C.UTF-8 qndb -m pwrSleep" --json
     ```
     - Observe the device enters sleep screen and frontlight turns off. Physically press the power button to wake and confirm Nickel resumes cleanly (re-tap **NickelMenu → Telnet** if needed).
  2. **Reboot:**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m pwrReboot" || true
     ```
     - Let the device reboot, tap **NickelMenu → Telnet**, run `./tools/kobo-shell --wait 60 --json`, and confirm `LC_ALL=C.UTF-8 qndb -m ndbVersion` succeeds.
  3. **Shutdown (Manual power-on):**
     ```sh
     ./tools/kobo-shell "LC_ALL=C.UTF-8 qndb -m pwrShutdown" || true
     ```
     - Confirm the device powers off completely (frontlight off, Telnet disconnects). Physically press the power button to boot back up, then tap **NickelMenu → Telnet**.
- **Pass Criteria:**
  - All 3 power state transitions complete cleanly with zero filesystem corruption or Nickel crash.

### HW-04: Final Clean Uninstall Verification
- **Mode:** `Semi-Automated (Telnet + Manual UI/HW)`
- **Why Local Tests Are Insufficient:** Final end-to-end verification after all interactive tests that creating `/mnt/onboard/.adds/nickeldbus_uninstall` cleanly removes every NickelDBus artifact on real hardware.
- **Procedure:**
  ```sh
  ./tools/kobo-shell "touch /mnt/onboard/.adds/nickeldbus_uninstall && sync && reboot" || true
  ```
  - Wait for reboot, tap **NickelMenu → Telnet**, and verify:
  ```sh
  ./tools/kobo-shell --wait 60 --json
  ./tools/kobo-shell "test ! -f /usr/local/Kobo/imageformats/libndb.so && test ! -e /usr/bin/qndb && test ! -L /usr/bin/qndb && test ! -f /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf && test ! -f /mnt/onboard/.adds/nickeldbus && test ! -f /mnt/onboard/.adds/nickeldbus_uninstall && echo FINAL_UNINSTALL_OK" --json
  ```
- **Pass Criteria:**
  - Output prints `FINAL_UNINSTALL_OK` and Nickel boots cleanly.

### Post-Run Device Cleanup & Restore (Required After `HW-04`)
Because `SYNC-01`/`SYNC-02` or reboots may have imported `screen_*.png` files into Kobo's library database (**My Books**) and settings were toggled during testing, perform this final USB cleanup pass to leave the device in its exact pre-test state:

1. Connect the Kobo via USB, tap **Connect**, and mount it on the host (e.g. `/run/media/$USER/KOBOeReader`).
2. Restore the untouched stock `Kobo eReader.conf` backup (which cleanly resets `Screenshots=false`, `ForceWifiOn=false`, `DarkMode`, `AutoUsbGadget`, `UnlockEnabled`, and `InvertScreen`):
   ```sh
   KOBO_MNT="/run/media/$USER/KOBOeReader"
   cp "./backups/Kobo eReader.conf.bak" "$KOBO_MNT/.kobo/Kobo/Kobo eReader.conf"
   ```
3. Delete all remaining screenshots and temporary test files from the device:
   ```sh
   rm -f "$KOBO_MNT"/screen_*.png "$KOBO_MNT/ndb_sync_test.txt"
   sync
   ```
   *(Optional: create `$KOBO_MNT/.adds/nm/uninstall` if you also want to remove NickelMenu and return to 100% stock.)*
4. Safely eject and unplug the Kobo. Kobo's automatic post-USB content scan will detect the deleted `screen_*.png` files and purge them from **My Books**.

---

## Execution Checklist & Summary Matrix

| ID | Phase | Test Case | Mode | Qt 6 / 6.0 Risk | Status |
|---|---|---|---|---|---|
| **FS-01** | 0 - Safety Gate | Root Telnet, self-provisioning, D-Bus ownership, & backups | Automated (Telnet) | Gate | [ ] |
| **FS-02** | 0 - Safety Gate | Reboot persistence & Telnet restart | Semi-Automated (Telnet + Manual UI/HW) | Gate | [ ] |
| **FS-03** | 0 - Safety Gate | Screenshot & touch calibration baseline (`.env`) | Automated (Telnet + Screenshot) | Gate | [ ] |
| **FS-04** | 0 - Safety Gate | In-place `Kobo.tgz` update & failsafe arm/disarm | Semi-Automated (Telnet + Manual UI/HW) | High | [ ] |
| **FS-05** | 0 - Safety Gate | Failsafe parking on early power-off | **Manual** | High | [ ] |
| **FS-06** | 0 - Safety Gate | `uninstall_flag` failsafe (`touch .adds/nickeldbus_uninstall`) | Semi-Automated (Telnet + Manual UI/HW) | Medium | [ ] |
| **FS-07** | 0 - Safety Gate | Emergency manual Telnet removal drill | Semi-Automated (Telnet + Manual UI/HW) | Gate | [ ] |
| **FS-08** | 0 - Safety Gate | Pre-execution safety & blast-radius review | Automated (Telnet) | Gate | [ ] |
| **CORE-01** | 1 - Core & CLI | `qndb` CLI flags, `--api`, error handling, & `-t` timeout | Automated (Telnet) | Low | [ ] |
| **CORE-02** | 1 - Core & CLI | `ndbVersion`, `ndbFirmwareVersion`, `ndbNickelWidgets`, `ndbNickelClassDetails`, `imgSizeForType` | Automated (Telnet) | Medium | [ ] |
| **CORE-03** | 1 - Core & CLI | `ndbSignalConnected` for all `pfm*` & `wm*` signals | Automated (Telnet) | Medium | [ ] |
| **CORE-04** | 1 - Core & CLI | `mwcToast` (2-arg, 3-arg, duration bounds) | Automated (Telnet + Screenshot) | Low | [ ] |
| **CORE-05** | 1 - Core & CLI | USB mass storage safety, `NDB_DBUS_USB_ASSERT`, & `pfm*` signals | **Manual** | Medium | [ ] |
| **DLG-01** | 2 - Dialogs | Preset confirmation dialogs & `dlgConfirmResult` | Automated (Telnet + Screenshot) | High | [ ] |
| **DLG-02** | 2 - Dialogs | Flexible dialog lifecycle, modal/close, & `dlgConfirmClose` | Automated (Telnet + Screenshot) | High | [ ] |
| **DLG-03** | 2 - Dialogs | Custom `NDBProgressBar` (`dlgConfirmSetProgress`) | Automated (Telnet + Screenshot) | High | [ ] |
| **DLG-04** | 2 - Dialogs | LineEdit & password dialog (`N3ConfirmationTextEditField`) | Semi-Automated (Telnet + Manual UI/HW) | **Critical** | [ ] |
| **VIEW-01** | 3 - Views | `ndbCurrentView`, `mwcHome`, & `ndbViewChanged` | Automated (Telnet + Screenshot) | Medium | [ ] |
| **VIEW-02** | 3 - Views | `ReadingView` page turn signal (`rvPageChanged`) | Automated (Telnet + Screenshot) | High | [ ] |
| **VIEW-03** | 3 - Views | `bwmOpenBrowser` (default, modal, URL, CSS) | Automated (Telnet + Screenshot) | **Critical** | [ ] |
| **SYNC-01** | 4 - Sync | `n3fssSyncOnboard` & `fss*` signals (`QList<QString>` ABI) | Automated (Telnet) | High | [ ] |
| **SYNC-02** | 4 - Sync | `pfmRescanBooks`, `pfmRescanBooksFull`, & `pfmDoneProcessing` | Automated (Telnet) | Medium | [ ] |
| **SET-01** | 5 - Settings | `nsDarkMode` & `nsInvert` (vtable-patched) | Automated (Telnet + Screenshot) | **Critical** | [ ] |
| **SET-02** | 5 - Settings | `nsScreenshots`, `nsLockscreen`, `nsForceWifi`, `nsAutoUSBGadget` | Automated (Telnet) | **Critical** | [ ] |
| **HW-01** | 6 - Hardware | `wfmSetAirplaneMode`, `wfmConnectWireless*`, & `wm*` signals | Semi-Automated (Telnet + Manual UI/HW) | Medium | [ ] |
| **HW-02** | 6 - Hardware | `ndbWifiKeepalive` (`WifiWatchdog::aboutToKillWifi`) | Automated (Telnet) | High | [ ] |
| **HW-03** | 6 - Hardware | `pwrSleep`, `pwrReboot`, `pwrShutdown` | Semi-Automated (Telnet + Manual UI/HW) | Medium | [ ] |
| **HW-04** | 6 - Hardware | Final clean uninstall & post-run cleanup | Semi-Automated (Telnet + Manual UI/HW) | Medium | [ ] |
