# Redroid virtual camera: is there a path today?

- **Date:** 2026-11-21
- **Asked by:** the founder
- **Question:** Can a Redroid container get a camera that apps see as a normal camera (front and/or back), fed live from the host (OBS -> RTMP -> nginx-rtmp -> FFmpeg), ideally in the same image as GApps, and what is the cheapest path likely to work?
- **Scope:** this repo's `docs/architecture.md` ("Decision: no virtual camera HAL in containers") and `docs/archive/FUTURE_CONSIDERATIONS_CAMERA_STACK.md`; the `remote-android` sources (`device_redroid` branches 8.1–16, `vendor_redroid`, `redroid-patches`, `local_manifests`, `redroid-doc`); the published `redroid/redroid:13.0.0-latest` and `16.0.0-latest` arm64 images (file listings); AOSP source at tags `android-13.0.0_r82`, `android-14.0.0_r2`, `android-15.0.0_r1`, `android-16.0.0_r1` and `main`; redroid-doc issues; third-party project `fancyCachier/droidpool` (MIT); Anbox Cloud, Waydroid and VCAM docs. No host was contacted, nothing was built or run on Android.
- **Method:** read source with `git` and AOSP gitiles; streamed the published image layers through `tar t` (from `mirror.gcr.io`; Docker Hub rate-limited this sandbox) and extracted two small files from the 13.0.0 image; read issues and docs on the web. Everything marked "unverified" was not run by us.
- **Verdict:** Yes, probably. One public project reports a working end-to-end camera on arm64 Redroid 14 built from source with the stock AOSP external (V4L2) camera HAL, v4l2loopback on the host, and seven small fixes; its patches are MIT and scripted. That path addresses every cause of our earlier failure, because the HAL is built in the same tree as the image. Two gaps remain for us: apps see the camera as `EXTERNAL` unless we add a one-line facing patch, and the third party says live on-screen preview does not render without a hardware GPU, which our A1 hosts lack. The build needs an x86_64 machine (about 400 GB disk, 64 GB RAM), not an A1 host.
- **Follow-up:** none yet. The first experiments are at the end of this report. Building the image on rented hardware spends money, so it needs the founder's yes.

## What blocks a camera in Redroid today (verified)

1. **No camera provider ships in any published Redroid image.** The arm64 `13.0.0-latest` image (one 759 MB layer, 5,031 paths) has `cameraserver` and the provider client libraries, but nothing under `vendor/bin/hw` or `vendor/etc/vintf` for a camera. `16.0.0-latest` arm64 (880 MB, 4,483 paths) is the same: no vendor camera provider. `device_redroid` branches 11 to 16 contain no camera, V4L2 or video lines at all (`git grep`). The maintainer has said so repeatedly: "The camera HAL is not implemented yet" ([#14](https://github.com/remote-android/redroid-doc/issues/14), 2021) and "The virtual camera feature not added yet" ([#374](https://github.com/remote-android/redroid-doc/issues/374), 2023).
2. **Redroid's software gralloc cannot allocate camera buffers.** In guest GPU mode, which our A1 hosts use (no GPU), `gpu_config.sh` in the 13.0.0 image sets `ro.hardware.gralloc redroid`. That module's `gralloc_alloc` (`vendor_redroid/gralloc/gralloc.cpp`, the revision every Redroid 13–16 manifest pins) accepts only RGBA/RGBX/BGRA_8888, RGB_888, RGB_565, RAW16 and YV12. Everything else returns `-EINVAL`, including the three formats a camera needs: `IMPLEMENTATION_DEFINED` (preview), `YCbCr_420_888` (frame analysis) and `BLOB` (JPEG). The module also has no `lock_ycbcr`. So any camera HAL, however it gets its frames, fails at stream configuration on our hosts unless gralloc is patched. This matches the maintainer's 2022 note in #14 that `IMPLEMENTATION_DEFINED` isn't handled.
3. **Device permissions inside the container are not the host's.** Redroid's init sets its own `/dev` modes (`redroid.common.rc` chmods `/dev/null`, `/dev/ashmem` and others explicitly), and host udev rules do not carry over. [#574](https://github.com/remote-android/redroid-doc/issues/574) ended on `failed to open /dev/video0 (Permission denied)`. droidpool reports the same thing (`root:root 0600` inside, against `0666` on the host).
4. **Things that are *not* blockers.** Redroid patches out SELinux enforcement (`redroid-patches/android-1x/external/selinux/0001-ignore-selinux.patch`) and the VINTF compatibility check (`system/libvintf/0001-ignore-compatibility-check.patch`), so the SELinux contexts and VINTF strictness that hurt the first attempt matter much less in a source build. The provider still has to be declared in the device manifest, or cameraserver reports 0 devices.

## Path 1: upstream Redroid (any version)

- **What:** use a stock image, or an upstream branch, that already has a camera.
- **Evidence:** none exists (see above). The issues are a record of failed attempts:
  - [#14](https://github.com/remote-android/redroid-doc/issues/14): `camera.v4l2` HAL module not found on the vendor path; marking it `LOCAL_VENDOR_MODULE` broke linking against `libjpeg_static_ndk` and `libcamera_client`. Closed without success.
  - [#52](https://github.com/remote-android/redroid-doc/issues/52), [#180](https://github.com/remote-android/redroid-doc/issues/180), [#399](https://github.com/remote-android/redroid-doc/issues/399): goldfish/ranchu emulator camera. Logs show `no back, front, or external camera found`. Maintainer: it needs "a camera service to feed metadata / video stream" with `qemu_pipe` replaced.
  - [#174](https://github.com/remote-android/redroid-doc/issues/174): one user reported a USB webcam working on a source-built Redroid 12 with `camera.v4l2` and `ro.hardware.camera=v4l2`. The thread has a screenshot but no steps. A later comment points to `device_redroid` commit `ce0a4fd`, but that commit only refines the mediacodec policy (checked), so the recipe was never published.
  - [#178](https://github.com/remote-android/redroid-doc/issues/178) (v4l2loopback): `dumpsys media.camera` reports 0 devices. Still open. A Sep 2026 droidpool commit references it.
  - [#574](https://github.com/remote-android/redroid-doc/issues/574) (2024): v4l2loopback plus `camera.v4l2` on Android 8.1 gets as far as loading the HAL, then fails on permission denied. The maintainer: "Sorry, I cannot walk you through this camera emulation."
  - [#902](https://github.com/remote-android/redroid-doc/issues/902) (2025) and [#916](https://github.com/remote-android/redroid-doc/issues/916) (2026): open, with no replies when fetched.
- **Effort / cost:** none, but there is nothing to use.
- **Verdict: reject.** Nothing upstream to adopt.

## Path 2: build Redroid from source with the AOSP External Camera HAL (V4L2) — **try**

- **What:** add AOSP's `android.hardware.camera.provider-V1-external-service` (AIDL, Android 14+) or `android.hardware.camera.provider@2.4-external-service` (HIDL, Android 13) to the `redroid_arm64` product, then build system and vendor from one tree. On the host, FFmpeg writes MJPEG into v4l2loopback `/dev/videoN`, which is passed into the container.
- **Evidence:**
  - **AOSP facts (verified in source).** The default AIDL external provider directory (`camera/provider/default`) first appears in `android-14.0.0_r2`. 13 has only the HIDL 2.4 external service. Both HALs accept only `V4L2_PIX_FMT_MJPEG` and `V4L2_PIX_FMT_Z16`, so YUYV input is dropped as "Unsupported format". Both hard-code `ANDROID_LENS_FACING_EXTERNAL` (14: `ExternalCameraDevice.cpp` line ~419). Camera IDs are the `/dev/videoN` number plus `CameraIdOffset` (default 100) from `/vendor/etc/external_camera_config.xml`, which also takes an `<ignore>` list of nodes.
  - **A third-party working build (reported by them, not reproduced by us).** [`fancyCachier/droidpool`](https://github.com/fancyCachier/droidpool) (MIT), Sep 2026, commits `959c67e` through `2b2a649`. It builds `droidpool/redroid:14-custom` from `platform_manifests` `redroid-14.0.0_r2`, `lunch redroid_arm64_only-userdebug`, on a 56-core x86 build host, and imports it with `docker import --platform linux/arm64`. Commit `e89c255` reports, translated: "pool device a-3 verified: JPEG capture and YUV frame grab both received the real RTSP picture." Known limit: "on-screen live preview needs the hardware Mali GPU" (their nodes run guest-mode GPU, like ours). Their patch scripts are in `device/redroid-patches/`:
    - `apply-camera.sh`: adds the AIDL external service, `android.hardware.camera.external.xml`, `external_camera_config.xml` and `media_profiles_V1_0.xml` to `redroid.mk`, and an `ICameraProvider/external/0` entry to `manifest.xml`. They also report that the HIDL `@2.7-external-service` is not produced for this product on 14.
    - `apply-camera-hal-fix.sh`: three HAL fixes.
      1. A missing `~BufferRequestThread()` caused `pthread_mutex_lock called on a destroyed mutex`.
      2. `kMaxBytesPerPixel` raised from 2 to 4, because v4l2loopback reports MJPEG `sizeimage` as 4·w·h.
      3. Buffers mmapped before the first `DQBUF`, because v4l2loopback's `dqbuf` returns `EINVAL` for unmapped buffers.
    - `apply-gralloc-camera-fix.sh`: adds `YCbCr_420_888`, `IMPLEMENTATION_DEFINED` and `BLOB` to `gralloc.redroid`, stores the geometry in the handle, and implements `lock_ycbcr` (I420 layout). This is exactly the gap found in "What blocks" above.
    - Host side, from their commits: v4l2loopback with `exclusive_caps=0` (with `1`, a node "only works once") and `max_buffers=8`. `chmod 0666 /dev/videoN` must happen *inside* the container. After the stream starts, `setprop ctl.restart vendor.camera.provider-ext`, because the HAL scans only at start and drops a node that has no writer yet. `v4l2loopback-ctl set-fps` must stay within the config's `fpsBound`, or the device is dropped. Because `--privileged` exposes every host `/dev/video*`, each container needs its own `<ignore>` config (`e9c0090`).
  - **GApps in the same image.** The redroid-doc builder README documents baking MindTheGapps in-tree. `gitlab.com/MindTheGapps/vendor_gapps` has branches `tau` (13), `upsilon` (14), `vic` (15) and `baklava` (16), and `MindTheGapps/14.0.0-arm64` has release tags. Alternatively, our `scripts/build-gapps-image.sh` already layers a zip onto any `REDROID_GAPPS_BASE`, so the custom image can be the base.
- **What "front/back" needs (our additions, unverified):**
  - **Facing.** Replace the hard-coded `ANDROID_LENS_FACING_EXTERNAL` with BACK or FRONT, chosen per node (from the config or a property). This is a few lines in `ExternalCameraDevice.cpp`. The framework only special-cases the external provider for lazy HALs, and maps `EXTERNAL` to *front* for the Camera1 API (`CameraProviderManager.cpp`, `getCameraInfo`). So today `Camera.open()`, which asks for the first back camera, finds nothing. Also ship `android.hardware.camera.xml` and `android.hardware.camera.front.xml`, so Play does not filter out apps that require `android.hardware.camera`, and CameraX's validator finds the cameras it is told exist.
  - **Camera IDs.** Use two v4l2loopback nodes per phone and set `CameraIdOffset` so they come out as IDs `0` and `1`. A negative offset is plausible from the code (`id = node + offset`) but untested.
  - **Preview without a GPU.** This is the main open risk. CameraX `Preview`, `TextureView`/`SurfaceTexture` and WebRTC's texture capturer consume `IMPLEMENTATION_DEFINED` buffers through GL. A candidate fix: have gralloc allocate `IMPLEMENTATION_DEFINED` with texture/composer usage (and no encoder usage) as RGBA_8888, and add an RGBA branch to the HAL's output conversion (libyuv `MJPGToARGB`/`I420ToABGR`). Sketched only, not tested. Data-path consumers (JPEG capture, `ImageReader` YUV, CameraX `ImageAnalysis`, QR scanning) are reported working without it.
- **Which Android version.** **14** is the most promising: the AIDL external service exists, and droidpool's patch anchors were written against `android-14.0.0_r2`. 13 (our production) would need the patches ported to the HIDL 3.4–3.6 session code. Moving to 14 also means re-running the GApps 31-step smoke from `2026-10-30-gapps-phone-first-boot.md` with MindTheGapps 14.
- **Effort and cost (estimates):**
  - Engineering: 2–4 days for the first image (sync, apply the patches, our facing patch, build, import, host setup), plus 1–3 days for the preview fix if needed.
  - Build machine: AOSP's [requirements](https://source.android.com/docs/setup/start/requirements) are a 64-bit x86 host, 400 GB free disk and 64 GB RAM. Build time is about 6 h on 6 cores and about 40 min on 72 cores (their figures). `--depth=1` reduces the checkout. Building on an A1 (aarch64) host is not a supported configuration.
  - Money: none, if an existing x86 box qualifies. Otherwise an OCI x86 Flex VM with about 16 OCPU and 64 GB plus a 500 GB volume, for a day; at list prices that is roughly single-digit to low-tens of US dollars (not checked against today's price list). That needs the founder's yes.
  - Image size: droidpool reports a 2.25 GB image and boot/RAM no worse than stock (17–19 s against 17–20 s, about 630 MiB).
- **Risks:** the third-party result is unreproduced. Preview on GPU-less hosts. `LENS_FACING` patch side effects (no CTS run). Maintaining our own Redroid build (security updates, rebases). v4l2loopback quirks that differ by module version (Ubuntu 24.04 ships its own build; confirm with `modinfo v4l2loopback`). Apps that detect emulators or virtual cameras.
- **Verdict: try.** It is the only path with a reported working result on arm64 Redroid, and it rebuilds the whole stack from one tree, which is the condition `docs/architecture.md` set for revisiting.

## Path 3: Android 15+ virtual camera service (`frameworks/av/services/camera/virtualcamera`) — **park (cheap probe worth doing)**

- **What:** the platform's own virtual camera, a native `virtual_camera` service that implements an AIDL camera provider (`ICameraProvider/virtual/0`) and is fed from a producer `Surface` through `VirtualDeviceManager`.
- **Evidence (verified in source and image listing):**
  - The published `redroid/redroid:16.0.0-latest` arm64 image contains `system/bin/virtual_camera` and `system/etc/init/virtual_camera.hal.rc`. It is pulled in by `handheld_system.mk` through `RELEASE_PACKAGE_VIRTUAL_CAMERA`, which is set to `virtual_camera` in the `ap3a` release config that Redroid 15 lunches. 15 was not listed: mirror quota.
  - Cameras registered through VDM belong to that virtual device's ID, so apps on the default display do not see them: `registerCamera(..., deviceId)` requires `CREATE_VIRTUAL_DEVICE`.
  - **But** the service has a shell test hook in 15 and 16: `cmd virtual_camera enable_test_camera --lens_facing=front|back|external [--camera_id=N]`. It registers a camera on `kDefaultDeviceId`, so ordinary apps see it, with real FRONT/BACK facing. It renders a built-in test pattern, not our stream.
  - The service refuses to create cameras unless EGL offers `GL_OES_EGL_image_external`, `GL_OES_EGL_image_external_essl3` and `GL_EXT_YUV_target`. Guest-mode ANGLE/SwiftShader may not offer the last one (unverified). Output buffers still go through `gralloc.redroid`, so YUV and JPEG streams hit the same `-EINVAL` as Path 2 unless gralloc is patched.
- **To make it carry our stream:** a privileged producer that registers on the default device. That means patching the service, or a system app calling its binder directly. Either way it is a source build too, with more moving parts than Path 2.
- **Effort / cost:** probe, about 1 hour on an existing A1 host at no cost. Production use: Path 2's build plus a service patch and a producer app.
- **Verdict: park.** Run the probe (Experiment 0b) because it is free and tells us whether a front/back camera on the default device can stream inside a container at all. Don't build on it before Path 2 is settled.

## Path 4: Cuttlefish or Goldfish camera HAL ported into a Redroid build — **park (plan B)**

- **Cuttlefish** (`device/google/cuttlefish/guest/hals/camera`, HIDL `@2.7-external-vsock-service`):
  - Takes raw YUV frames over AF_VSOCK, after a JSON settings message. Port and CID come from `ro.boot.vsock_camera_port` and `ro.boot.vsock_camera_cid`, which Redroid can pass as `androidboot.*` arguments.
  - Inside a container, the Linux `vsock_loopback` transport could stand in for the VM link (unverified).
  - Gains: no MJPEG round trip, and none of the v4l2loopback quirks.
  - Costs: it also hard-codes `LENS_FACING_EXTERNAL`, still needs the gralloc patch, depends on Cuttlefish libraries (`libvsock_utils`, `libcuttlefish_fs`), and needs a host sender written to its protocol.
  - Effort: 1–2 weeks.
- **Goldfish/ranchu:** needs `qemu_pipe` replaced. Several redroid users tried it and none reported success (#52, #180, #399).
- **Verdict: park** Cuttlefish as plan B if v4l2loopback proves fragile under load. **Reject** Goldfish.

## Path 5: app-layer hooks (LSPosed/Xposed "VCAM"-style, Magisk) — **reject for production**

- **What:** hook an app's camera calls and substitute a video. Example: [w2016561536/android_virtual_cam](https://github.com/w2016561536/android_virtual_cam), MIT, which reads `virtual.mp4` from a `Camera1` folder.
- **Evidence:**
  - VCAM replaces the frames of a camera the target app has already opened. Its README talks only about Camera1 and the replacement video; it never describes creating a camera.
  - Redroid has zero cameras, so the app cannot open one, and there is nothing to hook. That makes this a stopgap only *after* a HAL exists, at which point it adds nothing.
  - Magisk and LSPosed do run on Redroid through [ayasa520/redroid-script](https://github.com/ayasa520/redroid-script) ("Zygisk and modules like LSPosed should work"; see also [#48](https://github.com/remote-android/redroid-doc/issues/48)).
  - A third-party review says the main VCAM repo has had no commits since 2022 (unverified).
- **Risks, plainly:**
  - Injecting fake camera frames into third-party apps breaks many apps' terms. For identity, KYC or liveness flows it can be fraud.
  - Root and Xposed are detected by Play Integrity and many apps' own checks.
  - The module's README opens with a do-not-misuse warning.
  - It does not give a *system* camera that all apps see.
- **Verdict: reject.**

## Path 6: what other container or VM Android projects did

- **Anbox Cloud** (Canonical, LXD containers, paid):
  - Ships a camera whose frames come from the host. Its [HTTPS API](https://canonical.com/anbox-cloud/docs/reference/api-reference/anbox-https-api/) has `camera_support` and `camera_video_streaming`.
  - `POST /1.0/camera` returns a `video_stream_socket` that takes raw RGBA frames at an advertised resolution; static JPEGs can also be uploaded.
  - The HAL is closed source and the docs name no facing option.
  - Transfers as a pattern: an in-container HAL fed by a host socket, which is the same idea as Path 4. Its code does not transfer. **Park.** It is a commercial alternative only if we would buy a platform.
- **Waydroid** (LXC): forum and Reddit reports (e.g. [Qubes forum](https://forum.qubes-os.org/t/waydroid-webcam/35839)) show v4l2loopback plus an external-camera property ending in "no camera device". No confirmed working recipe found. **Reject** (already parked in `docs/architecture.md`).
- **Genymotion, BlissOS, ARC++/ARCVM:** VM-based, or proprietary and tied to the host OS. ARC++ was a container on ChromeOS with a HAL that forwards to the host camera service over IPC (from memory, unverified). None runs on A1 without KVM, and none ships GApps plus a stream-fed camera in a Docker container we could reuse. **Reject.**

## Rejected outright: inserting separately built binaries into the stock image

This is what failed before. It stays rejected. The gralloc finding above adds a further reason: even a correctly linked HAL dropped into the stock 13 image would fail at buffer allocation, because the stock `gralloc.redroid` rejects every camera format.

## Ranked recommendation

1. **Try Path 2 on Redroid 14:** source build, AOSP AIDL external camera HAL, droidpool's three patch scripts (MIT, keep attribution), plus our facing/ID patch. Bake MindTheGapps 14 in the same image. It is the one route with a reported working result on arm64 Redroid, it fixes the gralloc gap that would sink any HAL, and it meets our own rule of rebuilding the whole stack from one tree.
2. **Probe Path 3 for free** on an A1 host (Experiment 0b). If the test camera streams, Android 16's built-in service is a fallback that already reports true front/back.
3. **Plan B, Path 4 (Cuttlefish vsock HAL)**, only if v4l2loopback proves unreliable.
4. **Keep Cuttlefish for camera phones** until Path 2 passes the checks below. Do not change the orchestrator's pools yet.
5. **Reject:** VCAM/LSPosed (needs an existing camera, ToS and detection risk), Goldfish, Waydroid, and binary insertion.

## First experiments

**Experiment 0 (one existing A1 host, about 1 hour, no spend, no build).** This de-risks the host side and runs the free probe.

a. **Host.**
   - `modinfo v4l2loopback`, then `modprobe v4l2loopback devices=2 video_nr=20,21 exclusive_caps=0 max_buffers=8`.
   - Feed `/dev/video20` with FFmpeg as MJPEG: `ffmpeg -re -f lavfi -i testsrc2=size=1280x720:rate=15 -vf "drawtext=text='%{pts}'" -c:v mjpeg -q:v 5 -f v4l2 /dev/video20`, or from the existing RTMP URL.
   - Run `v4l2-ctl -d /dev/video20 --list-formats` and `v4l2loopback-ctl set-fps 15 /dev/video20`.
   - **Pass:** `MJPG` is listed as a capture format.

b. **Free probe.** Start `redroid/redroid:16.0.0-latest` (arm64, guest GPU mode) with `--device /dev/video20`, then:
   - `adb shell ls -l /system/bin/virtual_camera`
   - `adb shell cmd virtual_camera enable_test_camera --lens_facing=back`
   - `adb shell dumpsys media.camera`

   **Record:** the device count and facing; whether the command fails on the EGL extension check; whether a still capture from any camera app works (expected to fail on gralloc). Also confirm that stock 13 sees `/dev/video20` but reports `Number of camera devices: 0` (the baseline).

**Experiment 1 (the decisive one: an x86_64 box with at least 400 GB disk and 64 GB RAM; existing hardware if available, otherwise one rented day after the founder approves).**

- **Build:**
  1. `repo init -u https://github.com/remote-android/platform_manifests.git -b redroid-14.0.0_r2 --depth=1`, then `repo sync`.
  2. Run droidpool's `apply-camera.sh`, `apply-camera-hal-fix.sh` and `apply-gralloc-camera-fix.sh`.
  3. Add the facing patch: config-driven BACK for one node, FRONT for the other, plus the two camera feature XMLs.
  4. `lunch redroid_arm64-userdebug && m`.
  5. `docker import --platform linux/arm64`, then layer MindTheGapps 14 with `build-gapps-image.sh` (base override).
- **Run** on the A1 host from Experiment 0:
  - Two v4l2loopback nodes fed from the RTMP bridge as MJPEG at 1280x720@15.
  - `--device` both nodes, and mount a per-container `external_camera_config.xml` with an `<ignore>` list.
  - Inside the container: `chmod 0666 /dev/video20 /dev/video21` and `setprop ctl.restart vendor.camera.provider-ext`.
- **Pass/fail:**
  1. `dumpsys media.camera` shows `Number of camera devices: 2`: one `LENS_FACING_BACK` (facing 1) and one `LENS_FACING_FRONT` (facing 0).
  2. A small test APK (Camera2) captures a JPEG and an `ImageReader` YUV frame from each camera. The `drawtext` timestamp or test pattern is legible in the saved frames, and the timestamp is within 2 s of wall clock.
  3. Chrome or WebView `getUserMedia({video:{facingMode:"user"}})` and `facingMode:"environment"` each return a live track.
  4. On-screen preview in a CameraX `Preview` app: record pass or fail. A fail here starts the gralloc RGBA preview fix, not a verdict on the path.
  5. The existing 31-step real-app smoke still passes on the 14 + GApps image.
