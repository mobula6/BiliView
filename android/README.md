# BiliView for Android

Native Kotlin + View/Canvas Android client for **BiliView (BiliNativeRS)** sharing the exact same zero-dependency Rust `core/` library over a lightweight C JNI bridge (`app/src/main/cpp/bili_jni.c`).

## Compatibility & Architecture

- **API Range**: `minSdk = 26` (Android 8.0 Oreo) -> `targetSdk = 35` / `compileSdk = 36` (verified on Huawei MatePad 10.4 Android 10 / API 29 and Android 16 / LineageOS 23.2).
- **ABIs**: `arm64-v8a` and `armeabi-v7a` (with 16KB ELF page-size alignment on 64-bit).
- **UI Stack**: Pure Android `View` / `RecyclerView` / `Canvas` (zero Jetpack Compose, zero WebView).
- **Shared Rust Core (`core/`)**: Owns API/WBI signing, models, sessions, PlayURL/DASH selection, 60fps Danmaku indexing, **4-edge 12-slot Dock snapping (`dock.rs`)**, **universal Bilibili target parsing (`router.rs`)**, and **zero-alloc 3-pass RGBA box blur + CDN WebP sizing (`blur.rs`)**.
- **Media Pipeline**: Jetpack Media3 (`ExoPlayer 1.8.0`) + `OkHttpDataSource` + `MergingMediaSource` direct fMP4 DASH streaming, `HardwareCodecProbe` (H.264/HEVC 4K60), 60fps `Choreographer` Canvas Danmaku, `92x30dp` vector `2x` speed HUD, BCC Subtitles, Videoshot Scrubbing, and `AudioDetailPage` (`au<sid>`).
- **1:1 Tablet/Phone Experience & Power-First Design**: Fullscreen status-bar-free edge-to-edge layout (`applyImmersiveStatusBar`), event-driven `BvGlassView` dual-engine frosted glass (`1/8` scale offscreen capture, zero `OnPreDrawListener` idle wakeups, optional Power Saver mode), custom `BvSwitchView` iOS switches, adaptive player/danmaku tick throttling, `PanelNavigationHost` right-pane inline stack (replies / search / non-pausing UserSpace + fullscreen expand), 50/50 Dynamic split, dual-column `SettingsPage` & `AccountManagerPage`, PGC related-video fallback, full guest comment pagination, and `CommentAccountPopoverView`.
- **Security & Dual Accounts**: Slot 0 (`"bilibili"`) and Slot 1 (`"bilibili_slot_1"`) isolated credentials stored in `BvKeyStore` (`AndroidKeyStore` AES-256-GCM), zero plaintext secret logging (`bili_sanitize_diagnostic_line`).

## Build & Verify

```sh
# 1. Design & Rust guardrails
python3 tools/check_design.py
python3 tools/check_design_android.py
(cd core && cargo test --offline)

# 2. Android Unit Tests & Lint
(cd android && ./gradlew testDebugUnitTest lintDebug)

# 3. Release APKs (Universal + arm64-v8a + armeabi-v7a)
BILI_AUTOMATION=0 tools/build_android.sh release
```

Outputs are collected in `artifacts/android/` with SHA-256 sums in `artifacts/android/SHA256SUMS.txt`.

## Verified Release Artifacts & MatePad 10.4 Benchmarks (`1.1.0`)

- **Static & Unit Gates**: `check_design.py`, `check_design_android.py`, `cargo test --offline` (`161 passed; 0 failed`), `./gradlew :app:testDebugUnitTest :app:lintDebug` all pass.
- **Release APKs (`BILI_AUTOMATION=0`)**:
  - `BiliView-1.1.0-android-release-universal.apk`: `3,317,697` B (`3.2M`, SHA-256 `c87fb89985f51a54e7d65816bb40790602d7e327d789d167588ea9ae21baaa3c`)
  - `BiliView-1.1.0-android-release-arm64-v8a.apk`: `2,731,588` B (`2.6M`, SHA-256 `e9da77eed1a6732feb2061e3874792d1517aae8a27dd5bdaf29d9819cba4fcaa`)
  - `BiliView-1.1.0-android-release-armeabi-v7a.apk`: `2,482,038` B (`2.4M`, SHA-256 `df165fb0b280af0035d007e2c319e2ea093270a8677c3c4a819eb075774b06d0`)
- **Huawei MatePad 10.4 (`BAH3-W09` / Android 10 API 29 / `2000×1200`)**:
  - Cold-start smoke test on production `arm64-v8a` `v1.1.0` APK passes with `0` `AndroidRuntime:E` crashes; earlier `1.0.0` baseline benchmarks (`642 ms` cold start, `0.00%` idle jank, `3.01%` 60fps danmaku jank) remain representative of the shared rendering pipeline.
  - Unverified on device: physical touch/pinch/wheel drag feel, speaker/headphone audio output, manual drag-to-center snap deadzone test, and real account write operations.
