#!/bin/sh
# dbus-rpc-test.sh: exercise NickelDBus self-provisioning and live qndb RPCs
# against a running kfw VM on Kobo OS 6.0.
#
# Usage:
#   KFW=/path/to/kfw sh test/kfw/dbus-rpc-test.sh <vmid> [expected-fw-prefix]
set -u
export MSYS_NO_PATHCONV=1

if [ $# -lt 1 ]; then
    echo "usage: sh test/kfw/dbus-rpc-test.sh <vmid> [expected-fw-prefix]" >&2
    exit 2
fi

VMID=$1
FW_PREFIX=${2:-6.}
KFW=${KFW:-kfw}

fails=0
pass() { echo "PASS: [$VMID] $1"; }
fail() { echo "FAIL: [$VMID] $1"; fails=$((fails + 1)); }

run_vm() {
    "$KFW" vm exec "$VMID" "$1" 2>&1
}

check_cmd() {
    label=$1 cmd=$2
    if out=$(run_vm "$cmd"); then
        pass "$label"
    else
        fail "$label ($out)"
    fi
}

check_match() {
    label=$1 cmd=$2 pattern=$3
    out=$(run_vm "$cmd")
    rc=$?
    if [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -qE "$pattern"; then
        pass "$label ($out)"
    else
        fail "$label (rc=$rc out=$out)"
    fi
}

# 1. Self-provisioning checks
check_cmd "D-Bus policy file provisioned" "test -f /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf"
check_cmd "version file written" "test -f /mnt/onboard/.adds/nickeldbus"
check_cmd "/usr/bin/qndb installed and executable" "test -f /usr/bin/qndb && test -x /usr/bin/qndb"

# 2. D-Bus ownership check
check_match "D-Bus service owned on system bus" \
    "dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:com.github.shermp.nickeldbus" \
    "boolean true"

# 3. Live qndb RPC checks
FW_PREFIX_RE=$(printf '%s' "$FW_PREFIX" | sed 's/\./\\./g')
check_match "qndb ndbVersion" "LC_ALL=C.UTF-8 qndb -m ndbVersion" ".+"
check_match "qndb ndbFirmwareVersion matches $FW_PREFIX" "LC_ALL=C.UTF-8 qndb -m ndbFirmwareVersion" "^${FW_PREFIX_RE}"
check_match "qndb ndbCurrentView" "LC_ALL=C.UTF-8 qndb -m ndbCurrentView" ".+"
check_match "qndb ndbNickelWidgets" "LC_ALL=C.UTF-8 qndb -m ndbNickelWidgets" "All Widgets:"
check_match "qndb ndbSignalConnected pfmDoneProcessing" "LC_ALL=C.UTF-8 qndb -m ndbSignalConnected pfmDoneProcessing" "^1$"
check_cmd "qndb mwcToast" "LC_ALL=C.UTF-8 qndb -m mwcToast 500 'NickelDBus Test' 'kfw vm'"
check_match "qndb ndbNickelClassDetails ReadingView" "LC_ALL=C.UTF-8 qndb -m ndbNickelClassDetails _ZN11ReadingView16staticMetaObjectE" "pageChanged"
check_cmd "qndb ndbWifiKeepalive enable" "LC_ALL=C.UTF-8 qndb -m ndbWifiKeepalive true"
check_cmd "qndb ndbWifiKeepalive disable" "LC_ALL=C.UTF-8 qndb -m ndbWifiKeepalive false"
check_match "qndb imgSizeForType N3_FULL" "LC_ALL=C.UTF-8 qndb -m imgSizeForType N3_FULL" "^[0-9]+ [0-9]+$"

echo "dbus-rpc-test ($VMID): $fails failed checks"
[ "$fails" = 0 ]
