#!/usr/bin/env bash
# apply-oslo-camera.sh: our additions on top of droidpool's three camera scripts.
#
#   apply-oslo-camera.sh <AOSP-SRC>            # run AFTER droidpool's apply-*.sh
#   OSLO_RGBA_PREVIEW=0 apply-oslo-camera.sh <AOSP-SRC>   # skip the UNVERIFIED preview patch
#
# DRAFT. Not compiled, not run on a device. What was checked: every anchor below
# was found exactly once, and the script applied cleanly, on AOSP
# hardware/interfaces at android-14.0.0_r45 (the tag the published
# redroid/redroid:14.0.0-latest arm64 image was built from) after droidpool's
# scripts, plus device_redroid 6321a20 and vendor_redroid 1686c18. The anchors
# are also present at android-14.0.0_r2 and _r75.
#
# Same style as droidpool (anchor + assert + idempotent) so a moved anchor fails
# loudly instead of patching the wrong place.
#
#   O1  HAL: LENS_FACING and SENSOR_ORIENTATION per /dev/videoN from sysprops
#       ro.vendor.camera.ext.facing.<N> = back|front|external
#       ro.vendor.camera.ext.orientation.<N> = 0|90|180|270
#       (fallbacks: ro.vendor.camera.ext.facing / .orientation, then upstream).
#       Redroid's init accepts ro.* as container arguments (redroid-patches
#       system/core 0002-allow-override-ro.-prop), set before build.prop loads.
#   O2  HAL: munmap the droidpool pre-mapped V4L2 buffers with the length they
#       were mapped with (droidpool unmaps with mMaxV4L2BufferSize).
#   O3  HAL (UNVERIFIED, gated by ro.vendor.camera.ext.rgba_preview=1):
#       IMPLEMENTATION_DEFINED streams with GPU/composer usage and no encoder
#       usage are overridden to RGBA_8888 instead of YCBCR_420_888, and the
#       output thread writes RGBA with libyuv::I420ToABGR. Aim: on-screen
#       preview on GPU-less hosts. See the report, question 6.
#   O4  device/redroid: back + front camera feature XMLs, an init fragment that
#       opens /dev/video* to the camera group before the provider starts, and a
#       two-node external_camera_config.xml default.
set -euo pipefail
SRC=${1:?usage: apply-oslo-camera.sh <AOSP-SRC>}
HERE=$(cd "$(dirname "$0")" && pwd)
D="$SRC/hardware/interfaces/camera/device/default"
DEV="$SRC/device/redroid"
for f in "$D/ExternalCameraDevice.cpp" "$D/ExternalCameraDeviceSession.cpp" "$D/ExternalCameraDeviceSession.h" "$DEV/redroid.mk"; do
  [ -f "$f" ] || { echo "missing $f"; exit 1; }
done
grep -q 'mV4l2PremapAddrs' "$D/ExternalCameraDeviceSession.h" \
  || { echo "run droidpool's apply-camera-hal-fix.sh first"; exit 1; }

# ---------------------------------------------------------------- O1 facing
if grep -q 'extCamProp' "$D/ExternalCameraDevice.cpp"; then
  echo "  [O1] facing/orientation: already applied"
else
python3 - "$D/ExternalCameraDevice.cpp" <<'PY'
import io, sys
p = sys.argv[1]; s = io.open(p, encoding='utf-8').read()
inc_anchor = '#include <regex>\n'
assert s.count(inc_anchor) == 1, 'regex include anchor not found'
s = s.replace(inc_anchor, inc_anchor + '#include <cutils/properties.h>  // oslo: per-node facing\n')

helper_anchor = 'std::string ExternalCameraDevice::kDeviceVersion = "1.1";\n'
assert s.count(helper_anchor) == 1, 'kDeviceVersion anchor not found'
helper = helper_anchor + r'''
namespace {
// oslo/redroid: read ro.vendor.camera.ext.<key>.<N> for /dev/video<N>, then
// ro.vendor.camera.ext.<key>; empty string when neither is set.
std::string extCamProp(const std::string& devicePath, const char* key) {
    char value[PROPERTY_VALUE_MAX] = {0};
    std::smatch sm;
    if (std::regex_match(devicePath, sm, kDevicePathRE)) {
        std::string k = std::string("ro.vendor.camera.ext.") + key + "." + sm[1].str();
        if (property_get(k.c_str(), value, "") > 0) return value;
    }
    std::string k = std::string("ro.vendor.camera.ext.") + key;
    if (property_get(k.c_str(), value, "") > 0) return value;
    return "";
}
}  // namespace
'''
s = s.replace(helper_anchor, helper)

f_old = '''    const uint8_t facing = ANDROID_LENS_FACING_EXTERNAL;
    UPDATE(ANDROID_LENS_FACING, &facing, 1);
'''
f_new = '''    // oslo/redroid: facing per node from sysprop; upstream hard-codes EXTERNAL,
    // which CameraX DEFAULT_BACK/FRONT selectors and getUserMedia facingMode
    // never match. Unset -> EXTERNAL (upstream behaviour).
    uint8_t facing = ANDROID_LENS_FACING_EXTERNAL;
    {
        const std::string f = extCamProp(mDevicePath, "facing");
        if (f == "back") facing = ANDROID_LENS_FACING_BACK;
        else if (f == "front") facing = ANDROID_LENS_FACING_FRONT;
    }
    UPDATE(ANDROID_LENS_FACING, &facing, 1);
'''
assert s.count(f_old) == 1, 'LENS_FACING_EXTERNAL anchor not found'
s = s.replace(f_old, f_new)

o_old = '''    const int32_t orientation = mCfg.orientation;
    UPDATE(ANDROID_SENSOR_ORIENTATION, &orientation, 1);
'''
o_new = '''    // oslo/redroid: per-node override, else the config's <Orientation>.
    int32_t orientation = mCfg.orientation;
    {
        const std::string o = extCamProp(mDevicePath, "orientation");
        if (o == "0" || o == "90" || o == "180" || o == "270") orientation = std::stoi(o);
    }
    UPDATE(ANDROID_SENSOR_ORIENTATION, &orientation, 1);
'''
assert s.count(o_old) == 1, 'SENSOR_ORIENTATION anchor not found'
s = s.replace(o_old, o_new)
io.open(p, 'w', encoding='utf-8').write(s)
print("  [O1] facing/orientation: per-node sysprops added")
PY
fi

# ---------------------------------------------------------------- O2 munmap length
if grep -q 'mV4l2PremapLens' "$D/ExternalCameraDeviceSession.h"; then
  echo "  [O2] premap lengths: already applied"
else
python3 - "$D/ExternalCameraDeviceSession.h" "$D/ExternalCameraDeviceSession.cpp" <<'PY'
import io, sys
hp, cp = sys.argv[1], sys.argv[2]
h = io.open(hp, encoding='utf-8').read()
a = '    std::vector<void*> mV4l2PremapAddrs;\n'
assert h.count(a) == 1, 'droidpool mV4l2PremapAddrs member not found'
h = h.replace(a, a + '    std::vector<size_t> mV4l2PremapLens;  // oslo: length each premap used\n')
io.open(hp, 'w', encoding='utf-8').write(h)
c = io.open(cp, encoding='utf-8').read()
a1 = '        mV4l2PremapAddrs.push_back(premapAddr);\n'
assert c.count(a1) == 1, 'droidpool push_back anchor not found'
c = c.replace(a1, a1 + '        mV4l2PremapLens.push_back(buffer.length);\n')
a2 = '''    for (void* addr : mV4l2PremapAddrs) {
        munmap(addr, mMaxV4L2BufferSize);
    }
    mV4l2PremapAddrs.clear();
'''
b2 = '''    for (size_t k = 0; k < mV4l2PremapAddrs.size(); k++) {
        munmap(mV4l2PremapAddrs[k], k < mV4l2PremapLens.size() ? mV4l2PremapLens[k]
                                                                : mMaxV4L2BufferSize);
    }
    mV4l2PremapAddrs.clear();
    mV4l2PremapLens.clear();
'''
assert c.count(a2) == 1, 'droidpool munmap loop not found'
c = c.replace(a2, b2)
io.open(cp, 'w', encoding='utf-8').write(c)
print("  [O2] premap lengths: munmap uses the mapped length")
PY
fi

# ---------------------------------------------------------------- O3 RGBA preview (UNVERIFIED)
if [ "${OSLO_RGBA_PREVIEW:-1}" != "1" ]; then
  echo "  [O3] RGBA preview: skipped (OSLO_RGBA_PREVIEW=0)"
elif grep -q 'oslo: RGBA preview' "$D/ExternalCameraDeviceSession.cpp"; then
  echo "  [O3] RGBA preview: already applied"
else
python3 - "$D/ExternalCameraDeviceSession.cpp" <<'PY'
import io, sys
p = sys.argv[1]; c = io.open(p, encoding='utf-8').read()
inc = '#include <sys/mman.h>\n'
assert c.count(inc) == 1, 'sys/mman.h include (from droidpool) not found'
c = c.replace(inc, inc + '#include <cutils/properties.h>  // oslo: RGBA preview switch\n')

old = '''            case PixelFormat::IMPLEMENTATION_DEFINED:
                // Implementation Defined
                // This should look at the Stream's dataspace flag to determine the format or leave
                // it as is if the rest of the system knows how to handle a private format. To keep
                // this HAL generic, this is being overridden to YUV420
                out[i].overrideFormat = PixelFormat::YCBCR_420_888;
'''
new = '''            case PixelFormat::IMPLEMENTATION_DEFINED: {
                // Implementation Defined
                // This should look at the Stream's dataspace flag to determine the format or leave
                // it as is if the rest of the system knows how to handle a private format. To keep
                // this HAL generic, this is being overridden to YUV420
                out[i].overrideFormat = PixelFormat::YCBCR_420_888;
                // oslo: RGBA preview. On redroid guest-GPU hosts YUV gralloc buffers may not
                // render through ANGLE/SwiftShader; a stream a GPU or the composer will consume,
                // and no encoder will, gets RGBA_8888 instead. UNVERIFIED; off unless
                // ro.vendor.camera.ext.rgba_preview=1.
                const int64_t u = static_cast<int64_t>(in_requestedConfiguration.streams[i].usage);
                const int64_t gpuUse = static_cast<int64_t>(BufferUsage::GPU_TEXTURE) |
                                       static_cast<int64_t>(BufferUsage::COMPOSER_OVERLAY);
                const int64_t encUse = static_cast<int64_t>(BufferUsage::VIDEO_ENCODER);
                if (property_get_bool("ro.vendor.camera.ext.rgba_preview", false) &&
                    (u & gpuUse) != 0 && (u & encUse) == 0) {
                    out[i].overrideFormat = PixelFormat::RGBA_8888;
                }
'''
assert c.count(old) == 1, 'IMPLEMENTATION_DEFINED override anchor not found'
c = c.replace(old, new)
old2 = '''                mStreamMap[in_requestedConfiguration.streams[i].id].format = out[i].overrideFormat;
                break;
            default:
'''
new2 = '''                mStreamMap[in_requestedConfiguration.streams[i].id].format = out[i].overrideFormat;
                break;
            }
            default:
'''
assert c.count(old2) == 1, 'override break anchor not found'
c = c.replace(old2, new2)

old3 = '''            default:
                lk.unlock();
                return onDeviceError("%s: unknown output format %x", __FUNCTION__, halBuf.format);
'''
new3 = '''            case PixelFormat::RGBA_8888: {
                // oslo: RGBA preview (see configureStreams). UNVERIFIED.
                IMapper::Rect outRect{0, 0, static_cast<int32_t>(halBuf.width),
                                      static_cast<int32_t>(halBuf.height)};
                uint8_t* dst = static_cast<uint8_t*>(sHandleImporter.lock(
                        *(halBuf.bufPtr), static_cast<uint64_t>(halBuf.usage), outRect));
                if (dst == nullptr) {
                    lk.unlock();
                    return onDeviceError("%s: lock RGBA buffer failed", __FUNCTION__);
                }
                YCbCrLayout cropAndScaled;
                int ret = cropAndScaleLocked(mYu12Frame, Size{halBuf.width, halBuf.height},
                                             &cropAndScaled);
                if (ret != 0) {
                    sHandleImporter.unlock(*(halBuf.bufPtr));
                    lk.unlock();
                    return onDeviceError("%s: crop and scale failed!", __FUNCTION__);
                }
                // gralloc.redroid allocates RGBA with stride = align(width, 2) pixels and
                // redroid has no mapper 4, so the stride cannot be queried here.
                const int dstStride = static_cast<int>(((halBuf.width + 1) & ~1u) * 4);
                ret = libyuv::I420ToABGR(  // libyuv ABGR == bytes R,G,B,A == RGBA_8888
                        static_cast<uint8_t*>(cropAndScaled.y), cropAndScaled.yStride,
                        static_cast<uint8_t*>(cropAndScaled.cb), cropAndScaled.cStride,
                        static_cast<uint8_t*>(cropAndScaled.cr), cropAndScaled.cStride, dst,
                        dstStride, halBuf.width, halBuf.height);
                int relFence = sHandleImporter.unlock(*(halBuf.bufPtr));
                if (relFence >= 0) {
                    halBuf.acquireFence = relFence;
                }
                if (ret != 0) {
                    lk.unlock();
                    return onDeviceError("%s: I420ToABGR failed %d", __FUNCTION__, ret);
                }
            } break;
            default:
                lk.unlock();
                return onDeviceError("%s: unknown output format %x", __FUNCTION__, halBuf.format);
'''
assert c.count(old3) == 1, 'unknown output format anchor not found'
c = c.replace(old3, new3)
io.open(p, 'w', encoding='utf-8').write(c)
print("  [O3] RGBA preview: added (UNVERIFIED, gated by ro.vendor.camera.ext.rgba_preview)")
PY
fi

# ---------------------------------------------------------------- O4 device/redroid
install -m 644 "$HERE/external_camera_config.xml" "$DEV/external_camera_config.xml"   # overrides droidpool's default
install -m 644 "$HERE/init.camera-ext.rc" "$DEV/init.camera-ext.rc"
install -m 755 "$HERE/camera-ext-nodes.sh" "$DEV/camera-ext-nodes.sh"
if grep -q 'oslo: camera features' "$DEV/redroid.mk"; then
  echo "  [O4] redroid.mk: already applied"
else
  cat >> "$DEV/redroid.mk" <<'MK'

# oslo: camera features. android.hardware.camera (back) and .front, so Play does
# not filter apps that require a camera and CameraX's validator finds the
# facings it is told exist. Pair with ro.vendor.camera.ext.facing.<N>.
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.camera.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.camera.xml \
    frameworks/native/data/etc/android.hardware.camera.front.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.camera.front.xml \
    $(LOCAL_PATH)/init.camera-ext.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/init.camera-ext.rc \
    $(LOCAL_PATH)/camera-ext-nodes.sh:$(TARGET_COPY_OUT_VENDOR)/bin/camera-ext-nodes.sh

# oslo: defaults for a two-node phone (/dev/video20 back, /dev/video21 front).
# Container arguments ro.vendor.camera.ext.*=... override these.
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.camera.ext.facing.20=back \
    ro.vendor.camera.ext.facing.21=front
MK
  echo "  [O4] redroid.mk: features, init fragment, default props"
fi
echo "done: oslo camera additions applied to $SRC"
