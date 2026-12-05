<div align="center">

<img src="docs/assets/biliview_logo.png" width="120" height="120" alt="BiliView Logo" />

# BiliView

基于共享零依赖 Rust 核心的第三方哔哩哔哩客户端（iPad：Objective-C / UIKit 面向 iOS 10.3.3+；Android：Kotlin / 纯 View & Canvas 面向 Android 8.0+），不使用 WebView 与 Jetpack Compose。

[![Release](https://img.shields.io/github/v/release/mobula6/BiliView?style=flat-square&color=FB7299)](https://github.com/mobula6/BiliView/releases)
[![License](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](LICENSE)
[![iPadOS / iOS](https://img.shields.io/badge/iPadOS%20%2F%20iOS-10.3.3%2B%20(arm64)-007AFF?style=flat-square)](#兼容性)
[![Android](https://img.shields.io/badge/Android-8.0%2B%20(minSdk%2026)-3DDC84?style=flat-square)](#兼容性)

</div>

## 界面预览

截图采集自 iPad Pro 10.5（iOS 10.3.3）实机。

### 首页、主题切换与四边可停靠 Dock

| 浅色模式 · 底侧居中展开 Dock | 深色模式示例（支持手动或按日出日落自动切换） |
| :---: | :---: |
| <img src="docs/screenshots/home_light.jpg" width="440" alt="首页浅色界面 · 底侧居中展开 Dock" /> | <img src="docs/screenshots/home_dark.jpg" width="440" alt="首页深色界面 · 支持深色模式切换" /> |

<div align="center">
  <img src="docs/screenshots/dock_positions.jpg" width="880" alt="Dock 上下左右四边居中收缩胶囊与视觉引导图" /><br />
  <sub>四边停靠示意图（上 / 下 / 左 / 右 · 居中收缩胶囊）：长按拖拽可停靠屏幕四边及各边三档位置，轻扫切换展开与收缩胶囊</sub>
</div>

### 动态页分栏浏览

<div align="center">
  <img src="docs/screenshots/dynamic_split.jpg" width="820" alt="动态页视频与图文分栏展示" /><br />
  <sub>动态页横屏将视频动态（左）与图文、转发动态（右）分开展示</sub>
</div>

### 观影与评论区右栏原位展开

| 视频详情 (双层播控与双遍描边弹幕) | 全屏播放 (居中毛玻璃菜单与评论入口) |
| :---: | :---: |
| <img src="docs/screenshots/player_detail.jpg" width="440" alt="视频详情页" /> | <img src="docs/screenshots/player_fullscreen.jpg" width="440" alt="全屏播放器" /> |

| 点击评论蓝色关键词 (右栏原位展开搜索，主视频继续播放) | 点击评论者头像或昵称 (右栏原位打开主页，不整页跳走) |
| :---: | :---: |
| <img src="docs/screenshots/comment_inline_search.jpg" width="440" alt="评论区原位关键词搜索" /> | <img src="docs/screenshots/comment_inline_userspace.jpg" width="440" alt="评论区原位打开个人主页" /> |

### 双账号分身发送

| 评论区双账号选号浮窗 | iPad 双账号管理页 |
| :---: | :---: |
| <img src="docs/screenshots/dual_account_picker.jpg" width="440" alt="评论选号浮窗" /> | <img src="docs/screenshots/dual_account_manager.jpg" width="440" alt="双账号管理页" /> |

## 功能概览

- 推荐、热门、分区、搜索、关注动态、观看历史、稍后再看与收藏夹浏览；推荐与热门封面支持长按模糊后标记不感兴趣；动态页横屏将视频动态与图文动态分栏独立展示。
- 单 `AVPlayer` 实例配合本地回环代理实现 DASH 到 Range HLS 流式播放，支持 1080P60 与 H.264 4K50/4K60、分 P、字幕、倍速、后台音频播放及外接键盘快捷键；弹幕使用 60fps `CADisplayLink` 双遍描边渲染。
- 视频详情右栏、全屏 UP 主空间与动态详情共用同一套面板导航栈。点击评论区蓝色搜索关键词或用户头像时直接在评论栏内就地展开，主视频继续播放且不整页跳转，右栏支持全宽右滑退栈。
- 双账号分身发送：同时在系统 Keychain 保存两个 B 站账号。主账号负责日常浏览、三连、收藏与关注；评论和回复框发送按钮旁可呼出选号浮窗，为单条评论指定发送身份而不改主号、不刷新页面、不断开播放也不清空草稿。点击本人评论更多菜单支持按原作者槽位删评；遇风控或登录失效时保留输入与选号，不会自动切号重试。
- 四边 12 槽位悬浮玻璃 Dock：长按拖拽可停靠屏幕上下左右四边（如底部靠左、居中或靠右），支持轻扫收起胶囊与贴边隐藏；内置浅色与深色主题，可定时或按当地日出日落时间自动切换。
- 应用内支持检查 GitHub Releases 更新（默认仓库 `mobula6/BiliView`），端内诊断日志经 Rust 逐行脱敏后保存和导出。

## 安装

从 [Releases](https://github.com/mobula6/BiliView/releases) 下载对应平台的安装包与 `SHA256SUMS.txt`，安装前可校验文件完整性：

```sh
shasum -a 256 -c SHA256SUMS.txt
```

### iPad / iOS 10.3.3+（IPA）

- 下载 [v1.0.0](https://github.com/mobula6/BiliView/releases/tag/v1.0.0) 中的 `BiliView-<version>-iOS10.3.3.ipa`。
- 越狱或 TrollStore 环境直接导入 `.ipa` 即可安装；使用 AltStore、Sideloadly 或个人证书重签时，客户端不硬编码特定团队的 `kSecAttrAccessGroup`，覆盖安装可保留现有登录与设置（Bundle ID 为 `com.dsh.bilinative`）。

### Android 8.0+（APK）

- 推荐现代手机与平板下载 `BiliView-<version>-android-release-arm64-v8a.apk`，不确定设备架构时可下载通用包 `BiliView-<version>-android-release-universal.apk`（含 `arm64-v8a` 与 `armeabi-v7a`）。
- 凭据使用 `AndroidKeyStore` AES-256-GCM 加密存储；官方预构建包使用测试签名，支持覆盖升级或使用自有密钥重签/源码签名编译。

## 从源码构建

### iPad / iOS 10.3.3

项目不依赖 Xcode 工程文件，本地需准备 macOS Command Line Tools（`clang`、`ldid`、`zip`）、`iPhoneOS10.3.sdk` 与 Rust `aarch64-apple-ios` 工具链：

```sh
rustup target add aarch64-apple-ios

export IOS10_SDK="/path/to/iPhoneOS10.3.sdk"
BILI_AUTOMATION=0 tools/build.sh
```

生成的安装包与校验文件位于 `artifacts/BiliView-<version>-iOS10.3.3.ipa` 和 `artifacts/SHA256SUMS.txt`。

### Android（minSdk 26）

需配置 Android SDK + NDK（`27.3.13750724`）及 Rust `aarch64-linux-android` / `armv7-linux-androideabi` 目标，详细说明见 [android/README.md](android/README.md)：

```sh
rustup target add aarch64-linux-android armv7-linux-androideabi
BILI_AUTOMATION=0 tools/build_android.sh release
```

基于 Fork 分发时可通过 `BILI_GITHUB_REPO="<owner>/BiliView"` 修改应用内更新检查的仓库地址；对外分发构建请保持 `BILI_AUTOMATION=0` 以编译期关闭测试路径。

本地静态检查、Rust 单测与精简源码归档命令如下：

```sh
python3 tools/check_design.py
python3 tools/check_design_android.py
cd core && cargo test --offline && cd ..
bash tools/package_github_release.sh
```

## 兼容性

| 设备与系统 | 状态 | 说明 |
|---|---|---|
| iPad Pro 10.5 (`iPad7,3`) / iOS 10.3.3 (`arm64`) | 已实机验证 | 主力 iPad 开发与测试设备，浏览、播放、弹幕、双账号 UI 路径与打包流程均已实测 |
| Huawei MatePad 10.4 (`BAH3-W09`) / Android 10 (API 29) | 已实机验证 | 主力 Android 平板验证设备，横竖屏自适应、Media3 DASH 4K/HDR、60fps 弹幕、四边 Dock 与双账号 UI 均已实测 |
| LG V20 (`Snapdragon 820`) / Android 11 (API 30) | 已实机验证 | 主力 Android 手机与 80Hz 性能基准设备，竖横自动全屏与回正、AVC 解码、`2x` 弹幕、30fps 评论实时模糊及顶部渐进模糊均已实测 |
| 其他 iOS 10.3.x 至 iPadOS 18+ (`arm64` iPad) | 待社区验证 | 基于 `iPhoneOS10.3.sdk` 公开 API 编译，未在其他机型与高版本系统逐项实测 |
| 其他 Android 8.0 – Android 16 手机与平板 | 待社区验证 | 基于纯 Android `View` / `Canvas` 与 Media3 构建（含 16KB 页对齐），更多机型有待社区反馈 |

关于模块边界、设计规范以及尚未实网验证的项目边界，请参阅 [架构说明](docs/ARCHITECTURE.md)、[设计规范](docs/DESIGN.md) 和 [已知问题及验证边界](docs/KNOWN_ISSUES.md)。

## 许可与声明

源码基于 [MIT License](LICENSE) 开源，内置图标与图片生成脚本许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

BiliView 是独立开发的第三方学习与研究客户端，与 Bilibili（哔哩哔哩）无任何隶属、授权或合作关系。所有接口请求均在设备本地直接发起，请勿将本项目用于违反平台规则或侵犯版权的场景。
