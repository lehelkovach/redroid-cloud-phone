#!/usr/bin/env bash
# run-camera-phone.sh: start one camera phone container. DRAFT, NOT RUN.
#
#   IMAGE=oslo/redroid:14-cam-gapps K=0 ADB_PORT=5555 ./run-camera-phone.sh
#   RGBA_PREVIEW=1 ...   # turn on the UNVERIFIED preview patch (O3)
#
# Phone K owns /dev/video<BASE+2K> (back, camera id 0) and /dev/video<BASE+2K+1>
# (front, camera id 1). Redroid needs --privileged, and a privileged container
# sees every host /dev/video*, so --device does not isolate; the per-phone
# config's <ignore> list does (droidpool e9c0090).
set -euo pipefail
IMAGE=${IMAGE:?image tag}; K=${K:-0}; BASE=${BASE:-20}; ADB_PORT=${ADB_PORT:-5555}
NAME=${NAME:-camphone-$K}; DATA=${DATA:-/var/lib/oslo-camphone/$NAME}
BACK=$((BASE + 2 * K)); FRONT=$((BACK + 1))
CFGDIR=${CFGDIR:-/var/lib/oslo-camphone/camcfg}; CFG=$CFGDIR/$NAME.xml
mkdir -p "$CFGDIR" "$DATA"
for n in $BACK $FRONT; do [ -c /dev/video$n ] || { echo "/dev/video$n missing: run setup-v4l2loopback.sh"; exit 1; }; done

ignore=""
for d in /dev/video*; do
    n=${d#/dev/video}; [[ "$n" =~ ^[0-9]+$ ]] || continue
    [ "$n" = "$BACK" ] || [ "$n" = "$FRONT" ] || ignore+="<id>$n</id>"
done
cat > "$CFG" <<XML
<ExternalCamera>
    <Provider>
        <CameraIdOffset>-$BACK</CameraIdOffset>
        <ignore>$ignore</ignore>
    </Provider>
    <Device>
        <MaxJpegBufferSize bytes="3145728"/>
        <NumVideoBuffers count="4"/>
        <NumStillBuffers count="2"/>
        <FpsList>
            <Limit width="640" height="480" fpsBound="30.0"/>
            <Limit width="1280" height="720" fpsBound="30.0"/>
        </FpsList>
        <Orientation degree="${ORIENTATION:-0}"/>
    </Device>
</ExternalCamera>
XML

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --privileged --name "$NAME" \
    -p "${ADB_PORT}:5555" \
    -v "$DATA:/data" \
    -v "$CFG:/vendor/etc/external_camera_config.xml:ro" \
    --device "/dev/video$BACK" --device "/dev/video$FRONT" \
    "$IMAGE" \
    androidboot.redroid_gpu_mode=${GPU_MODE:-guest} \
    androidboot.redroid_width=${REDROID_WIDTH:-1280} \
    androidboot.redroid_height=${REDROID_HEIGHT:-720} \
    androidboot.redroid_fps=${REDROID_FPS:-30} \
    androidboot.redroid_dpi=${REDROID_DPI:-240} \
    androidboot.use_memfd=true \
    ro.vendor.camera.ext.facing.$BACK=back \
    ro.vendor.camera.ext.facing.$FRONT=front \
    ro.vendor.camera.ext.rgba_preview=${RGBA_PREVIEW:-0}
# docker run replaces the image CMD only; the ENTRYPOINT (/init qemu=1
# androidboot.hardware=redroid, plus ro.setupwizard.mode=DISABLED when built by
# build-gapps-image.sh) is kept and these arguments are appended.
echo "started $NAME: adb connect 127.0.0.1:$ADB_PORT; back=/dev/video$BACK front=/dev/video$FRONT; config $CFG"
