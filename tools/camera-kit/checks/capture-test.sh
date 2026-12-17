#!/usr/bin/env bash
# capture-test.sh: pass/fail check 2 (JPEG capture from each camera) and the
# preview observation. DRAFT, NOT RUN.
#
# Uses Open Camera (F-Droid, net.sourceforge.opencamera, GPL, Camera2 API).
# Pin its APK by version + SHA-256 from F-Droid's index, the way
# scripts/real-app-smoke.py pins its apps; this kit does not invent a hash.
#
# Feeds for this test: back = solid blue, front = solid green
#   host/rtmp-to-v4l2.sh /dev/video20 --test-pattern blue
#   host/rtmp-to-v4l2.sh /dev/video21 --test-pattern green
#
#   ADB=127.0.0.1:5555 APK=/path/OpenCamera.apk ./capture-test.sh
set -uo pipefail
ADB=${ADB:?host:port}; APK=${APK:-}; OUT=${OUT:-$(mktemp -d)}
PKG=net.sourceforge.opencamera
a() { adb -s "$ADB" "$@"; }
fail=0
[ -n "$APK" ] && a install -r -g "$APK" >/dev/null
a shell pm grant $PKG android.permission.CAMERA 2>/dev/null
a shell pm grant $PKG android.permission.WRITE_EXTERNAL_STORAGE 2>/dev/null

mean_rgb() {  # one-pixel average of an image, "R G B"
    ffmpeg -v error -i "$1" -vf scale=1:1 -f rawvideo -pix_fmt rgb24 - | od -An -tu1 | tr -s ' ' | sed 's/^ //'
}

shoot() {  # $1 = label
    a shell rm -rf /sdcard/DCIM/OpenCamera >/dev/null 2>&1
    a shell am force-stop $PKG; a shell am start -W -n $PKG/.MainActivity >/dev/null
    sleep 4
    a exec-out screencap -p > "$OUT/$1-preview.png"   # preview observation (check 4)
    if [ "$1" = front ]; then
        echo "   switch to the front camera in the app (tap the switch-camera control,"
        echo "   e.g. via the Control API tap_label), then press Enter"; read -r _
        sleep 2; a exec-out screencap -p > "$OUT/$1-preview.png"
    fi
    a shell input keyevent KEYCODE_VOLUME_DOWN   # Open Camera default: volume key = take photo
    sleep 4
    f=$(a shell ls /sdcard/DCIM/OpenCamera/ 2>/dev/null | tr -d '\r' | grep -i jpg | tail -1)
    [ -n "$f" ] || { echo "FAIL $1: no JPEG written"; fail=1; return; }
    a pull "/sdcard/DCIM/OpenCamera/$f" "$OUT/$1.jpg" >/dev/null
    dims=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$OUT/$1.jpg")
    rgb=$(mean_rgb "$OUT/$1.jpg"); prev=$(mean_rgb "$OUT/$1-preview.png")
    echo "   $1: jpeg $dims mean RGB [$rgb], preview screenshot mean RGB [$prev]"
}
shoot back;  read -r R G B <<<"$(mean_rgb "$OUT/back.jpg" 2>/dev/null || echo 0 0 0)"
[ "${B:-0}" -gt $(( ${R:-0} + 40 )) ] && [ "${B:-0}" -gt $(( ${G:-0} + 40 )) ] \
    && echo "PASS back JPEG is the blue feed" || { echo "FAIL back JPEG is not the blue feed"; fail=1; }
shoot front; read -r R G B <<<"$(mean_rgb "$OUT/front.jpg" 2>/dev/null || echo 0 0 0)"
[ "${G:-0}" -gt $(( ${R:-0} + 40 )) ] && [ "${G:-0}" -gt $(( ${B:-0} + 40 )) ] \
    && echo "PASS front JPEG is the green feed" || { echo "FAIL front JPEG is not the green feed"; fail=1; }
echo "Preview (check 4) is recorded, not failed: look at $OUT/*-preview.png."
echo "A black/garbled viewfinder with a correct JPEG = the GPU-less preview gap;"
echo "rerun the phone with RGBA_PREVIEW=1 (patch O3) and compare."
echo "Also read the drawtext clock in $OUT/*.jpg against the host clock (lag)."
echo "files: $OUT"; exit $fail
