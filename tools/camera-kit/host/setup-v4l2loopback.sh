#!/usr/bin/env bash
# setup-v4l2loopback.sh: host side, OCI A1 (Ubuntu 24.04, aarch64). DRAFT, NOT RUN.
# Creates 2 v4l2loopback nodes per phone: /dev/video<BASE+2k> (back) and
# /dev/video<BASE+2k+1> (front), k = 0..PHONES-1.
#
#   sudo PHONES=2 BASE=20 ./setup-v4l2loopback.sh          # load now
#   sudo PHONES=2 BASE=20 PERSIST=1 ./setup-v4l2loopback.sh  # also at boot
#
# Parameters from droidpool's field notes (deploy/node/setup-node.sh, commits
# f5fb958 and e89c255):
#   exclusive_caps=0 for EVERY node (it is an array parameter): with 1, a node
#     drops both capture and output caps after one use and only a module reload
#     recovers it.
#   max_buffers=8: the default 2 fails the HAL's VIDIOC_REQBUFS of 4.
# Kernel 6.17 (oracle): Ubuntu 24.04 ships v4l2loopback as DKMS (0.12.7 series);
# whether it builds against 6.17 is NOT verified (a 6.16 build failure was fixed
# in 0.12.7-2ubuntu5.1). If DKMS fails, build upstream v4l2loopback from source
# against linux-headers-$(uname -r).
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }
PHONES=${PHONES:-1}; BASE=${BASE:-20}
n=$((PHONES * 2))
nrs=""; labels=""; ex=""
for i in $(seq 0 $((n - 1))); do
    nr=$((BASE + i)); side=$([ $((i % 2)) -eq 0 ] && echo back || echo front)
    nrs+="${nrs:+,}$nr"; labels+="${labels:+,}oslo-cam$((i / 2))-$side"; ex+="${ex:+,}0"
done

if ! modinfo v4l2loopback >/dev/null 2>&1; then
    echo "v4l2loopback not available; installing DKMS package + headers"
    apt-get update -qq
    apt-get install -y -qq "linux-headers-$(uname -r)" v4l2loopback-dkms v4l2loopback-utils
fi
command -v v4l2loopback-ctl >/dev/null || apt-get install -y -qq v4l2loopback-utils
command -v ffmpeg >/dev/null || apt-get install -y -qq ffmpeg
command -v v4l2-ctl >/dev/null || apt-get install -y -qq v4l-utils
modinfo v4l2loopback | grep -E '^(version|vermagic):'

OPTS="devices=$n video_nr=$nrs card_label=$labels exclusive_caps=$ex max_buffers=8"
modprobe -r v4l2loopback 2>/dev/null || true
# shellcheck disable=SC2086
modprobe v4l2loopback $OPTS
if [ "${PERSIST:-0}" = 1 ]; then
    echo "options v4l2loopback $OPTS" > /etc/modprobe.d/oslo-v4l2loopback.conf
    echo v4l2loopback > /etc/modules-load.d/oslo-v4l2loopback.conf
fi
# Host-side mode is not what the container sees (droidpool f5fb958); the image
# fixes modes at boot (init.camera-ext.rc). 0666 here lets the host feed run
# as a non-root user.
for i in $(seq 0 $((n - 1))); do chmod 0666 "/dev/video$((BASE + i))"; done
ls -l /dev/video* | sed 's/^/  /'
