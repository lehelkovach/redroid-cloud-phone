#!/system/bin/sh
# oslo: give the external camera HAL (user cameraserver, group camera) access
# to every v4l2 node in this container. Which nodes it may USE is decided by the
# <ignore> list in /vendor/etc/external_camera_config.xml, not by these modes.
for n in /dev/video*; do
    [ -c "$n" ] || continue
    chown root:camera "$n"
    chmod 0660 "$n"
done
exit 0
