# Contributing to BiliView

欢迎反馈问题、补充真机测试结果或提交改进 PR。如果计划提交涉及架构调整或跨模块变更的 PR，建议先开 Issue 说明改动范围，确认一致后再开始实现。

## 工程边界与编码规范

详细分层定义见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 与 [core/include/bili_core.h](core/include/bili_core.h)：

- 签名、双账号会话隔离、接口拼接、数据解析、弹幕调度、DASH 分片决策和日志脱敏放在 `core/src/`；UIKit 渲染、触摸手势、Keychain 读写和 `AVPlayer` 控制放在 `ios/`。跨语言调用必须通过 `core/include/bili_core.h` 中的声明，Rust 返回的 `char *` 指针由调用方用 `bili_string_free` 释放一次。
- 代码须兼容 iOS 10.3.3 编译与运行：不得使用 `safeAreaInsets`、`systemImageNamed:`、`UIFontMetrics`、`UINavigationBarAppearance` 等 iOS 11+ 独占符号，也不引入 `WKWebView` 或 SwiftUI。安全区统一通过 `BNRuntimeSafeAreaInsets` 与 `topLayoutGuide`/`bottomLayoutGuide` 处理。
- 颜色、字号、圆角、间距和动效参数从 `BNTheme` 和 `BNComponents` 取用，不在页面控制器中写死十六进制色值、数字圆角或系统字号。
- 全应用共用一个 `AVPlayer` 和一个本地 Range HLS 代理（`BNHLSServer`）；不要添加第二套播放器、FFmpeg 转码或整段预下载兜底。
- `ios/` 目录下禁止直接调用 `NSLog(`，运行时诊断统一经 `BNLogManager` 脱敏。

`ios/Resources/Icons/` 下非 Tabler 的图标和插画由 [tools/generate_original_assets.py](tools/generate_original_assets.py) 生成，应用图标由 [tools/generate_biliview_icon.py](tools/generate_biliview_icon.py) 基于 [docs/assets/b3-cream-danmaku-v1.svg](docs/assets/b3-cream-danmaku-v1.svg) 导出。新增或修改资源时请同步更新 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 `ios/Resources/THIRD_PARTY_NOTICES.txt`。

## 提交前验证

提交 PR 前请在项目根目录运行以下检查，并在说明中如实注明哪些行为经过真机实测、哪些属于静态检查或未验证项（例如高版本 iPadOS、真实双账号写操作或物理手势）：

```sh
python3 tools/check_design.py
cd core && cargo test --offline && cd ..
BILI_AUTOMATION=0 tools/build.sh
bash tools/package_github_release.sh
```

请确认提交内容和附带的日志中不包含真实账号 Cookie、设备 UDID 或本机用户目录路径。
