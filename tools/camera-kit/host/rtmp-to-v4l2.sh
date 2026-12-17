#!/usr/bin/env bash
# rtmp-to-v4l2.sh: feed one v4l2loopback node as MJPEG. DRAFT, NOT RUN.
#
#   ./rtmp-to-v4l2.sh /dev/video20 rtmp://127.0.0.1/live/back      # OBS -> nginx-rtmp -> node
#   ./rtmp-to-v4l2.sh /dev/video21 --test-pattern green            # for the checks
#   FPS=15 SIZE=1280x720 ./rtmp-to-v4l2.sh ...
#
# Must be MJPEG: the AOSP external camera HAL accepts only V4L2_PIX_FMT_MJPEG
# and Z16 (kSupportedFourCCs in ExternalCameraDevice.cpp) and drops a node that
# offers anything else, which is the shape of redroid-doc#178.
# Start the feed BEFORE the phone container, or rescan afterwards
# (adb shell setprop vendor.camera.ext.rescan 1): the HAL drops a node that has
# no format yet and only rescans when restarted.
# Restarts ffmpeg when the source drops. Credentials in the URL are never logged.
set -euo pipefail
DEV=${1:?/dev/videoN}; SRC=${2:?rtmp://... or --test-pattern <color>}
FPS=${FPS:-15}; SIZE=${SIZE:-1280x720}
W=${SIZE%x*}; H=${SIZE#*x}
safe() { echo "$1" | sed -E 's#(://)[^/@]+@#\1***@#; s#\?.*##'; }

if [ "$SRC" = "--test-pattern" ]; then
    COLOR=${3:-blue}
    INPUT=(-re -f lavfi -i "color=c=${COLOR}:s=${SIZE}:r=${FPS}")
    VF="drawtext=text='$(basename "$DEV") %{localtime\:%T}':fontsize=64:fontcolor=white:x=40:y=40,format=yuvj420p"
    LABEL="test pattern ${COLOR}"
else
    INPUT=(-rw_timeout 10000000 -i "$SRC")
    VF="scale=${W}:${H}:force_original_aspect_ratio=decrease,pad=${W}:${H}:(ow-iw)/2:(oh-ih)/2,fps=${FPS},format=yuvj420p"
    LABEL="$(safe "$SRC")"
fi

set_fps() {
    # v4l2loopback-ctl argument order differs between releases (0.12 script vs
    # the later C tool); try both. Optional when fpsBound in the config is >= 30.
    v4l2loopback-ctl set-fps "$DEV" "$FPS" >/dev/null 2>&1 \
      || v4l2loopback-ctl set-fps "$FPS" "$DEV" >/dev/null 2>&1 \
      || echo "warn: set-fps failed on $DEV (fine while fpsBound >= device fps)"
}

echo "feeding $DEV from $LABEL at ${SIZE}@${FPS} (MJPEG)"
first=1
while true; do
    ffmpeg -hide_banner -loglevel warning -nostdin "${INPUT[@]}" \
        -vf "$VF" -c:v mjpeg -q:v 5 -f v4l2 "$DEV" &
    pid=$!
    if [ $first = 1 ]; then sleep 2; set_fps; v4l2-ctl -d "$DEV" --list-formats 2>/dev/null | grep -i mjpg || true; first=0; fi
    wait $pid || true
    echo "ffmpeg exited; restarting in 2 s"; sleep 2
done
