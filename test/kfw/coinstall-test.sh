#!/bin/sh
# coinstall-test.sh: verify NickelDBus co-installed alongside NickelMenu on
# Kobo OS 6.0 with live D-Bus RPCs and independent uninstall.
#
# Usage (from NickelDBus repo root):
#   KFW=/path/to/kfw/kfw FAT=1 sh test/kfw/coinstall-test.sh [NickelDBus Kobo.tgz] [NickelMenu Kobo.tgz]
set -u
export MSYS_NO_PATHCONV=1

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)

NDB_PKG=${1:-"$REPO_DIR/Kobo.tgz"}
NM_PKG=${2:-"$REPO_DIR/../NickelMenu/Kobo.tgz"}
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
ID_PREFIX=${ID_PREFIX:-ndb-coinstall}
WAIT=${WAIT:-"done init"}
TIME=${TIME:-5m}
FATFLAG=
[ "${FAT:-1}" = 1 ] && FATFLAG=-fat

for f in "$NDB_PKG" "$NM_PKG"; do
    if [ ! -f "$f" ]; then
        echo "error: package not found: $f" >&2
        exit 2
    fi
done
NDB_ABS=$(CDPATH= cd -- "$(dirname -- "$NDB_PKG")" && pwd)/$(basename -- "$NDB_PKG")
NM_ABS=$(CDPATH= cd -- "$(dirname -- "$NM_PKG")" && pwd)/$(basename -- "$NM_PKG")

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

vmid="${ID_PREFIX}-${FW}"
fw_prefix="${FW%%.*}.";
echo "==== Co-install test on $FW ($vmid) ===="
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

echo "== 1. boot with NickelMenu"
if (cd "$KFW_DIR" && "$KFW_BIN" vm start -fw "$FW" -name "$vmid" $FATFLAG -pkg "$NM_ABS" -wait "$WAIT" -time "$TIME"); then
    wait_vm_cond "$vmid" 'test -f /usr/local/Kobo/imageformats/libnm.so && test -z "$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)"' 15 || true
    echo "== 2. install NickelDBus alongside NickelMenu"
    if (cd "$KFW_DIR" && "$KFW_BIN" vm cp "$NDB_ABS" "$vmid:/mnt/onboard/.kobo/Kobo.tgz") && \
       (cd "$KFW_DIR" && "$KFW_BIN" vm reboot "$vmid" -wait "$WAIT" -time "$TIME"); then
        wait_vm_cond "$vmid" 'test -f /usr/local/Kobo/imageformats/libnm.so && test -f /usr/local/Kobo/imageformats/libndb.so && test -z "$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)"' 15 || true
        check "[$FW] both libnm.so and libndb.so present" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test -f /usr/local/Kobo/imageformats/libnm.so && test -f /usr/local/Kobo/imageformats/libndb.so')"
        check "[$FW] no failsafe files after co-install" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test -z \"\$(ls /usr/local/Kobo/*.failsafe /usr/local/Kobo/imageformats/*.failsafe 2>/dev/null)\"')"
        if (cd "$KFW_DIR" && KFW="$KFW_BIN" sh "$SCRIPT_DIR/dbus-rpc-test.sh" "$vmid" "$fw_prefix"); then
            echo "PASS: [$FW] live D-Bus RPCs pass alongside NickelMenu"
        else
            echo "FAIL: [$FW] live D-Bus RPCs pass alongside NickelMenu"
            fails=$((fails + 1))
        fi

        echo "== 3. uninstall NickelDBus while keeping NickelMenu"
        if (cd "$KFW_DIR" && "$KFW_BIN" vm exec "$vmid" "mkdir -p /mnt/onboard/.adds && touch /mnt/onboard/.adds/nickeldbus_uninstall") && \
           (cd "$KFW_DIR" && "$KFW_BIN" vm reboot "$vmid" -wait "uninstalling" -time "$TIME"); then
            wait_vm_cond "$vmid" 'test ! -f /usr/local/Kobo/imageformats/libndb.so && test -f /usr/local/Kobo/imageformats/libnm.so' 15 || true
            check "[$FW] NickelDBus removed" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test ! -f /usr/local/Kobo/imageformats/libndb.so && test ! -e /usr/bin/qndb && test ! -L /usr/bin/qndb && test ! -f /etc/dbus-1/system.d/com-github-shermp-nickeldbus.conf && test ! -f /mnt/onboard/.adds/nickeldbus && test ! -f /mnt/onboard/.adds/nickeldbus_uninstall')"
            check "[$FW] NickelMenu still installed" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test -f /usr/local/Kobo/imageformats/libnm.so')"
        else
            echo "FAIL: [$FW] NickelDBus uninstall trigger/reboot"
            fails=$((fails + 1))
        fi

        echo "== 4. uninstall NickelMenu"
        if (cd "$KFW_DIR" && "$KFW_BIN" vm exec "$vmid" "mkdir -p /mnt/onboard/.adds/nm && touch /mnt/onboard/.adds/nm/uninstall") && \
           (cd "$KFW_DIR" && "$KFW_BIN" vm reboot "$vmid" -wait "uninstalling" -time "$TIME"); then
            wait_vm_cond "$vmid" 'test ! -f /usr/local/Kobo/imageformats/libnm.so' 10 || true
            check "[$FW] no plugins remain after both uninstalls" "(cd '$KFW_DIR' && '$KFW_BIN' vm exec '$vmid' 'test ! -f /usr/local/Kobo/imageformats/libnm.so && test ! -f /usr/local/Kobo/imageformats/libndb.so')"
        else
            echo "FAIL: [$FW] NickelMenu uninstall trigger/reboot"
            fails=$((fails + 1))
        fi
    else
        echo "FAIL: [$FW] copy/reboot NickelDBus alongside NickelMenu"
        fails=$((fails + 1))
    fi
else
    echo "FAIL: [$FW] start with NickelMenu"
    fails=$((fails + 1))
fi

(cd "$KFW_DIR" && "$KFW_BIN" vm stop "$vmid") >/dev/null 2>&1

echo "coinstall-test: $fails failed checks"
[ "$fails" = 0 ]
