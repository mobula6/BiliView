# Changelog

All notable changes to BiliView are documented in this file.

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
