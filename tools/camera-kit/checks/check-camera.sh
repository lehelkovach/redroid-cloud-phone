#!/usr/bin/env bash
# check-camera.sh: pass/fail checks 1 and 4 (registration, facing, features). DRAFT, NOT RUN.
#
#   ADB=127.0.0.1:5555 ./check-camera.sh            # expects 2 cameras: back + front
#   EXPECT=1 ADB=... ./check-camera.sh               # single-node phone
# Exit 0 = all pass, 1 = a check failed.
set -uo pipefail
ADB=${ADB:?host:port}; EXPECT=${EXPECT:-2}
a() { adb -s "$ADB" shell "$@" 2>/dev/null | tr -d '\r'; }
fail=0; ok() { echo "PASS $*"; }; bad() { echo "FAIL $*"; fail=1; }

adb connect "$ADB" >/dev/null 2>&1
[ "$(a getprop sys.boot_completed)" = 1 ] || { echo "FAIL not booted"; exit 1; }

echo "-- props / nodes"
a getprop | grep -E 'ro.vendor.camera.ext|ro.build.id|ro.build.version.security_patch' | sed 's/^/   /'
a ls -l /dev/video* | sed 's/^/   /'

echo "-- provider"
a ps -A -o USER,NAME | grep -q 'camera.provider-V1-external-service' \
    && ok "external camera provider running" || bad "external camera provider not running"

echo "-- dumpsys media.camera"
D=$(a dumpsys media.camera)
n=$(echo "$D" | sed -n 's/.*Number of camera devices: \([0-9]*\).*/\1/p' | head -1)
[ "${n:-0}" = "$EXPECT" ] && ok "camera devices = $n" || bad "camera devices = ${n:-?}, expected $EXPECT"
n1=$(echo "$D" | sed -n 's/.*Number of public camera devices visible to API1: \([0-9]*\).*/\1/p' | head -1)
echo "   API1-visible: ${n1:-?}"
# android.lens.facing in each device's static metadata. The dump prints the enum
# name (FRONT/BACK/EXTERNAL) or the number (0/1/2) depending on the metadata
# printer; accept both.
facings=$(echo "$D" | grep -A2 'android.lens.facing' | grep -oE 'FRONT|BACK|EXTERNAL|\[ *[0-2] *\]' \
          | sed -E 's/\[ *0 *\]/FRONT/; s/\[ *1 *\]/BACK/; s/\[ *2 *\]/EXTERNAL/' | sort | tr '\n' ' ')
echo "   lens.facing values: ${facings:-none found}"
if [ "$EXPECT" = 2 ]; then
    [ "$facings" = "BACK FRONT " ] && ok "one BACK and one FRONT" || bad "facings '$facings', expected 'BACK FRONT'"
fi
echo "$D" | grep -E 'Device [0-9]+ maps to' | sed 's/^/   /'

echo "-- features (Play filtering, CameraX validator)"
F=$(a pm list features)
for f in android.hardware.camera android.hardware.camera.front android.hardware.camera.any; do
    echo "$F" | grep -qx "feature:$f" && ok "feature $f" || bad "feature $f missing"
done

echo "-- HAL log (last 40 lines)"
a logcat -d -s ExtCamPrvdr ExtCamDev ExtCamDevSsn ExtCamUtl CameraService 2>/dev/null | tail -40 | sed 's/^/   /'
exit $fail
