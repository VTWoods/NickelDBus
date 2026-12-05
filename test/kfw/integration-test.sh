#!/bin/sh
# integration-test.sh: end-to-end kfw qualification suite for NickelDBus on
# Kobo OS 6.0 (Qt 6.5.2).
#
# Usage (from NickelDBus repo root):
#   KFW=/path/to/kfw/kfw FAT=1 sh test/kfw/integration-test.sh [Kobo.tgz]
set -u
export MSYS_NO_PATHCONV=1

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)

PKG=${1:-"$REPO_DIR/Kobo.tgz"}
KFW=${KFW:-kfw}
case "$KFW" in
    */*) KFW_RESOLVED=$KFW ;;
    *)   KFW_RESOLVED=$(command -v "$KFW" 2>/dev/null || true) ;;
esac
if [ -z "$KFW_RESOLVED" ] || [ ! -x "$KFW_RESOLVED" ]; then
    echo "error: kfw binary not found: $KFW" >&2
    exit 2
fi
KFW_DIR=$(CDPATH= cd -- "$(dirname -- "$KFW_RESOLVED")" && pwd)
KFW_BIN="$KFW_DIR/$(basename -- "$KFW_RESOLVED")"
FW=${FW:-6.0.279225}
ID_PREFIX=${ID_PREFIX:-ndb}
WAIT=${WAIT:-"done init"}
TIME=${TIME:-5m}
FATFLAG=
[ "${FAT:-1}" = 1 ] && FATFLAG=-fat

if [ ! -f "$PKG" ]; then
    echo "error: package not found: $PKG" >&2
    exit 2
fi
PKG_ABS=$(CDPATH= cd -- "$(dirname -- "$PKG")" && pwd)/$(basename -- "$PKG")

fails=0
check() {
    label=$1 cmd=$2
    if sh -c "$cmd" >/dev/null 2>&1; then
        echo "PASS: $label"
    else
        echo "FAIL: $label"
        fails=$((fails + 1))
    fi
}

check_clean_uninstall() {
    vmid=$1 fw=$2
    check "[$fw] uninstall logged" "(cd '$KFW_DIR' && '$KFW_BIN' vm logs '$vmid' | grep -q uninstalling)"
    check "[$fw] no libndb.so left in imageformats" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test ! -f /usr/local/Kobo/imageformats/libndb.so')"
    check "[$fw] no /usr/bin/qndb (or dangling symlink) left" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test ! -e /usr/bin/qndb && test ! -L /usr/bin/qndb')"
    check "[$fw] no D-Bus policy left" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test ! -f /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf')"
    check "[$fw] no version or uninstall flag left" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test ! -f /mnt/onboard/.adds/nickeldbus && test ! -f /mnt/onboard/.adds/nickeldbus_uninstall')"
    check "[$fw] no failsafe files left" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test -z \"\$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)\"')"
}

echo "==== Tier 1: kfw check -qt 6 ===="
check_out=$(cd "$KFW_DIR" && "$KFW_BIN" check -qt 6 "$REPO_DIR/src/ndb" 2>&1 || true)
printf '%s\n' "$check_out"
if printf '%s\n' "$check_out" | grep -q "| $FW | 6 | OK"; then
    echo "PASS: kfw check -qt 6 ($FW OK)"
else
    echo "FAIL: kfw check -qt 6 ($FW not OK)"
    fails=$((fails + 1))
fi

echo "==== Tier 2: kfw test -fw $FW on $PKG_ABS ===="
if (cd "$KFW_DIR" && "$KFW_BIN" test -fw "$FW" "$PKG_ABS"); then
    echo "PASS: kfw test -fw $FW $PKG_ABS"
else
    echo "FAIL: kfw test -fw $FW $PKG_ABS"
    fails=$((fails + 1))
fi

echo "==== Tier 3: kfw vm boot, live qndb RPCs, reboot, and uninstall ($FW) ===="
vmid="${ID_PREFIX}-it-${FW}"
fw_prefix="${FW%%.*}.";
(cd "$KFW_DIR" && "$KFW_BIN" vm stop "$vmid") >/dev/null 2>&1

wait_vm_cond() {
    vmid=$1 cond=$2 tries=${3:-15}
    i=0
    while [ "$i" -lt "$tries" ]; do
        if (cd "$KFW_DIR" && "$KFW_BIN" vm exec "$vmid" "$cond") >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done
    return 1
}

if (cd "$KFW_DIR" && "$KFW_BIN" vm start -fw "$FW" -name "$vmid" $FATFLAG -pkg "$PKG_ABS" -wait "$WAIT" -time "$TIME"); then
    wait_vm_cond "$vmid" 'test -f /usr/local/Kobo/imageformats/libndb.so && test -z "$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)"' 15 || true
    check "[$FW] no failsafe after first boot" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test -f /usr/local/Kobo/imageformats/libndb.so && test -z \"\$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)\"')"
    check "[$FW] first-boot provisioned D-Bus policy, qndb, and version file" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test -f /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf && test -f /usr/bin/qndb && test -x /usr/bin/qndb && test -f /mnt/onboard/.adds/nickeldbus')"

    echo "-- first-boot live D-Bus RPCs ($FW)"
    if (cd "$KFW_DIR" && KFW="$KFW_BIN" sh "$SCRIPT_DIR/dbus-rpc-test.sh" "$vmid" "$fw_prefix"); then
        echo "PASS: [$FW] first-boot dbus-rpc-test"
    else
        echo "FAIL: [$FW] first-boot dbus-rpc-test"
        fails=$((fails + 1))
    fi

    echo "-- plain reboot persistence ($FW)"
    if (cd "$KFW_DIR" && "$KFW_BIN" vm reboot "$vmid" -wait "$WAIT" -time "$TIME"); then
        wait_vm_cond "$vmid" 'test -f /usr/local/Kobo/imageformats/libndb.so && test -z "$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)"' 15 || true
        if (cd "$KFW_DIR" && KFW="$KFW_BIN" sh "$SCRIPT_DIR/dbus-rpc-test.sh" "$vmid" "$fw_prefix"); then
            echo "PASS: [$FW] post-reboot dbus-rpc-test"
        else
            echo "FAIL: [$FW] post-reboot dbus-rpc-test"
            fails=$((fails + 1))
        fi
    else
        echo "FAIL: [$FW] vm reboot for persistence"
        fails=$((fails + 1))
    fi

    echo "-- clean uninstall ($FW)"
    if (cd "$KFW_DIR" && "$KFW_BIN" vm exec "$vmid" "mkdir -p /mnt/onboard/.adds && touch /mnt/onboard/.adds/nickeldbus_uninstall") && \
       (cd "$KFW_DIR" && "$KFW_BIN" vm reboot "$vmid" -wait "uninstalling" -time "$TIME"); then
        wait_vm_cond "$vmid" 'test ! -f /usr/local/Kobo/imageformats/libndb.so && test ! -e /usr/bin/qndb' 10 || true
        check_clean_uninstall "$vmid" "$FW"
    else
        echo "FAIL: [$FW] vm uninstall trigger/reboot"
        fails=$((fails + 1))
    fi
else
    echo "FAIL: [$FW] vm start"
    fails=$((fails + 1))
fi

(cd "$KFW_DIR" && "$KFW_BIN" vm stop "$vmid") >/dev/null 2>&1

echo "integration-test: $fails failed checks"
[ "$fails" = 0 ]
