# Redroid 14 camera kit (draft, not run)

This kit builds a Redroid 14 arm64 image that has GApps and two cameras, back and front. The cameras are fed from the host: OBS or any RTMP source goes through FFmpeg as MJPEG into v4l2loopback, and the AOSP external camera HAL reads it.

Background and evidence: `redroid-cloud-phone/.AGENT/reports/2026-12-17-redroid-camera-build-plan.md`. It follows `2026-11-21-redroid-virtual-camera-research.md`.

**Status.** Nothing here has been built, compiled, booted or run. Here is what was checked on 2026-12-17:
- All three droidpool patch scripts and `patches/oslo/apply-oslo-camera.sh` apply cleanly to `hardware/interfaces` at `android-14.0.0_r45`. That tree is a copy of the real sources assembled for the test. The same run used `device_redroid@6321a20` and `vendor_redroid@1686c18`.
- The HAL patches also apply at `android-14.0.0_r2` and `_r75`.
- Each script finds its anchors exactly once and is idempotent.
- The shell scripts pass `bash -n`.

Anything below marked UNVERIFIED is our reading of source, not a result.

Spending money needs the founder's yes. That includes renting an x86 build machine, publishing an image and installing GApps on a fleet.

## Layout

| Path | What |
|---|---|
| `build/Dockerfile` | AOSP 14 build container (x86_64 host). |
| `build/build.sh` | `sync`, `patch`, `build full\|vendor`, `verify-out` stages, run inside the container. |
| `build/local_manifests/` | remote-android `local_manifests@14.0.0`, with every project pinned to a commit. The in-tree MindTheGapps manifest is optional and disabled. |
| `build/mkimg.sh` | Host side (needs root). Packages `out/` as an arm64 image, either `full` or `vendor-swap`. |
| `patches/reference-droidpool/*.diff` | What droidpool's three scripts change, as plain diffs, for review. The scripts themselves are applied from a pinned clone. |
| `patches/oslo/apply-oslo-camera.sh` | Our additions O1–O4 (see below). |
| `patches/oslo/*.xml, *.rc, *.sh` | Files that O4 installs into `device/redroid`. |
| `patches/oslo/*droidpool+oslo.diff` | The combined result on r45, for review. |
| `host/setup-v4l2loopback.sh` | Loads v4l2loopback with 2 nodes per phone on the A1 host. |
| `host/rtmp-to-v4l2.sh` | Feeds one node as MJPEG from an RTMP URL or a solid-colour test pattern. |
| `host/run-camera-phone.sh` | Starts phone K with its two nodes, its own HAL config and its facing properties. |
| `checks/check-camera.sh` | Check 1: device count, facing, features, provider and HAL log. |
| `checks/capture-test.sh` | Checks 2 and 4: a JPEG from each camera matches its feed colour, plus preview screenshots. |
| `checks/gum-test.html` | Check 3: `getUserMedia` for `environment` and for `user`. |

## Patches

**Third-party patches (droidpool).** These come from `fancyCachier/droidpool`, MIT licensed, commit `498d275`. Keep their copyright notice if any of it is copied into our repo.

1. `apply-camera.sh`, in `device/redroid`:
   - `redroid.mk` gains `android.hardware.camera.provider-V1-external-service`, `android.hardware.camera.external.xml`, `external_camera_config.xml` and `media_profiles_V1_0.xml`.
   - `manifest.xml` gains the AIDL `ICameraProvider/external/0`.
2. `apply-camera-hal-fix.sh`, in `hardware/interfaces/camera/device/default/ExternalCameraDeviceSession.{h,cpp}`:
   - adds `~BufferRequestThread()`;
   - raises `kMaxBytesPerPixel` from 2 to 4;
   - pre-mmaps the V4L2 buffers before the first DQBUF.
3. `apply-gralloc-camera-fix.sh`, in `vendor/redroid/gralloc/{gralloc.cpp,gralloc_priv.h,mapper.cpp}`:
   - adds the `YCbCr_420_888`, `IMPLEMENTATION_DEFINED` and `BLOB` formats;
   - stores the buffer geometry in the handle;
   - adds `lock_ycbcr` (I420).

**Our patches** (`apply-oslo-camera.sh`, run after droidpool's):
- **O1. Per-node facing and orientation.** In `ExternalCameraDevice::initDefaultCharsKeys`, LENS_FACING and SENSOR_ORIENTATION come from these properties:
  - `ro.vendor.camera.ext.facing.<N>`: `back`, `front` or `external`;
  - `ro.vendor.camera.ext.orientation.<N>`.

  When a property is unset, the upstream behaviour stays (EXTERNAL, and the orientation from the config).
- **O2. Unmap length.** droidpool unmaps each pre-mapped buffer with the length it was mapped with.
- **O3. RGBA preview (UNVERIFIED).** This is off unless `ro.vendor.camera.ext.rgba_preview=1`. Preview streams that go to the GPU or the composer are overridden to RGBA_8888 and written with `libyuv::I420ToABGR`. Because it is switched by a property, one build tests preview both ways.
- **O4. Device files.** `android.hardware.camera.xml` and `android.hardware.camera.front.xml`. An early-boot init step opens `/dev/video*` to the `camera` group, and `setprop vendor.camera.ext.rescan 1` re-runs it and restarts the provider. Default properties make node 20 back and node 21 front. The default `external_camera_config.xml` uses offset `-20`, so node 20 is camera 0 and node 21 is camera 1.

## Step by step

### 0. Host check: one existing A1 host, about 1 hour, no spend, no build

This step is free and settles the host-side unknowns before any build money is spent. Ubuntu 24.04 with kernel 6.17 ships v4l2loopback only as DKMS, and nobody has checked whether it builds on 6.17.

```bash
sudo PHONES=1 BASE=20 host/setup-v4l2loopback.sh          # check that DKMS builds and the module loads
host/rtmp-to-v4l2.sh /dev/video20 --test-pattern blue &   # MJPEG into the node
v4l2-ctl -d /dev/video20 --list-formats                   # PASS: MJPG is listed
ffmpeg -f v4l2 -i /dev/video20 -frames:v 1 /tmp/f.jpg     # PASS: a blue frame comes back
host/rtmp-to-v4l2.sh /dev/video21 rtmp://<obs-ingest>/live/<key> &   # the real OBS path
```

### 1. Build machine (x86_64; the A1 hosts cannot build AOSP)

- **Minimum:** 64 GB RAM, about 400 GB of free SSD (more if ccache is kept), 16 or more cores.
- **Time:** AOSP's own figures are about 6 h on 6 cores and about 40 min on 72 cores. Expect a few hours on 16–32 cores; that is an estimate.
- **Spend:** renting a machine needs the founder's yes.

```bash
docker build --build-arg userid=$(id -u) --build-arg groupid=$(id -g) --build-arg username=$(id -un) -t redroid14-builder build/
sudo mkdir -p /srv/redroid14 /srv/ccache && sudo chown $(id -u):$(id -g) /srv/redroid14 /srv/ccache
docker run -it --rm -v /srv/redroid14:/src -v /srv/ccache:/ccache -v $PWD:/kit:ro redroid14-builder
# inside the container:
/kit/build/build.sh sync          # AOSP android-14.0.0_r45 --depth=1 + pinned redroid local manifests
/kit/build/build.sh patch         # redroid-patches r45 -> droidpool x3 -> oslo O1-O4
/kit/build/build.sh build full    # lunch redroid_arm64-userdebug (32+64-bit, like the published image)
/kit/build/build.sh verify-out    # every camera artifact present, VINTF entry, default props
```

**Why `android-14.0.0_r45`.** The published `redroid/redroid:14.0.0-latest` arm64 image reports `ro.build.id=UD2A.240505.001.W1`, which AOSP's build-number table maps to `android-14.0.0_r45`. Its security patch is 2024-05-05 and it was built on 2024-05-27. `remote-android/redroid-patches` has a matching `android-14.0.0_r45` directory.

**The other route, `redroid-14.0.0_r2`.** droidpool ran `platform_manifests` at `redroid-14.0.0_r2`, which is AOSP `android-14.0.0_r2`, an older tree from Oct 2023. To reproduce droidpool exactly, use:

```bash
repo init -u https://github.com/remote-android/platform_manifests.git -b redroid-14.0.0_r2 --depth=1
```

Then skip `redroid-patches` (that manifest already points at redroid's forks) and build with `LUNCH=redroid_arm64_only-userdebug`.

### 2. Package (on the build host, as root)

```bash
sudo OUT=/srv/redroid14/out/target/product/redroid_arm64 TAG=oslo/redroid:14-cam build/mkimg.sh full
docker save oslo/redroid:14-cam | zstd > redroid14-cam.tar.zst     # copy to the A1 host, then docker load
```

### 3. GApps (route G1, our existing script, on any machine with Docker)

The zip is `MindTheGapps-14.0.0-arm64-<date>.zip`. Tags up to `20250203_200051` exist; this kit neither downloads nor pins one. Record its SHA-256.

```bash
./scripts/build-gapps-image.sh --zip MindTheGapps-14.0.0-arm64-<date>.zip --sha256 <hex> \
    --android 14.0.0 --arch arm64 --base oslo/redroid:14-cam --tag oslo/redroid:14-cam-gapps
```

For route G2, GApps built in-tree: enable `build/local_manifests/mindthegapps-OPTIONAL.xml.disabled`, set `GAPPS_IN_TREE=1` before `patch`, and init with `--git-lfs`.

### 4. Run on the A1 host

```bash
sudo PHONES=1 BASE=20 host/setup-v4l2loopback.sh
host/rtmp-to-v4l2.sh /dev/video20 --test-pattern blue &    # back  (camera 0)
host/rtmp-to-v4l2.sh /dev/video21 --test-pattern green &   # front (camera 1)
IMAGE=oslo/redroid:14-cam-gapps K=0 ADB_PORT=5555 host/run-camera-phone.sh
# after boot, if the feeds started late:  adb -s 127.0.0.1:5555 shell setprop vendor.camera.ext.rescan 1
```

### 5. Pass/fail

1. `checks/check-camera.sh` must pass all of these:
   - `Number of camera devices: 2`;
   - lens facing BACK and FRONT;
   - the features `android.hardware.camera`, `.front` and `.any`;
   - the provider process is running.
2. `checks/capture-test.sh` with Open Camera from F-Droid. Pin its version and SHA-256 the way `scripts/real-app-smoke.py` does.
   - The back JPEG is mostly blue and the front JPEG is mostly green.
   - The on-screen clock is within 2 s of the host clock, read by eye from the JPEG.
3. `checks/gum-test.html` in a browser with `getUserMedia`, such as Chrome from Play:
   - the page title reads `gum: PASS`;
   - `environment` and `user` each give a live track with non-black frames.
4. Preview: record the result, do not fail on it. Look at the `*-preview.png` screenshots, then rerun the phone with `RGBA_PREVIEW=1` and compare.
5. Regression: the existing real-app smoke, `scripts/real-app-smoke.py --api-url ...`, plus the 31-step GApps first-boot smoke from `2026-10-30-gapps-phone-first-boot.md`, on the 14 + GApps image.

## Optional: vendor-only build (route B5, after a full build has passed)

All changes in this kit are vendor-side: the HAL, gralloc, VINTF, init, permissions XML, props and media profiles. The system partition can therefore stay the published one:

```bash
/kit/build/build.sh build vendor            # m vendorimage
sudo OUT=... TAG=oslo/redroid:14-cam-vswap build/mkimg.sh vendor-swap
```

This replaces the whole `/vendor` from one tree at the same tag as the published `/system`. It does not insert single binaries. The report (question 5) explains why that differs from the attempt that failed. Two things are UNVERIFIED:
- whether `docker export` keeps file capabilities (compare `getcap -r /system/bin` with the base image);
- how much time it saves.
