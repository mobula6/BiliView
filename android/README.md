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

## Android 1.1.2

[Release packages and SHA-256 checksums](https://github.com/mobula6/BiliView/releases/tag/v1.1.2) · versionCode 4 · Android 8.0+

## Historical device benchmarks (`1.1.1`)

- **Static & Unit Gates**: `check_design.py`, `check_design_android.py`, `cargo test --offline` (`174 passed; 0 failed`), `./gradlew :app:testDebugUnitTest :app:lintDebug` all pass.
- **Release APKs (`BILI_AUTOMATION=0`, `versionCode = 3`)**:
  - `BiliView-1.1.1-android-release-universal.apk`: `3,416,305` B (`3.3M`, SHA-256 `4fa6597a28f0c9b2cef38dcfb4c2bb0891088476f2ee0cf063f2a862f51f4f16`)
  - `BiliView-1.1.1-android-release-arm64-v8a.apk`: `2,821,484` B (`2.7M`, SHA-256 `bc324441eda0b497edb6cfde3c727f6670c833436b0ce8465b47fa3a84aecdd5`)
  - `BiliView-1.1.1-android-release-armeabi-v7a.apk`: `2,564,262` B (`2.4M`, SHA-256 `3dedf59bbe440e3b088b95ba4f79c8012fccb548aa2871824ccbeb4efe3e1c81`)
- **LG V20 (`Snapdragon 820` / Android 11 API 30 / `1440×2560` 80Hz) & Huawei MatePad 10.4 Baseline**:
  - Verified live on LG V20 immediately prior to the final `1.1.1` version-code bump (identical Kotlin/Rust code; only `versionCode = 3` / `versionName = "1.1.1"` changed in packaging):
  - Home scroll steady-state `gfxinfo` / `framestats` with pure progressive top Gaussian blur (`80Hz`, `12.5ms` budget): UI Thread `p50 = 2.98ms`, RenderThread `IssueDraw p50 = 3.97ms`, `WorkTotal p50 = 9.20ms` (`p95 = 12.03ms`, `50th = 9ms`, `95th = 12ms`, `0` missed vsyncs).
  - Verified live via ADB screenshots & playback telemetry: phone portrait/landscape auto-fullscreen and upright return, 3-layer buffer progress bar + `"加载中..."` indicator, smooth `2x` danmaku PLL sync (`0` dropped video frames on 1080P AVC playback), and `30fps` real-time `PixelCopy` fullscreen comments blur.
  - Unverified on device: `1.1.1` re-packaged APK installation (LG V20 disconnected before final version bump), physical finger touch/swipe feel, speaker/headphone audio output, manual Dock drag-to-center deadzone feel, and real account write operations.
