# BiliView 架构说明

## 1. 分层与边界

BiliView 由 Rust 业务核心与 Objective-C / UIKit 原生界面两部分构成，不使用 `WKWebView`、SwiftUI 或 iOS 11+ 编译期独占 API：

```
UIKit / AVFoundation (Objective-C, ios/)
  AppDelegate / BNRootViewController / BNPanelNavigationController
  Pages (Home, Dynamic, Search, Me, Settings, AccountManager, UserSpace)
  Player & Media (BNPlayerView, BNHLSServer, BNDanmakuView, BNSubtitleView)
  Transport & Storage (BNBiliClient, BNImageLoader, BNKeychain, BNUpdateChecker)
        |
        | C ABI (core/include/bili_core.h, UTF-8 / versioned JSON)
        v
Rust Static Library (libbili_core.a, aarch64-apple-ios)
  WBI & URL builder   (wbi.rs, md5.rs)
  Session & DualSlot  (state.rs, login.rs, social.rs)
  Feed / Comment / DM (model.rs, content.rs, comment.rs, danmaku.rs)
  Media & CDN         (dash.rs, media.rs, player.rs, cdn.rs)
  Utilities           (json.rs, theme_schedule.rs, update.rs, diagnostics.rs, startup.rs)
```

Rust 侧负责签名计算、请求 URL 构造、双账号会话与 CSRF 隔离、API 响应解析和结构规范化、弹幕按段合并索引、DASH `sidx` Range 映射与多 CDN 评分、NOAA 日出日落时间、日志脱敏及 GitHub Release 校验。Objective-C 侧处理 UIKit 布局与渲染、触摸手势、系统 Keychain 读写、`NSURLSession` 传输以及 `AVPlayer` 与本地回环 HLS 代理控制。保留 `NSURLSession` 在 UIKit 侧可以直接继承系统的 ATS、代理与任务取消行为，避免再维护第二套 HTTP 运行时。

所有跨语言调用都必须经过 [core/include/bili_core.h](../core/include/bili_core.h) 中的公开函数声明。Rust 返回的每个非空 `char *` 字符串均由调用方调用 `bili_string_free` 释放一次，Rust 不持有 Objective-C 传入的临时字符串指针。

## 2. 模块清单

### Rust 核心 (`core/src/`)

| 模块 | 职责 |
|---|---|
| `state.rs` | 共享访客态（buvid3/buvid4 与 WBI 密钥）、双账号 `[AccountSlot; 2]`、`main_slot` 与 `default_comment_slot`、Dock 与主题状态 |
| `login.rs` | 扫码登录流程、Cookie 解析、目标槽位绑定及同 UID 重复登录拦截 |
| `social.rs` | 点赞/投币/收藏/关注状态机，严格按显式槽位构造发评、回复与删评表单，风控与 `-101` 解析 |
| `wbi.rs`, `md5.rs` | WBI `mixinKey` 提取、参数排序、百分比编码与 `w_rid` 签名 |
| `model.rs`, `content.rs` | 推荐、热门、搜索、视频详情、合集、动态、专栏、个人收藏/历史/稍后再看与 UP 主空间解析 |
| `comment.rs` | 评论分页、热门回复预览、楼中楼详情、表情图片、附图尺寸、搜索热词跳转与 `@用户` 补全 |
| `danmaku.rs` | Protobuf 弹幕分段解码、去重合并及按播放器时间推进的轨道调度 |
| `dash.rs`, `media.rs`, `player.rs`, `cdn.rs` | `avc1`/`aac` 轨道筛选（含 4K50/4K60 Level 校验）、MP4 `sidx` 解析、播放器状态机与 CDN 健康分 |
| `theme_schedule.rs`, `update.rs`, `diagnostics.rs`, `startup.rs`, `json.rs`, `ffi.rs` | NOAA 日出日落定时计算、GitHub Release 版本校验、诊断日志全行脱敏、启动计时、`json` 解析及 C ABI 导出 |

### Objective-C 层 (`ios/`)

- 入口与网络：`ios/App/` 包含 `main.m`（关闭标准描述符阻塞隐患并禁止同步 `NSLog`）和 `AppDelegate.{h,m}`；`ios/Network/` 包含支持 `-2` 无账号 / `-1` 主账号 / `0` / `1` 显式槽位的 `BNBiliClient`、多路对冲 `BNHedgedFetcher`、网络监控 `BNNetworkMonitor` 以及更新检查 `BNUpdateChecker`。
- 导航与页面：`BNRootViewController` 协调全局页面与四边 12 槽位可拖拽 `BNDockView`；`BNNavigationController` 提供全宽右滑退栈与系统底角手势让位；`BNPanelNavigationController` 统一视频详情右栏、全屏 UP 主空间与动态详情的内联叠栈。
- 评论与账号：`BNCommentsViewController` 与 `BNCommentDetailViewController` 通过 `BNCommentComposerView`、`BNCommentAccountPopoverView` 与 `BNEmojiPickerView` 处理发评与选号；账号配置集中在 `BNAccountSession` 与 `BNAccountManagerViewController`。
- 媒体与基础设施：`BNPlayerView` 管理单个 `AVPlayer` 与双层播控栏，`BNHLSServer` 提供本地 Range 代理，`BNDanmakuView` 使用 `CADisplayLink` 双遍描边绘制 60fps 弹幕；`BNImageLoader` 在后台做 `BGRA8888` 预解码并用 `CADisplayLink` 合批回调，`BNKeychain` 负责凭据存储，`BNLogManager` 托管日志脱敏与轮转。

## 3. 双账号会话隔离机制

双账号模式下浏览身份与评论发送身份彼此独立，凭据与请求头在 Rust 和 UIKit 两层做硬隔离。

在持久化层面，Slot 0 沿用既有 `"bilibili"` Keychain 服务名，老版本覆盖升级可直接继承主账号；Slot 1 独立写入 `"bilibili_slot_1"`，两者均不硬编码个人团队前缀以兼容第三方签名重装。扫码登录 Slot 1 时，Rust 侧比对 UID 并拒绝与另一槽位相同的账号，避免重复绑定或覆盖已有凭据。

在网络层与界面通知层面，首页、热门、搜索、动态、播放、投币、点赞、收藏与关注固定从 `main_slot` 取凭据；发表评论、回复与删除评论则要求调用方传入明确的槽位编号 `0` 或 `1`，由 Rust 直接读取对应槽位的 `SESSDATA` 与 `bili_jct` 构造请求，不跨槽回退或借用。切换发送身份或仅更新副号时，UI 只响应 `BNAccountSlotsDidChangeNotification` 更新头像与设置文本，不重载内容列表，也不中断视频播放与草稿输入；仅当 `main_slot` 变化时才派发 `BNAccountDidChangeNotification`。评论写接口返回 HTTP 412、风控错误码或 `-101` 时，客户端原地保留草稿和当前选号并给出明确提示，不自动换号重试。

## 4. 媒体播放管线

整个应用只创建一个活跃 `BNVideoDetailViewController` 和一个 `AVPlayer` 实例，不以整段预下载作为默认播放方式，也不捆绑软件转码库：

1. Rust 按硬件解码上限筛选 H.264 (`avc1`) 视频流和最高码率 AAC 音频，解析初始化段与 `sidx` 分片索引生成字节区间表。
2. `BNHLSProxyServer` 仅监听 `127.0.0.1` 的系统分配端口，并在初始化时生成 32 位十六进制随机 `authNonce`。播放列表和分片请求的 URL 必须包含该令牌，否则本地返回 `403`。
3. 面对 4K50 / 4K60 等高规格视频，适配层在 `master.m3u8` 的 `CODECS` 申报中钳制 Level 标识以触发 iOS 10.3.3 硬解路径，并结合分片对冲、卡顿重试看门狗和进度条已缓冲区间提示保障流畅起播。

## 5. 构建脚本与卫生门禁

- `tools/build.sh`：不依赖 Xcode 的命令行构建脚本，依次运行设计检查、Rust `aarch64-apple-ios` Release 编译、Objective-C 编译和 `ldid` 签名，输出 `.ipa` 与纯净 `SHA256SUMS.txt`。对外构建应设为 `BILI_AUTOMATION=0` 以编译期关闭全部测试入口。
- `tools/check_design.py`：静态检查 `ios/` 源码，拦截硬编码色值、数字圆角、直接调用系统字体、`WKWebView` 及 iOS 11+ 独占符号。
- `tools/package_github_release.sh`：将公开源码复制至独立临时目录并执行 7 项门禁（检查内部目录、设备标识、本机路径、同步 `NSLog`、Cookie 令牌、二进制残留及 CI YAML 语法），生成纯净源码快照 `BiliView_GitHub_v<version>.zip`。
