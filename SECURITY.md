# Security Policy

BiliView 是采用 MIT 协议开源的第三方 iPad 客户端。所有媒体流、封面、评论与弹幕请求均在设备端直接向公开接口发起，不经过任何第三方中转服务。应用内更新检测经由 Rust 核心校验语义版本，仅放行 `https://github.com/` 的正式 Release 链接，自动忽略 `draft` 与 `prerelease`。

## 凭据存储与双账号隔离

扫码登录获得的 Cookie 与 `bili_jct` 经由 `BNKeychain` 存入系统 Keychain，访问级别设置为 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`（不启用 iCloud 同步）。Slot 0 保留 `"bilibili"` 服务名以兼容旧版升级继承主账号，Slot 1 独立保存在 `"bilibili_slot_1"`；写入时均不硬编码个人签名团队前缀，以兼容 AltStore、Sideloadly 等重签工具。

Rust 核心按显式槽位拼接发评、回复与删评所需的 Cookie 和 CSRF，禁止跨槽位回退或借用；接口遇到风控或 `-101` 登录失效时不会自动切换到另一账号重试。登录凭据从不写入 `NSUserDefaults`、日志文件或截图。

## 本地回环 HLS 代理

`BNHLSProxyServer` 仅监听 `127.0.0.1` 的临时端口，不向局域网开放。每个代理实例初始化时通过 `arc4random_buf` 生成 32 位十六进制随机 `authNonce`，播放列表与分片请求必须携带匹配令牌，缺失或错误均返回 `HTTP 403 Forbidden`。代理使用无持久化的 `ephemeralSessionConfiguration` 拉取上游分片，内存缓存驻留于 `NSCache` 并在系统内存警告时清空。

## 诊断日志脱敏

`BNLogManager` 中的运行事件、轮转日志与未捕获异常摘要在写入磁盘、界面展示或导出前均经 `bili_sanitize_diagnostic_line` 做逐行幂等脱敏，清除 `Cookie:` / `Set-Cookie:` 请求头、`SESSDATA` / `bili_jct` / `DedeUserID` / `access_token` / `refresh_token` / `auth_code`、本地代理令牌路径段，以及沙盒容器 UUID 和本机目录前缀。`BILI_AUTOMATION=0` 正式构建会在编译期剥离测试入口并禁止同步 `NSLog`。

## 漏洞披露

如发现凭据漏脱敏、本地代理越权或 Rust FFI 内存安全隐患，请勿在公开 Issue 中粘贴未脱敏的 Cookie、设备 UDID 或原始抓包。可通过仓库的 **Security Advisories** 私密提交漏洞报告，或在「设置 -> 诊断与日志」导出并核对脱敏结果后再提交最小复现说明。
