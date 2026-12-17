# Redroid 14 camera: build plan from droidpool's patches (follow-up)

- **Date:** 2026-12-17
- **Asked by:** the founder
- **Question:** Read the third-party patches in detail and settle the open questions from [2026-11-21-redroid-virtual-camera-research.md](2026-11-21-redroid-virtual-camera-research.md): exactly what droidpool changes and how solid its evidence is; how to get front and back facing and two cameras; whether GApps carries over to 14; what build machine is needed and whether a partial build helps; and why preview fails without a GPU. The deliverable is a build kit that has not been run.
- **Scope:**
  - **droidpool:** `fancyCachier/droidpool`, read in full at `498d275` (68 commits, 2026-09-03 to 09-11): patch scripts, build scripts, node scripts, `internal/node/camera.go`, docs, and the commit messages.
  - **Redroid sources:**
    - `remote-android` `platform_manifests@redroid-14.0.0_r2`, `local_manifests@14.0.0`, `redroid-patches@a5c70c0`, `device_redroid@redroid-14.0.0` (`6321a20`), `vendor_redroid@master` (`1686c18`), `redroid-doc` builder docs;
    - `build.prop` and image config of the published `redroid/redroid:14.0.0-latest` arm64 image.
  - **AOSP, from gitiles:**
    - `hardware/interfaces` camera device, provider and HandleImporter, plus the gralloc0 mapper and allocator passthrough, at `android-14.0.0_r2`, `_r45` and `_r75`;
    - `frameworks/av` CameraService, CameraProviderManager and AidlCamera3Device at `_r2`;
    - `external/swiftshader` AHB import at `_r2`.
  - **GApps:** `MindTheGapps/vendor_gapps@upsilon` and the tags of `MindTheGapps/14.0.0-arm64`.
  - **Not done:** nothing was built, compiled, booted, or run on a phone or a host. droidpool's GitHub issues were not read (this sandbox's GitHub API access does not cover that repo).
- **Method:**
  - Cloned the repos with `git` and read them.
  - Fetched single AOSP files from gitiles.
  - Streamed the published 14 image's one layer from `mirror.gcr.io` and extracted `build.prop`.
  - Copied the relevant AOSP and Redroid files into a scratch tree and ran droidpool's three scripts plus our new script on it, at r45, r2 and r75. This checks that every anchor is found and that the scripts apply. It does **not** check that the result compiles.
  - Anything marked "unverified" is a reading of source, not a result.
- **Verdict:** Still **try**, and the plan is now concrete.
  - **One image:** a single Redroid 14 image with GApps and back and front cameras looks achievable with:
    - droidpool's 7 fixes;
    - 4 small additions of ours: per-node facing/orientation sysprops, an unmap-length fix, feature XMLs plus node permissions, and a preview patch that is off by default;
    - our existing GApps layering script, unchanged.
  - **Scope of the changes:** every change is on the vendor side.
  - **Build tag:** the published 14 arm64 image is AOSP `android-14.0.0_r45` with 32-bit support. Build that tag, so our image matches what upstream ships and the vendor-only fallback stays possible.
  - **Evidence:** droidpool's evidence is real but narrow.
    - It covers one camera with EXTERNAL facing, on RK3588 boards (not Ampere).
    - The image had no GApps and was 64-bit only.
    - JPEG and YUV capture work; on-screen preview does not.
  - **Preview:** probably fixable in the HAL, not in gralloc.
    - The HAL already turns preview buffers into YUV.
    - Redroid's own video path avoids YUV buffers for display.
    - Our O3 patch sends RGBA instead. It is unverified.
  - **Smallest decisive experiment:**
    - Experiment 0: a free host check on one A1 host.
    - Experiment 1: one full build on an x86_64 machine with 64 GB RAM and 400+ GB SSD, then the 5 checks in the kit.
- **Follow-up:**
  - Draft kit (not run): `camera-kit/` in this session's scratchpad. Its README has the steps and checks. Move it into the repo under `docker/` or `scripts/` once Experiment 1 passes.
  - Renting the build machine needs the founder's yes.
  - The index row in `.AGENT/reports/README.md` was not added here: another session is editing this repository.

## 1. droidpool in detail

**What it is.** A Go control plane for a pool of Redroid devices, MIT licensed. It runs on Orange Pi 5B boards (RK3588S, Mali-G610, `6.1.0-1025-rockchip` kernel), all in guest GPU mode (`docs/2026-09-06-gpu-host-spike.md`). Commits are co-authored with Claude models.

**Manifest and build.** From `device/redroid-build/` (commit `2b2a649`):

- **Source:** `repo init -u https://github.com/remote-android/platform_manifests.git -b redroid-14.0.0_r2`, with no local manifests. That branch's head is `cf9f981` (2023-10-05). It pins AOSP `refs/tags/android-14.0.0_r2` and swaps in Redroid's forks of 10 projects (`external/selinux`, `minijail`, `frameworks/av`, `frameworks/native`, `system/{bpf,core,libhwbinder,libvintf,netd,vold}`).
- **Floating projects:** it tracks `device_redroid` on branch `redroid-14.0.0` and `vendor_redroid` on `master`, and does **not** pin them. At build time those resolved to `6321a20` (2025-06-26) and `1686c18` (2025-06-24), the tips then and now.
- **Build:** `lunch redroid_arm64_only-userdebug` (64-bit only), then `m -j40` on a 56-core x86 host.
- **Packaging:** `mkimg.sh` loop-mounts `system.img` and `vendor.img`, then runs `tar --xattrs ... | docker import --platform linux/arm64 -c 'ENTRYPOINT ["/init", "androidboot.hardware=redroid"]'`. The published images also pass `qemu=1`; theirs does not.

**Image patches.** Three idempotent scripts in `device/redroid-patches/`. Each finds an anchor and asserts it occurs exactly once.

| Script | Repo / files | Change |
|---|---|---|
| `apply-camera.sh` | `device/redroid/redroid.mk` | Appends `PRODUCT_PACKAGES += android.hardware.camera.provider-V1-external-service` and copies files into vendor: `frameworks/native/data/etc/android.hardware.camera.external.xml` to `etc/permissions/`, plus `external_camera_config.xml` and `media_profiles_V1_0.xml` to `etc/`. |
| | `device/redroid/manifest.xml` | Adds the AIDL HAL `android.hardware.camera.provider` v1 `ICameraProvider/external/0`. Without it, cameraserver reports 0 devices. |
| | new `external_camera_config.xml` | Empty `<ignore>`; MJPEG buffers 3 MiB; 4 video and 2 still buffers; `fpsBound` 30 for 640x480 and 1280x720. |
| | new `media_profiles_V1_0.xml` | Adds an h264 encoder profile up to 1080p. Without it, Camera1's size filter (built-in 352x288 cap) empties the size list and the AOSP Camera2 app (which uses the Camera1 API) cannot open the camera. |
| `apply-camera-hal-fix.sh` | `hardware/interfaces/camera/device/default/ExternalCameraDeviceSession.h` | (1) `~BufferRequestThread() override { requestExitAndWait(); }`, fixing "pthread_mutex_lock called on a destroyed mutex". (2) `kMaxBytesPerPixel` from 2 to 4, because v4l2loopback reports MJPEG `sizeimage` as 4·w·h. (3) Adds the member `std::vector<void*> mV4l2PremapAddrs`. |
| | `.../ExternalCameraDeviceSession.cpp` | Adds `#include <sys/mman.h>`. Maps every buffer with `mmap` after `QUERYBUF` and before `QBUF` in `configureV4l2StreamLocked`, because v4l2loopback's `dqbuf` returns EINVAL for buffers that are not mapped. Unmaps them in `v4l2StreamOffLocked` (the comment says `stopV4l2StreamingLocked`). |
| `apply-gralloc-camera-fix.sh` | `vendor/redroid/gralloc/gralloc.cpp` | Adds `YCbCr_420_888` and `IMPLEMENTATION_DEFINED` (2 bytes per pixel) and `BLOB` (1 byte per pixel) to `gralloc_alloc`. Stores format, width, height and stride in the handle. Registers `.lock_ycbcr`. |
| | `.../gralloc_priv.h` | Adds 4 `int` fields to `private_handle_t`. `sNumInts()` is computed from `sizeof`, so the fields travel with the handle across processes. |
| | `.../mapper.cpp` | Adds `gralloc_lock_ycbcr`: an I420 layout, `chroma_step` 1, and YV12 handled separately. |

**Not changed.** droidpool changes no sepolicy, init `.rc`, ueventd or VINTF-compatibility files. None of these is needed on Redroid:

- **SELinux and VINTF:** Redroid's own patches disable enforcement (`external/selinux/0001-ignore-selinux.patch`) and the VINTF compatibility check (`system/libvintf/0001-ignore-compatibility-check.patch`).
- **Init:** the HAL's `.rc` comes from AOSP.
- **Device permissions:** handled at runtime instead. `internal/node/camera.go` runs `docker exec ... chmod 0666 /dev/videoN; setprop ctl.restart vendor.camera.provider-ext` after every feed change.

**Host side.**

- **`deploy/node/setup-node.sh`:** v4l2loopback `devices=8 video_nr=21..28 exclusive_caps=0,…,0 max_buffers=8`, a udev rule, and `v4l2loopback-utils`.
- **`internal/node/camera.go`:** per device, it does three things:
  - runs a `linuxserver/ffmpeg` container (tag not pinned) with `-rtsp_transport tcp -vf scale=1280:720 -r 15 -c:v mjpeg -q:v 5 -f v4l2`;
  - bind-mounts a per-device `external_camera_config.xml` whose `<ignore>` lists every other node;
  - does the chmod and provider restart described above.
- **`rtsp-camera.sh`:** an older standalone script. It still loads the module with `exclusive_caps=1`, which `setup-node.sh` and commit `f5fb958` later found breaks a node after one use. It is stale.

**Evidence that it ran on arm64.** All quotes are from commit messages; we have reproduced none of it.

| Commit | What it claims |
|---|---|
| `6cf31d1` | Device reported "Number of camera devices: 1" on a node. Controlled test: `set-fps 30` gives 0 devices, `set-fps 15` gives 1. |
| `959c67e` | Official image vs their custom image, 3 runs each: boot 17/19/18 s vs 19/20/17 s, steady-state memory 636.8 vs 625.2 MiB. |
| `e9c0090` | A privileged container sees every host `/dev/video*`, so isolation has to come from `<ignore>`. Verified on devices a-3 and a-5. |
| `1d8486f` | `ExtCamPrvdr: deviceAdded device /dev/video23 does not support VIDEO_CAPTURE` until the provider is restarted. |
| `f5fb958` | Two pool-level failures: nodes dying after one use (`exclusive_caps=1`), and `root:root 0600` inside the container while the host shows `0666`. |
| `e89c255` | Pool device a-3: "JPEG capture and YUV frame grab both received the real RTSP picture". Known limit: on-screen live preview needs the hardware Mali GPU. |

**Signs it is incomplete.**

- **One camera only:** a single camera per device, with facing EXTERNAL.
- **No GApps:** the README says "No Bluetooth, USB passthrough or GMS inside the containers".
- **Only one test app named:** `media_profiles_V1_0.xml` names the AOSP Camera2 app. Their target use is QR scanning in a POS app; `docs/2026-09-03-roadmap.md` lists scanning with `mobile_scanner` as untestable before the camera existed. No app-level result is recorded after `e89c255`.
- **No automated test:** the image has none, and there is no CTS run.
- **64-bit only:** the image was built `arm64_only`.
- **Unpinned:** the manifests and the ffmpeg image are not pinned.
- **Two small code faults:**
  - mappings leak on the error paths inside the setup loop, because `v4l2StreamOffLocked` returns early when not streaming;
  - `munmap` uses `mMaxV4L2BufferSize` instead of each buffer's own mapped length. Our O2 fixes the second.
- **Last activity:** the last commit is `498d275` (2026-09-11). There have been no camera commits since `2b2a649` (2026-09-08).

**Do the patches still apply?** Checked by applying them, not by compiling:

- All three scripts apply cleanly to `hardware/interfaces` at `android-14.0.0_r45`, with `device_redroid@6321a20` and `vendor_redroid@1686c18`.
- The HAL anchors are also unique at `_r2` and `_r75`.
- `_r75` already adds `closeBufferRequestThread()` upstream. droidpool's destructor fix is redundant there, but harmless as far as we can tell from the source.

## 2. Facing: where it is set, and the minimal change

- **Where it is hard-coded:** `hardware/interfaces/camera/device/default/ExternalCameraDevice.cpp`, in `ExternalCameraDevice::initDefaultCharsKeys()`:
  ```cpp
  const uint8_t facing = ANDROID_LENS_FACING_EXTERNAL;
  ```
  This is line 419 at `_r2` and `_r45`, and line 423 at `_r75`. The same function sets `ANDROID_SENSOR_ORIENTATION` from `mCfg.orientation`.
- **Camera IDs:** the ID is `mCfg.cameraIdOffset + <N>` for `/dev/video<N>`, computed in the constructor.
- **What the config parser reads:** `ExternalCameraConfig::loadFromCfg()` in `ExternalCameraUtils.cpp` reads:
  - under `Provider`: `CameraIdOffset` and `ignore/id`;
  - under `Device`: `MaxJpegBufferSize`, `NumVideoBuffers`, `NumStillBuffers`, `FpsList`, `Depth16Supported`, `DepthFpsList`, `MinimumStreamSize` and `Orientation`.

  It has no facing field and nothing per node.
- **What the framework does with EXTERNAL:** `CameraProviderManager::ProviderInfo::DeviceInfo3::getCameraInfo()` (frameworks/av) maps EXTERNAL to FRONT, but only for the Camera1 API. Camera2, CameraX's `DEFAULT_BACK_CAMERA`/`DEFAULT_FRONT_CAMERA` and WebRTC's `facingMode` all see EXTERNAL.

**Minimal change (our O1, applied in a scratch tree, not compiled).** It touches one file and adds no new dependency (`libcutils` is already linked). It adds a helper `extCamProp(devicePath, key)` that reads, in order:

1. `ro.vendor.camera.ext.<key>.<N>`;
2. then `ro.vendor.camera.ext.<key>`.

The two keys used:

- `facing`, with values `back`, `front` or `external`;
- `orientation`, with values 0, 90, 180 or 270.

If neither property is set, upstream behaviour is unchanged.

**How the properties get set.** Redroid's init sets any `ro.*` container argument before `build.prop` loads (`system/core/0002-allow-override-ro.-prop.patch`). So:

- the image carries defaults (`ro.vendor.camera.ext.facing.20=back`, `.21=front`);
- each container can override them with arguments.

That precedence is read from the patch, not tested.

**Alternative: a config-XML field.** This was considered and not chosen. A `<Facing node="N">back</Facing>` under `<Provider>` would need a new map in `ExternalCameraConfig` (`ExternalCameraUtils.h`), which both the provider and the device code use. It is still a same-tree change, but larger.

**Orientation.** Our phones run at `redroid_width=1280` × `redroid_height=720`, so the natural display is landscape and the default of 0 is right. A portrait phone would want 90 for back and 270 for front.

## 3. Two cameras

**Yes.** `ExternalCameraProvider` enumerates every `/dev/video*` that is not in `<ignore>` and registers each one as a camera. That covers the scan at startup and inotify hot-plug.

**Setup per phone K.**

- **Nodes:** two v4l2loopback nodes, `/dev/video<20+2K>` for back and `<21+2K>` for front, both passed to the container with `--device`.
- **Per-container config:**
  - `<ignore>` lists every other host node (needed because `--privileged` exposes them all);
  - `<CameraIdOffset>-<20+2K></CameraIdOffset>` makes the IDs `0` and `1`.

  A negative offset works by unsigned wrap-around: the value goes through `atoi` into a `uint32_t`, and both the device ID and `matchDeviceName` round-trip. That is read in source, not tested. Without the offset the IDs would be `120` and `121`:
  - fine for Camera1 (index order) and CameraX;
  - not fine for apps that hard-code `"0"`.
- **Facing properties:** for the two nodes.
- **Features:** `android.hardware.camera.xml` (back) and `android.hardware.camera.front.xml` in vendor permissions, so Play does not filter out apps that require a camera.

**Limit (verified in source).** Both cameras cannot be open at once:

- each external device reports `resourceCost = 100` (`ExternalCameraDevice::getResourceCost`);
- CameraService's client manager has `DEFAULT_MAX_COST = 100` (`utils/ClientManager.h`), so opening one camera evicts the other.

Switching between front and back works; holding both open at the same time does not.

**Host CPU.** droidpool measured about 70% of a core per 720p15 MJPEG feed on RK3588. Ampere has not been measured. Two feeds per phone is real load, so feed the front camera only while it is in use, or lower its frame rate.

## 4. GApps on 14

**MindTheGapps 14 for arm64 exists.**

- `github.com/MindTheGapps/14.0.0-arm64` has tags from `MindTheGapps-14.0.0-arm64-20231025_195157` to `…-20250203_200051` (`git ls-remote`). We did not download a release asset.
- The in-tree source `gitlab.com/MindTheGapps/vendor_gapps` has branch `upsilon` (tip `f75de2a`, 2025-02-03). `GmsCore` and `Velvet` in it are Git LFS objects.

**Our `scripts/build-gapps-image.sh` carries over unchanged.** Run it as:

```
--android 14.0.0 --arch arm64 --base <our tag>
```

- The version check `^[0-9]{1,2}\.[0-9]\.[0-9](_64only)?$` accepts `14.0.0`.
- The zip-name parser reads 14 from `MindTheGapps-14.0.0-…`.
- The layer is a plain `COPY` onto `/system`, which an x86 builder can make.

**Differences from the 13 image to watch:**

- **Entrypoint.** The script keeps the base image's entrypoint and appends `ro.setupwizard.mode=DISABLED`. The published 14 image's entrypoint is `["/init","qemu=1","androidboot.hardware=redroid"]` (image config, created 2024-05-27). droidpool's `mkimg.sh` leaves out `qemu=1`; the kit's `mkimg.sh` keeps it for parity.
- **32-bit.** The published 14.0.0-latest image is `redroid_arm64` with `abilist=arm64-v8a,armeabi-v7a,armeabi`. droidpool built 64-bit only. Keep 32-bit (`redroid_arm64`) so 32-bit-only games and apps still run.
- **Partition layout.** The script relies on `/product` and `/system_ext` being symlinks into `/system`. A source build uses the same `BoardConfigGsiCommon.mk` layout, so this should hold, but check it with `ls -l /product /system_ext` on the new image.
- **Smoke tests.** The 31-step first-boot smoke from `2026-10-30-gapps-phone-first-boot.md` has only ever run on 13. It must be rerun on 14, along with `scripts/real-app-smoke.py`.
- **In-tree option.** The other route, documented in redroid-doc, builds GApps in-tree: a `vendor/gapps` local manifest, `inherit-product vendor/gapps/arm64/arm64-vendor.mk`, and `--git-lfs`. It gives one tree for everything but makes the sync heavier and keeps proprietary APKs in the build tree. Keep layering the zip as the default.

## 5. Build host, and partial builds

**Minimum realistic host.**

- **Hardware:** 64-bit x86 Linux, 64 GB RAM, and at least 400 GB free disk (250 GB checkout plus 150 GB build), from [AOSP's requirements](https://source.android.com/docs/setup/start/requirements).
- **Build time, per AOSP:** about 6 h on 6 cores and about 40 min on 72 cores. Those figures are for current AOSP; an Android 14 tree with `--depth=1` should need less disk, but we have not measured how much.
- **Our recommendation:** 16–32 cores, 64 GB RAM, a 500 GB SSD. Expect "a few hours" for the first full build of `redroid_arm64` (32+64-bit). That is an estimate, not a measurement.
- **A1 hosts can't build:** AOSP's host toolchain prebuilts are x86-64 only.
- **Money:** if no x86 box is free, a cloud VM spends money and needs the founder's yes. Prices were not checked.

**What shrinks it.**

- **ccache:** helps only rebuilds, not the first build.
- **Building the vendor partition only (`m vendorimage`):** this still syncs and analyses the whole tree, so disk and RAM stay the same, but it compiles only vendor modules and what they depend on. We expect it to be much shorter than a full build, but did not measure it.
- **Single-module rebuilds:** after the first build, `m android.hardware.camera.provider-V1-external-service gralloc.redroid` rebuilds only those modules, which is quick for HAL iteration.

**Patch build on top of the published image.** This is possible, and the published tag is now known:

- The published `redroid/redroid:14.0.0-latest` arm64 image has `ro.build.id=UD2A.240505.001.W1`. AOSP's build-number table maps that to **`android-14.0.0_r45`**.
- Its security patch is 2024-05-05, its product `redroid_arm64-userdebug`, and it was built 2024-05-27.
- `redroid-patches` ships an `android-14.0.0_r45` set.

Every change in this plan is in vendor: the HAL and its libraries, `gralloc.redroid` (both `lib` and `lib64`), VINTF, init, permissions XML, vendor properties and media profiles. So the published `/system` can stay, with `/vendor` rebuilt from an r45 tree. The kit has this as `mkimg.sh vendor-swap`.

The files involved, if someone wants to list them:

- `/vendor/bin/hw/android.hardware.camera.provider-V1-external-service` and its `.rc`;
- `/vendor/lib64/camera.device-external-impl.so` and the vendor variants of the camera AIDL NDK libraries;
- `/vendor/lib{,64}/hw/gralloc.redroid.so`;
- `/vendor/etc/vintf/manifest.xml`, `/vendor/etc/external_camera_config.xml`, `/vendor/etc/media_profiles_V1_0.xml`;
- `/vendor/etc/permissions/android.hardware.camera*.xml`;
- `/vendor/etc/init/init.camera-ext.rc`, `/vendor/bin/camera-ext-nodes.sh`;
- `/vendor/build.prop`.

**Why this differs from the attempt that failed.** That attempt is described in `docs/architecture.md`, "Decision: no virtual camera HAL in containers":

- **Old: binaries built outside the image's tree.** They were built separately, and system and vendor libraries were copied in to satisfy the linker, so linking passed while the runtime stayed inconsistent.
- **New: one tree, one tag.** Every vendor binary is built against the same tag's VNDK and LLNDK. Those libraries are ABI-frozen per VNDK version (v34), and the published `/system` and its VNDK APEX provide them. No system library is copied.
- **Old: the integration pieces were never consistent.** The provider, implementation libraries, VINTF, init and SELinux were never coherent for that image.
- **New: the build generates them.** The build produces the VINTF manifest, the `.rc` file and the vendor properties. Redroid's system disables SELinux enforcement and the VINTF compatibility check.
- **Old: single files inserted.** **New: the whole partition is swapped.** This is the Treble boundary: system and vendor built separately against one VNDK version is exactly what Treble was designed to allow.
- **The gralloc handle change stays consistent.** Every process loads the same new `gralloc.redroid.so`; both 32- and 64-bit are replaced.

**What is the same, and the risks:**

- Both are still a mix of two builds, so the advice is to run the full build first.
- We cannot recover the exact `device_redroid` and `vendor_redroid` revisions used for the published image (they were built from branch tips in May 2024). Our `/vendor` will come from today's tips, including `vendor_redroid` changes since then, such as `bb64f5d` "refine gpu setup". That is coherent within `/vendor`, but untested against that `/system`.
- `docker export` may drop file capabilities. That is unverified, and the kit says to compare with `getcap`.

**Recommendation.** The full build is the decisive run, because it is the only recipe anyone has reported working. Keep vendor-swap as the cheaper iteration path once a full build passes.

## 6. Preview without a GPU

**What the source shows (verified).**

- **The HAL never sends preview as an opaque buffer.** For `IMPLEMENTATION_DEFINED` (preview, `SurfaceTexture`) streams it sets `overrideFormat = YCBCR_420_888` (`ExternalCameraDeviceSession::configureStreams`, at r2, r45 and r75). The framework accepts overrides for that format (`AidlCamera3Device`).
  - So gralloc never sees `IMPLEMENTATION_DEFINED` from the camera; the preview Surface receives **YUV 4:2:0 buffers** from `gralloc.redroid`.
  - This corrects our 2026-11-21 sketch, which put the fix in gralloc.
- **The display path is GLES on software Vulkan.** In guest mode Redroid uses ANGLE for EGL on top of SwiftShader Vulkan (`gpu_config.sh`: `ro.hardware.egl angle`, `ro.hardware.vulkan pastel`, `ro.hardware.gralloc redroid`). `redroid.common.rc` forces `debug.renderengine.backend gles`.
  - A `SurfaceView` preview is composed by SurfaceFlinger's RenderEngine.
  - A `TextureView` or `SurfaceTexture` preview is sampled by the app's GL.
  - Both import the buffer as an EGLImage, through ANGLE, then SwiftShader's `VkImportAndroidHardwareBuffer`.
- **SwiftShader can import YUV buffers, in principle.** In `VkDeviceMemoryExternalAndroid.cpp` it maps `Y8Cb8Cr8_420` and `YV12` to 3-plane I420 (`VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM`), reports them only as an external format, and reads the plane pointers through `AHardwareBuffer_lockPlanes`, which reaches droidpool's `lock_ycbcr`. ANGLE has to use a Ycbcr sampler conversion for that external format.
- **Gralloc's `lock_ycbcr` is reachable.** The gralloc0 mapper passthrough calls `lock_ycbcr` whenever the function is set, whatever the module version (`Gralloc0Hal.h`). `gralloc.redroid` declares version 1.0.
- **Redroid's own video path avoids YUV buffers on display.** `redroid-patches/.../frameworks/av/0001-workaround-for-mesa-video-playback.patch` disables the YV12/YUV420 output cases in `SoftwareRenderer`, so decoded video is converted to RGB on the CPU before display. The maintainer met YUV-buffer display problems in at least one of their GL stacks.

**Cause (speculation, labelled).** The most likely failure is in the YUV external-format import between ANGLE and SwiftShader: no Ycbcr conversion, an unsupported external format, or a layout mismatch. droidpool's comment, "guest software GL can't display YUV textures", agrees, but it is their reading too; they did not record a log.

**Credible fix (our O3; unverified, compiled by nobody).** When a preview stream has `GPU_TEXTURE` or `COMPOSER_OVERLAY` usage and no `VIDEO_ENCODER` usage, override it to `RGBA_8888` instead of YUV. Then add an `RGBA_8888` output case that converts the HAL's I420 frame with `libyuv::I420ToABGR`.

- **Why it should work:** RGBA is the format every Redroid app already renders through, and the stock `gralloc.redroid` allocates it.
- **Cost:** one CPU colour conversion per preview frame.
- **Encoder streams stay YUV.**
- **Stride:** `gralloc.redroid` uses `align(width, 2)` for the stride, and Redroid has no mapper 4 to query it, so O3 computes the stride the same way.
- **It is gated by `ro.vendor.camera.ext.rgba_preview=1`**, so one image can test preview both ways.

**Other routes (not recommended first).**

- Patch ANGLE or SwiftShader for YUV import. That is a bigger change in a much bigger component.
- Use `gpu_mode=host`. A1 hosts have no GPU, so this is impossible.
- Use the Android 15/16 `virtual_camera` service (Path 3 in the earlier report). It requires `GL_EXT_YUV_target` from EGL, which runs into the same question.

**How to tell which it is.** With `RGBA_PREVIEW=0`, open Open Camera and capture `logcat` for ANGLE, SwiftShader, RenderEngine, `BufferQueue` and `ExtCamDevSsn` errors around `eglCreateImageKHR`. Then repeat with `RGBA_PREVIEW=1`. The kit's `capture-test.sh` saves both preview screenshots.

## Next experiments (from the kit README)

**Experiment 0.** One existing A1 host, about 1 h, no spend.

- Load v4l2loopback on the 6.17 oracle kernel. Ubuntu 24.04 ships it as DKMS (0.12.7 series), and whether that builds on 6.17 is unverified; if it does not, build upstream from source.
- Feed MJPEG into a node, from a test pattern and then from the real OBS RTMP URL.
- `v4l2-ctl --list-formats` must show MJPG, and a frame read back with ffmpeg must match the input.

**Experiment 1.** The decisive one: an x86_64 machine with 64 GB RAM, 400+ GB SSD and 16+ cores, for about one day. If it is rented, that needs the founder's yes.

1. Build AOSP `android-14.0.0_r45` with the pinned Redroid local manifests, `redroid-patches` r45, droidpool's 3 scripts at `498d275`, and our O1–O4.
2. `lunch redroid_arm64-userdebug`, full build, then `mkimg.sh full`.
3. Layer MindTheGapps 14 arm64 with `build-gapps-image.sh`.
4. Run it on the A1 host from Experiment 0 with two nodes (blue test pattern for back, green for front).

**Pass/fail checks.**

1. `dumpsys media.camera` shows 2 devices, facing BACK and FRONT, and the features `camera`, `camera.front` and `camera.any`.
2. Open Camera takes a JPEG from each camera. The back one is blue, the front one green, and the drawn clock is within 2 s of the host's.
3. `getUserMedia` with `environment` and with `user` each return a live track with frames.
4. Preview is recorded, with `rgba_preview` set to 0 and to 1.
5. `real-app-smoke.py` and the 31-step GApps smoke still pass.

**What the result means.** If checks 1–3 and 5 pass, one Redroid image can replace the Cuttlefish image for camera phones. Do not change the orchestrator's pools until they do.

## Sources

- droidpool: `https://github.com/fancyCachier/droidpool`, commits `6cf31d1`, `959c67e`, `e9c0090`, `1d8486f`, `f5fb958`, `e89c255`, `2b2a649`, `498d275`.
- Redroid: `remote-android/platform_manifests` (`redroid-14.0.0_r2` at `cf9f981`), `local_manifests` (`14.0.0` at `d801ec2`), `redroid-patches` (`a5c70c0`), `device_redroid` (`6321a20`), `vendor_redroid` (`1686c18`), `redroid-doc/android-builder-docker/README.md`.
- AOSP gitiles: `platform/hardware/interfaces` at `android-14.0.0_r2`, `r45` and `r75`; `platform/frameworks/av` and `platform/external/swiftshader` at `android-14.0.0_r2`; the build-number table at `source.android.com/docs/setup/reference/build-numbers`; the requirements at `source.android.com/docs/setup/start/requirements`.
- MindTheGapps: `gitlab.com/MindTheGapps/vendor_gapps` (`upsilon` at `f75de2a`); tags of `github.com/MindTheGapps/14.0.0-arm64`.
- Ubuntu v4l2loopback packaging: [launchpad v4l2loopback](https://launchpad.net/ubuntu/+source/v4l2loopback) and [bug 2114259, build failure on 6.16](https://bugs.launchpad.net/ubuntu/+source/v4l2loopback/+bug/2114259).
