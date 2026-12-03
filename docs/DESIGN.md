# BiliView 设计系统规范

应用内所有页面与组件均须通过 `ios/UI/BNTheme.h` 和 `BNComponents` 获取颜色、字体、圆角、间距与动效参数，由 `tools/check_design.py` 在构建期强制检查。

## 1. 主题调色板

客户端默认使用深色外观，让视频画面成为视觉重心；浅色模式使用暖奶油白底、深海军蓝文字与品牌粉强调色，两套调色板的文本对比度均经过校准。

| 语义角色 (`BNColorRole`) | 浅色模式 (Light) | 深色模式 (Dark) | 用途 |
|---|---|---|---|
| `Background` / `BackgroundElevated` | `#FBF8FA` / `#FFFFFF` | `#11131C` / `#181B27` | 页面底层与抬升容器 |
| `Surface` / `ReplyBox` | `#FFFFFF` / `#F7F5FA` | `#1E2230` / `#212634` | 卡片、弹窗底面与楼中楼引用块 |
| `TextPrimary` / `TextSecondary` | `#22243A` / `#545A70` | `#F4F3F8` / `#AEB4C6` | 标题、正文与次级说明 |
| `Accent` / `AccentText` | `#FB7299` / `#BE2E5E` | `#FB7299` / `#FF8CB0` | 品牌高亮与可点击文字 |
| `PlayerMenuScrim` / `DockGlassTint` | 半透明叠加 | 半透明叠加 | `UIVisualEffectView` 玻璃半透明蒙层 |

主题切换时 `BNTheme` 缓存已解析调色板，配合延迟模糊重建避免在快速滑动首页或动态流时掉帧。

## 2. 排版尺度 (`BNTextRole`)

iOS 10.3.3 不支持 `UIFontMetrics`，因此字号、字重、行高和行距集中定义在 `BNTextRole`：

- 首页与通用页面：`PageTitle` (22pt Semibold)、`SectionTitle` (16pt Semibold)、`CardTitle` (14.5pt Medium)、`Body` (14pt Regular)、`Meta` (12pt Regular)、`Micro` (11pt Medium) 和 `DockLabel` (10.5pt Medium)。
- 视频详情与播放器：`DetailTitle` (18pt Semibold)、`DetailAuthor` (15pt Semibold)、`PlayerTitle` 与 `PlayerControl` 适配双层播控栏，`PlayerMenu` (15pt Medium) 用于 `136pt` 居中画质和倍速菜单。
- 评论与设置：`CommentBody` (16pt Regular)、`CommentName` (14pt Medium)、`CommentPreview` (14.5pt Regular)、`SettingTitle` (16pt Regular)。播放量、时长与点赞计数统一通过 `monospacedFont:` 等宽数字字体绘制，防止计数跳动时行宽抖动。

## 3. 间距、圆角与 iOS 10 渲染守卫

排版采用 `4pt` 栅格（`BNSpace`）：宽屏边距 `24pt`，紧凑边距与面板内边距 `16pt`，视频网格由 `BNVideoGridLayout` 按可用宽度动态排列 1 至 4 列，可点击控件触区不少于 `44×44pt`。组件圆角取自 `BNRadius`：标签 `3pt`、等级徽章 `6pt`、按钮控件 `8pt`、视频封面 `10pt`、内容卡片与弹出菜单 `12pt`、评论侧栏卡片 `16pt`。

悬浮 Dock 高度固定为 `50pt`，圆角锁定为 `BNRadiusDock = 25pt` 并配合临界阻尼弹簧动画。iOS 10.3.3 的 `CABackdropLayer` 在父视图尺寸过冲或祖先视图 `alpha` 渐变时容易出现白闪或丢模糊，因此 Dock 与全屏 `•••` 面板均保持外层容器不透明，改为协调过渡模糊效果及内部子视图透明度。

## 4. 图标与无障碍适配

常规线性图标出自 MIT 协议的 Tabler Icons；非标准线性素材（视频卡角标、`LV0-LV6` 等级徽章、`UP` 与置顶标签、投币 22 娘插画与播控弹幕图标）由 `tools/generate_original_assets.py` 在构建期生成，App 图标从 `docs/assets/b3-cream-danmaku-v1.svg` 超采样导出 10 种尺寸不透明 PNG，不使用 `SF Symbols`。

动效时长统一取自 `BNMotion*`（`Press` 0.14s、`Release` 0.18s、`Fade` 0.20s、`Panel` 0.28s、`Page` 0.34s、`Fullscreen` 0.38s，弹簧阻尼 `0.94`），开启系统「减弱动态效果」时直接落到终态，开启「降低透明度」时自动回退为纯色底板。安全区通过 `topLayoutGuide`、`bottomLayoutGuide` 与运行时兼容封装取得。
