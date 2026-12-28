# Changelog

All notable changes to BiliView are documented in this file.

## [1.1.2] - 2026-12-07

Final Android UX, interaction completeness & 80Hz smoothness update (`minSdk 26` / `targetSdk 35`, `versionCode 4`).

### Improved
- **Synchronized Search Return & Framed Search Landing (`SearchPage`)**:
  - Added a scroll-synced landing search bar mirror behind active results so swiping back reveals the landing search capsule smoothly in lockstep with landing cards instead of popping in after the gesture completes.
  - Refactored both Search History and Search Discover into symmetrical aligned rounded-box grids (`ColorRole.ControlFill`, `Radius.CONTROL`) with single-line ellipsis truncation and synchronized Light/Dark theme updates.
- **Expanded Dock Drag & Adjacent Tab Swipe Navigation (`DockView`, `MainActivity`, `DynamicPage`)**:
  - Enabled 280ms long-press 4-edge 12-slot dragging anywhere on the expanded Dock bar (not restricted to minimal capsule mode or empty padding).
  - Upgraded top-level left/right swipe switching to strictly step between adjacent tabs (`首页 ↔ 热门 ↔ 动态 ↔ 搜索 ↔ 我的`) with full touch isolation from `DynamicPage`'s internal `视频 ↔ 动态` horizontal sub-tab swipe and deterministic `onVisibilityChanged` / `ensureLoaded` `pageOffset` settlement during rapid swipes.
- **Synchronous Optical Top Blur, Live Dock Glass Cross-Fade & 80Hz Scheduling (`ProgressiveTopBlurLayout`, `core/src/blur.rs`, `BvGlassView`, `DynamicPage`, `MainActivity`, `VideoDetailPage`)**:
  - Preserved synchronous phase-locked progressive top blur with expanded cover mipmap LRU (`8 -> 24`, reused `mipSmallCanvas`) and row-major / cached-LUT Rust `blur.rs` optimization (zero `bili_core.h` ABI change) for zero scroll flash or transparent gaps.
  - Restored live frame-by-frame Dock frosted glass cross-fade transitions across section switches, added `FastGlassBackdropProvider` on `DynamicPage`, staggered cold-start idle section prewarming until after Home first-screen binds, and deferred non-critical `VideoDetailPage` secondary bindings to the next frame.
- **Clean Audio Pipeline & Playback Telemetry (`BvPlayerController`, `PlayerView`)**:
  - Disabled Android `c2.android.aac.decoder` default heavy DRC quiet-sound boosting (`aac-drc-boost-level=0`, `aac-drc-heavy-compression=0`, `aac-drc-effect-type=0`), enabled float PCM output (`setEnableAudioFloatOutput(true)`), eliminated software volume attenuation in right-side vertical volume swipes (`exoPlayer.volume = 1f`), released `LoudnessEnhancer` completely when disabled, and added Media3 `playback_summary` telemetry (`first_frame_ms`, `rebuffer_count`, `rebuffer_ms`, `dropped`).
- **Phone Portrait & Dark Mode Polish**:
  - Verified portrait bottom-left `M月d日 属地` + right-aligned comment actions, `8dp` rounded comment image corners, inline `"回复 @昵称"` composer hint with blank-area cancel, centered timestamp seek toast, 3-state portrait inline Search/UserSpace/Dynamic sheets with stacked return, hidden-edge Dock quick-scrub, light-mode cover stat scrim + drop shadow, and dark-mode Search history/discover palette.

## [1.1.1] - 2026-12-06

Android UX, phone adaptation, playback smoothness, and 80Hz progressive top-edge blur update (`minSdk 26` / `targetSdk 35`).

### Added
- **Home Progressive Gaussian Top Blur (`ProgressiveTopBlurLayout` + fused Rust kernel)**:
  - Fixed-location pure progressive Gaussian blur across the top `~7.5%` edge (up to `~14dp` defocus, preserving 100% original color/brightness with no black gradient or opacity fade) driven by a single-pass fixed-point Rust kernel (`bili_progressive_top_blur` in `core/src/blur.rs`), pre-baked background slice, double-buffered hardware `SRC_OVER` compositing (no `saveLayer`), and fast `VideoCardView.drawIntoBlurStrip`.
- **Dock & Grid Customization (`DockCustomizePage` / `BvDockConfig`)**:
  - Added customizable floating Dock item visibility and status/trailing module toggles, plus global Home & Dynamic grid column preferences (defaults: 2 columns on tablet, 2 columns Home / 1 column Dynamic on phone portrait, 2 columns on landscape).
- **Phone Auto-Fullscreen & Playback Buffering UI**:
  - Phone `VideoDetailPage` now enters fullscreen automatically on landscape rotation and returns to portrait detail when rotated upright, while keeping the two-column layout when opened directly from landscape Home.
  - Added 3-layer cached buffering progress bars (`BvScrubberView` / `BvMiniProgressView`), expanded Media3 `DefaultLoadControl` buffering windows (`20s–60s`), and a centered `"加载中..."` indicator when playback stalls.

### Improved
- **Smooth `2x` Danmaku & Legacy AVC Compatibility**:
  - Replaced `DanmakuView` hard clock snapping with a monotonic rolling-rate PLL clock to eliminate `2x` long-press scrolling danmaku double-hitches, and improved H.264/AVC compatibility rules for Snapdragon 820 / older MediaCodec decoders (`core/src/dash.rs`).
- **Real-Time 30fps Comments Blur & Zero-Alloc Dock Backdrop**:
  - Upgraded `BvGlassView` fullscreen comments `PixelCopy` capture to zero-allocation double buffering with EMA temporal smoothing at `~30fps` while video plays, and eliminated per-33ms `Canvas` / `BitmapShader` allocations during Dock scroll updates.
- **Comments, Search, Dynamic, Me & Personal Feeds**:
  - Added `BvCommentMetaCache` bare-ID (`BV`/`av`/`cv`) resolution, portrait full-panel comment image preview covering the intro/comment tab bar, and readable full-date video stats (`yyyy 年 M 月 d 日` + views / danmaku / viewers).
  - Kept `DynamicPage` top bar and category strip docked strictly at scroll top; fixed `SearchPage` result overlap, back-navigation flash, and follow-scroll header collapse; compacted `MePage` right-aligned Profile/Sign-out controls next to UID; removed redundant Play/"包含"/Delete buttons in `HistoryPage` / `WatchLaterPage` / `FavoritesPage` in favor of smooth long-press actions; styled the full-width paused `"立即播放"` bar, theme-aware double-back exit toast, and checkmark-free unsupported link toast.

### Compatibility
- Verified on **LG V20** (Snapdragon 820 / Android 11 API 30 / `1440×2560` 80Hz) alongside the MatePad 10.4 baseline; `174` offline Rust unit tests pass; `ios/` sources remain unchanged (iPad continues on `v1.0.0`).

## [1.1.0] - 2026-12-05

First public release of the native **Android client** (`minSdk 26` / `targetSdk 35`) sharing the zero-dependency Rust core with iPad.

### Added
- **Native Android client (`android/`, zero WebView / zero Jetpack Compose)**:
  - Pure Kotlin `View` / `RecyclerView` / `Canvas` UI built atop Jetpack Media3 (`ExoPlayer`) direct fMP4 DASH streaming, `HardwareCodecProbe` (H.264/HEVC 4K60), 60fps `Choreographer` Canvas danmaku, BCC subtitles, videoshot scrubbing, loudness balance modes, and `AudioDetailPage` (`au<sid>`).
  - Landscape/portrait adaptive layout with 4-edge 12-slot `BvGlassView` frosted Dock (subtle `1px` dividers, capsule shrink, edge peek, liquid-glass quick switch lens), dual-column Settings, and `PanelNavigationHost` right-pane inline stack (comment replies, blue keyword `SearchPage`, `UserSpacePage`, inline portrait video detail, and split-clipped right-swipe pop).
  - Dual-account credential isolation (`BvKeyStore` backed by `AndroidKeyStore` AES-256-GCM) with `CommentAccountPopoverView` for per-message sender selection without interrupting playback or drafts.
  - Custom token-styled components eliminating all legacy Android `AlertDialog` / `PopupMenu` / circular `TimePicker` widgets: `BvDialog`, `BvAnchoredMenu`, `BvSwitchView`, `BvSliderView`, `LoudnessInlineView`, and `BvInlineTimeWheelView` (inline dual-column snap wheel inside `ThemeSchedulePage`).
- **Shared Rust core (`core/`) & Android build tooling (`tools/`)**:
  - Added `core/src/blur.rs` (3-pass RGBA box blur + CDN WebP helpers), `core/src/dock.rs`, `core/src/qr.rs`, `core/src/router.rs`, Android DASH/HEVC codec capability negotiation (`dash.rs`, `player.rs`), Android log sanitization support (`diagnostics.rs`), and `.apk` asset resolution (`update.rs`).
  - Added `tools/build_android.sh`, `tools/check_design_android.py`, and `tools/export_android_assets.py` with 16KB ELF page alignment for `arm64-v8a`.

### Improved (Android UI & Playback Polish)
- Streamlined `MePage` by promoting **设置** into the 2×2 quick-access card grid and removing duplicate bottom `个人主页` / `哔哩哔哩账号` / `关注动态` entries.
- Unified Settings interactions: card-inline slide transitions for both `自动切换深浅` and `音量均衡`, reordered actionable options above grouped switches and read-only device info at the bottom, and inline expandable dual-column time wheels instead of full-screen modal pickers.
- Refined `BackgroundSettingsPage`: renamed `遮罩浓度`, replaced system `SeekBar` with `BvSliderView` (clean neutral gray disabled state when solid background is active), fixed missing custom-photo thumbnail fallback, and removed the redundant bottom reset row.
- Eliminated `HistoryPage` / `WatchLaterPage` / `FavoritesPage` scroll flicker via live `drawChild` clipping, kept `DynamicPage` category pills visible only at scroll top, prevented `SearchPage` fast-scroll cover overlap behind the header bar, removed all `"加载中"` overlays/skeleton flashes, and eliminated the landscape embedded video player right-edge 1px seam and corner aliasing via `AspectRatioVideoContainer` snapping and anti-aliased `VideoCornerMaskView`.

### Compatibility
- Verified on Huawei MatePad 10.4 (`BAH3-W09` / Android 10 API 29 / `arm64-v8a`) with `tools/check_design.py`, `tools/check_design_android.py`, 161 offline Rust unit tests (`cargo test --offline`), `./gradlew :app:testDebugUnitTest :app:lintDebug`, and `BILI_AUTOMATION=0 tools/build_android.sh release` cold-start smoke testing.
- iOS (`ios/`) sources are unchanged in this release; iPad Pro 10.5 (`iOS 10.3.3`) continues on `v1.0.0`.

## [1.0.0] - 2026-12-03

First public release on GitHub (`mobula6/BiliView`).

### Added
- **Dual-account mode (main browser account + per-comment sender selection)**:
  - Independent two-slot session management (`[AccountSlot; 2]`) and C ABI endpoints in the Rust core, keeping cookies and CSRF tokens strictly separated per slot.
  - Keychain persistence for both slots (`bilibili` service preserved for slot 0 in-place upgrades; `bilibili_slot_1` for slot 1).
  - Compact avatar selector next to the comment and reply send button using an adaptive `UIBlurEffect` popover; switching sender applies to the current message without altering the main account, reloading lists, interrupting playback, or clearing typed drafts.
  - Author ownership matching for comments and sub-replies posted by either logged-in account, exposing `删除评论（使用 <昵称>）` in the comment action sheet (`POST /x/v2/reply/del` executed with the matching slot).
  - Dedicated `BNAccountManagerViewController` reachable from Me and Settings to bind accounts, switch the main account, set a fixed default comment slot, and log out with main-slot promotion confirmation.
- **Browse, player, danmaku, and iPad layout**:
  - Landscape/portrait adaptive browsing for home recommendations, popular charts, categories, search, dynamics, history, favorites, watch later, and user spaces.
  - Native two-row player controls, `136pt` blurred dark quality/speed popups, 60fps two-pass stroked `CADisplayLink` danmaku, and a single `AVPlayer` with a local loopback Range HLS proxy (`BNHLSServer`) supporting up to H.264 4K50/4K60.
  - Four-edge 12-slot floating Dock with drag snap, capsule shrink, edge peek, liquid-glass quick switch lens, landscape two-column Settings, and sunrise/sunset or scheduled Dark/Light appearance switching.
  - In-app GitHub Releases update checker configured for `mobula6/BiliView`, plus diagnostic log viewer and export.

### Security & Privacy
- Per-instance 32-hex random `authNonce` enforcement on local HLS proxy requests (`127.0.0.1`).
- Diagnostic logs and uncaught exception summaries redacted line by line in Rust (`bili_sanitize_diagnostic_line`) before storage or export.
- Strict no-auto-switch protection on risk control or `-101` comment write failures, preserving user drafts and selected slot.
- `BILI_AUTOMATION=0` production build strips all test automation paths and disallows synchronous `NSLog`.

### Compatibility
- Verified on iPad Pro 10.5 (`iPad7,3` / iOS 10.3.3 / `arm64`) with `tools/check_design.py`, 146 offline Rust unit tests, zero non-linker build warnings, and cold-start upgrade smoke testing.
- Real multi-account QR scan flows, live network dual-account comment posting/deletion, physical touch feel, and newer iPadOS versions are listed for community testing in [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md).
