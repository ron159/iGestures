---
version: alpha
name: iGestures
description: Native macOS 27 Liquid Glass mouse gesture utility with luminous trail optics and restrained geometric micro-motion.
colors:
  accent-default: "#007AFF"
  accent-tint-subtle: "rgba(0, 122, 255, 0.14)"
  status-success: "#34C759"
  status-success-tint: "rgba(52, 199, 89, 0.10)"
  status-warning: "#FF9500"
  status-warning-tint: "rgba(255, 149, 0, 0.10)"
  status-danger: "#FF3B30"
  status-danger-tint: "rgba(255, 59, 48, 0.10)"
  trail-core-white: "rgba(255, 255, 255, 0.92)"
  surface-canvas-light: "#FFFFFF"
  surface-canvas-dark: "#1C1C1E"
  surface-card-tint: "rgba(128, 128, 128, 0.045)"
  surface-pad-tint: "rgba(128, 128, 128, 0.035)"
  border-hairline: "rgba(128, 128, 128, 0.10)"
  grid-dot: "rgba(128, 128, 128, 0.07)"
  text-primary-light: "#1D1D1F"
  text-primary-dark: "#F5F5F7"
  text-secondary: "rgba(128, 128, 128, 0.85)"
typography:
  display:
    fontFamily: "-apple-system, 'SF Pro Display', sans-serif"
    fontSize: "26px"
    fontWeight: 700
    lineHeight: 1.2
    letterSpacing: "-0.02em"
  title:
    fontFamily: "-apple-system, 'SF Pro Display', sans-serif"
    fontSize: "17px"
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: "-0.01em"
  headline:
    fontFamily: "-apple-system, 'SF Pro Text', sans-serif"
    fontSize: "14px"
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: "0em"
  body:
    fontFamily: "-apple-system, 'SF Pro Text', sans-serif"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1.4
    letterSpacing: "0em"
  callout:
    fontFamily: "-apple-system, 'SF Pro Text', sans-serif"
    fontSize: "12px"
    fontWeight: 500
    lineHeight: 1.35
    letterSpacing: "0em"
  label:
    fontFamily: "-apple-system, 'SF Pro Text', sans-serif"
    fontSize: "11px"
    fontWeight: 500
    lineHeight: 1.3
    letterSpacing: "0.01em"
  mono:
    fontFamily: "'SF Mono', ui-monospace, monospace"
    fontSize: "12px"
    fontWeight: 500
    lineHeight: 1.4
    letterSpacing: "0em"
rounded:
  preview-sm: "10px"
  card-legacy: "10px"
  card: "14px"
  canvas: "16px"
  hud-preview: "19px"
  hud-diagnostic: "22px"
  hud-compact: "29px"
  full: "9999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "20px"
  sheet: "24px"
  onboarding: "28px"
components:
  button-glass-prominent:
    backgroundColor: "{colors.accent-default}"
    textColor: "{colors.trail-core-white}"
    typography: "{typography.body}"
    rounded: "{rounded.full}"
    padding: "6px 14px"
  button-glass-secondary:
    backgroundColor: "{colors.surface-card-tint}"
    textColor: "{colors.text-primary-light}"
    typography: "{typography.body}"
    rounded: "{rounded.full}"
    padding: "6px 12px"
  hud-preview-pill:
    backgroundColor: "{colors.surface-card-tint}"
    textColor: "{colors.text-primary-light}"
    typography: "{typography.body}"
    rounded: "{rounded.hud-preview}"
    height: "38px"
    padding: "9px 14px"
  hud-feedback-capsule:
    backgroundColor: "{colors.surface-card-tint}"
    textColor: "{colors.text-primary-light}"
    typography: "{typography.headline}"
    rounded: "{rounded.hud-compact}"
    height: "58px"
    padding: "12px 18px"
  hud-diagnostic-banner:
    backgroundColor: "{colors.status-warning-tint}"
    textColor: "{colors.text-primary-light}"
    typography: "{typography.headline}"
    rounded: "{rounded.hud-diagnostic}"
    height: "74px"
    width: "452px"
    padding: "12px 18px"
  shortcut-recorder-capsule:
    backgroundColor: "{colors.surface-card-tint}"
    textColor: "{colors.text-primary-light}"
    typography: "{typography.callout}"
    rounded: "{rounded.full}"
    height: "24px"
    width: "120px"
    padding: "0 8px"
  shortcut-recorder-recording:
    backgroundColor: "{colors.accent-tint-subtle}"
    textColor: "{colors.text-primary-light}"
    typography: "{typography.callout}"
    rounded: "{rounded.full}"
    height: "24px"
    width: "120px"
    padding: "0 8px"
  gesture-preview-tile:
    backgroundColor: "{colors.surface-card-tint}"
    rounded: "{rounded.preview-sm}"
    width: "76px"
    height: "54px"
  gesture-drawing-pad:
    backgroundColor: "{colors.surface-pad-tint}"
    rounded: "{rounded.canvas}"
    height: "300px"
    padding: "24px"
  help-surface-card:
    backgroundColor: "{colors.surface-card-tint}"
    rounded: "{rounded.card}"
    padding: "12px"
---

# Design System: iGestures

## Overview

**Creative North Star: "Precision Glass, Living Ink"（精密玻璃与活体光迹）**

iGestures 是原生 macOS 菜单栏工具。设置窗口用侧栏区分作用范围，列表供快速浏览，Inspector 编辑当前手势。绘制时以轨迹和短暂 HUD 提示状态，保持普通键鼠操作可用。动效服务于状态变化，空闲、失焦时停止持续动画。

**阅读约定**　顶部 YAML 是设计参考，保留原有 token 与单位。SwiftUI / AppKit 使用系统样式和逻辑点（pt），不要把示例色值和像素数直接写入代码。下文的规范约束新增与改动部分，标为“现状”的分支和数值来自静态源码，验收步骤尚需在目标系统执行。

### 入口与权限

- [IGesturesApp.swift](iGestures/App/IGesturesApp.swift) 的 `StatusBarController` 提供菜单栏入口。应用激活时可用 ⌘, 打开设置。Debug 启动还会主动显示设置，验收时仍须从菜单进入并验证关窗重开。
- 首次引导 `OnboardingView` 依次展示权限、触发键、预设和练习。保留跳过、返回与默认操作。26+ 用节点和可读步数，旧系统用文字步数。减少动态效果时用淡入淡出替代页面位移。
- [权限页](iGestures/UI/Settings/SettingsRootView.swift) 的 `PermissionsSettingsView` 显示输入监听、事件发送和辅助功能三项。首次引导、权限页与[权限辅助条](iGestures/UI/Settings/PermissionDragHelperView.swift) 随系统版本提供操作说明。macOS 27.3 起，提示点击“+”选取当前运行的 App，并提供复制 App 路径的操作。较早系统保留当前 App 的拖放图标，拖动期间隐藏浮条并让出鼠标命中区域，结束后恢复。浮条只在系统设置窗口外有可用空间时显示。保留在访达中显示与关闭按钮，用户返回后核对诊断和识别状态。见[应用与权限](docs/DEVELOPMENT.md#应用与权限)。

## Colors

设置的浅色、深色或跟随系统由 `InterfaceAppearance.preferredColorScheme` 和 `SettingsRootView` 应用。文字用系统主次前景色，控件用动态强调色，警告与错误同时配图标或文字。跨屏 HUD 另在明暗背景上检查对比度。

### Primary
- **System Dynamic Accent** (`Color.accentColor` / `NSColor.controlAccentColor`，Frontmatter 参考值 `{colors.accent-default}`): 用于核心主按钮（`.glassProminent`）、手势模板光迹主色、选中图标描边、快捷键录制聚焦高亮与默认屏幕轨迹色（支持用户在通用设置中自定义 `trailColor`）。
- **Accent Wash** (`Color.accentColor.opacity(0.14)`，Frontmatter 参考值 `{colors.accent-tint-subtle}`): 用于应用图标选中底色、快捷键录制激活态玻璃染色与网站预设选中行。

### Semantic Status
- **Verified Green** (`Color.green` / `NSColor.systemGreen`，`{colors.status-success}`): 仅表达明确正向结果——手势执行成功反馈、练习通过、训练完成 `Ready` 态与已授予权限标识。HUD 玻璃染色严格控制在 `8%–15%` 透明度（`{colors.status-success-tint}`）。
- **Attention Amber** (`Color.orange` / `NSColor.systemOrange`，`{colors.status-warning}`): 仅表达需要关注但不致命的状态——缺失权限提醒卡片、系统快捷键冲突、触发键冲突、未识别/歧义手势与待审核脚本。HUD 玻璃染色控制在 `10%` 透明度（`{colors.status-warning-tint}`）。
- **Critical Red** (`Color.red` / `NSColor.systemRed`，`{colors.status-danger}`): 仅用于动作执行失败、存储错误横幅、更新失败提示与破坏性删除操作。

### Neutral
- **Luminous Core White** (`{colors.trail-core-white}`): 光迹中心高光芯线与实时光头，确保任意色相的轨迹在亮/暗壁纸上都具备清晰中心轴。
- **Adaptive Neutral Tints** (`Color.primary.opacity(0.03–0.05)`，`{colors.surface-card-tint}` / `{colors.surface-pad-tint}`): 用于手势预览卡、画板底面与帮助页卡片，替代高对比实色灰块，自然透出底层窗口材质。
- **Hairline Stroke & Precision Grid** (`Color.primary.opacity(0.07–0.10)`，`{colors.border-hairline}` / `{colors.grid-dot}`): 用于卡片 1pt 极细描边与绘制画板 24pt 精密点阵。

### Named Rules
**The System Accent Sovereignty Rule.** 除用户主动设置的 `trailColor` 外，界面内所有强调色必须绑定 `Color.accentColor` / `NSColor.controlAccentColor`，严禁写死特定 RGB 品牌色破坏用户的 macOS 系统外观一致性。

**Glass Tint Ceiling.** 语义玻璃染色上限为 `15%`。当前 `OverlayController.feedbackTintColor` 的成功、警示和失败分别为 `8%`、`10%`、`10%`，取消无染色。监听聚焦可用 `14%`。

## Typography

**Display & UI Font:** San Francisco (`SF Pro Display` / `SF Pro Text`，通过 SwiftUI 语义字阶 `.largeTitle`、`.title2`、`.headline`、`.body`、`.callout`、`.caption` 调用)
**Monospace / Code Font:** `SF Mono`（`.system(.body, design: .monospaced)` / `.system(.caption, design: .monospaced)`）

**信息密度**　用系统语义字阶保持紧凑层级。列表名称优先于动作与范围摘要。下列字号是设计参照，实际字形与字重跟随系统。

### Hierarchy
- **Display** (`.largeTitle.bold()`, ~26pt, 700): 仅用于首次启动引导 `OnboardingView` 主标题。
- **Title** (`.title2.semibold()`, ~17pt, 600): 用于独立 Sheet（录制手势、动作编辑器、手势模板、配置集、命名动作、脚本库）顶部标题。
- **Headline** (`.headline`, ~14pt, 600): 用于权限总览状态、帮助页规则标题、诊断摘要与反馈 HUD 主文本（AppKit 14pt Medium）。
- **Body** (`.body` / `.body.weight(.medium)`, 13pt, 400–500): 用于侧边栏导航项、手势列表名称、表单控件与实时预览 HUD（AppKit 13pt Medium）。
- **Callout / Caption** (`.callout` / `.caption`, 11–12pt, 400–500): 用于动作摘要、应用范围副标题、表单辅助说明与侧边栏分组标题（保持原大小写 `.textCase(nil)`）。
- **Monospace** (`SF Mono`, 11–12pt, 500): 仅用于脚本编辑器源码、导入审核脚本预览与 Debug 徽标。

### Named Rules
**The Zero-Jitter Numerals Rule.** 自绘变化数值用等宽数字，优先复用 [LiquidGlassSupport.swift](iGestures/UI/Settings/LiquidGlassSupport.swift) 的 `numericIndicator`，减少动态效果时改用透明度过渡。原生导航副标题由系统排版。

## Layout

[部署目标](iGestures/Supporting/Config.xcconfig) 为 macOS 14 起的 Apple Silicon。**现状**　[SettingsRootView.usesSplitView](iGestures/UI/Settings/SettingsRootView.swift) 控制外层工作区。[GesturesSettingsView.swift](iGestures/UI/Settings/GesturesSettingsView.swift) 中的 `GestureMappingInspector` 按 `LiquidGlassStyle.isAvailable` 独立选择表单。两者的系统分支不同。

| 系统 | 设置窗口与导航 | 单选手势的编辑区 |
| --- | --- | --- |
| 14、15 | `legacyWorkspace` 固定 232 pt 侧栏，内容区内搜索，透明标题栏 | 并排编辑，预览 190 × 150 pt |
| 26.x、27.1 及以上 | `modernWorkspace` 统一工具栏，支持切换 Inspector | 分组表单，预览 220 × 148 pt |
| 27.0.x | 为避开窗口约束反复失效，外层回退到 `legacyWorkspace` | 仍用 26+ 分组表单和预览尺寸，玻璃能力保留 |

窗口挂载前按 `contentLayoutRect` 设置宿主视图尺寸。版本分支见 [SettingsWindowTests.testSplitViewAvailabilityAcrossMacOSVersions](iGesturesTests/SettingsWindowTests.swift)，测试只验证选择逻辑。

- **主设置窗口（`SettingsRootView`）**：
  - 尺寸：`minWidth: 900`, `idealWidth: 1100`, `minHeight: 600`, `idealHeight: 700`。
  - 窗口使用 `.fullSizeContentView`。以下三栏指标适用于现代工作区的手势页。
    1. **Sidebar (`NavigationSplitView`)**：宽度 `min: 236 / ideal: 264 / max: 340`，底部通过 `.safeAreaInset(edge: .bottom)` 挂载缺失权限提醒。
    2. **Content List (`List(.inset)`)**：承载目标范围下的手势列表，配备顶部统一工具栏搜索（`.searchable(placement: .toolbar)`）、主操作按钮（`New Gesture` + `More`）和右侧 Inspector 切换按钮（经 `ToolbarSpacer(.fixed)` 分隔）。
    3. **Inspector (`.inspector`)**：宽度 `min: 340 / ideal: 384 / max: 460`，采用 `.formStyle(.grouped)`，底部使用 `.safeAreaInset(edge: .bottom)` 挂载排序/复制/删除玻璃工具条。
- **辅助窗口与 Sheet 节奏**：
  - `OnboardingView`：`660 × 560` 固定舒适比例，内边距 `28pt`。
  - [GestureHelpView](iGestures/UI/Settings/GestureHelpView.swift)：最小 530 × 430 pt，理想 610 × 660 pt。在当前应用手势和最近诊断之间切换。26+ 用顶栏分段控件（最大宽 320 pt），旧系统放在标题下。打开帮助页练习时暂停实时手势，离开时解除练习暂停。
  - [GestureRecorderSheet](iGestures/UI/Settings/GestureRecorderSheet.swift)：最小 560 × 480 pt，理想 640 × 700 pt，滚动内容内边距 24 pt。26+ 底栏用 `.safeAreaInset` 和 `AdaptiveGlassGroup`，旧系统用分隔线和独立底栏。
  - `GestureActionEditorSheet` / `ActionPresetLibraryView` / `ScriptLibraryView`：统一 `20–24pt` 外边距、`12–16pt` 区块垂直节奏与 `8pt` 按钮组间距。
- **对齐控制尺度**：自定义下拉菜单与范围按钮遵循 `SettingsAlignedControlMetrics`（标签宽 `166pt`、控件宽 `190pt`），右侧窄屏通过 `ViewThatFits(in: .horizontal)` 自动折行，避免截断。

## Elevation & Depth

iGestures 采用 **Liquid Glass 光学分层 + 极简中性面** 的混合深度体系：工作区内部尽量平面克制，只将真正“悬浮于内容之上”的操作层提升为玻璃层。

- **Layer 0 — 窗口与侧边栏**：按上表选用系统导航或并排布局，不手绘伪阴影。
- **Layer 1 — 内容内嵌卡片（Flat Tonal Layer）**：手势预览块、画板区域、帮助页规则卡片与图标选择瓦片使用 `Color.primary.opacity(0.035–0.05)` 填充 + `1pt` `Color.primary.opacity(0.07–0.10)` 描边，**不加外阴影**。
- **Layer 2 — 浮动控件**　SwiftUI 自定义按钮、卡片和胶囊优先复用 `.adaptiveGlassButtonStyle`、`.adaptiveGlassCard`、`.adaptiveGlassCapsule`。现代工作区的原生工具栏直接用 `.glassProminent`，快捷键控件自行管理 AppKit 玻璃视图。
- **Layer 3 — 屏幕浮层**　多显示器透明轨迹画布不加窗口阴影。预览和结果 HUD 在 `.statusBar` 层显示，保留窗口阴影。26+ 用 `NSGlassEffectView`，旧系统用窗口背景色。
- **失焦降噪**　26+ 的 `.adaptiveWindowFocusOpacity()` 随 `appearsActive` 变化，以 0.18 秒过渡到默认 0.72 不透明度，图标选择描边用 0.45。14、15 不应用该修饰效果。

### Named Rules
**The Chrome-Only Glass Rule.** Liquid Glass 只用于浮动控制层、胶囊指示器与 HUD；绝不给滚动列表的每一行或大面积表单背景套用 `.glassEffect()`，否则会破坏可读性并增加合成开销。

**The Accessibility Solid-Surface Fallback Rule.** 降低透明度时保障控件和轨迹可读。现状有差异：`GlassSurface` 和快捷键录入使用实色背景，屏幕轨迹改用不透明 4 pt 描边。26+ [OverlayController.panelContent](iGestures/UI/Overlay/OverlayController.swift) 仍创建 `NSGlassEffectView`，结果面板取消染色。不能据此保证所有系统玻璃都变成实色。

## Shapes

所有圆角强制采用 **Continuous Curvature（`.continuous` 超椭圆曲线）**，根据容器面积形成清晰的嵌套圆角阶梯：

- **小缩略图 / 行内选择器（`10pt`）**：列表行缩略图、网站预设选择器按钮、旧系统卡片。
- **标准卡片与瓦片（`14pt`）**：应用图标选择卡、侧边栏权限提示卡、引导页检查清单卡、帮助页规则/诊断卡片。
- **画布与大预览卡（`16pt`）**：Inspector 顶部预览、`GestureDrawingPad` 与 `GesturePracticePad`。
- **胶囊与药丸（`Capsule()` / 高度一半）**：
  - `ShortcutRecorderControl`：高度 `24pt`，圆角 `12pt`。
  - `previewPanel`（实时识别预览 HUD）：高度 `38pt`，圆角 `19pt`。
  - `feedbackPanel`（执行结果 HUD）：单行紧凑态高 `58pt` 圆角 `29pt`；带诊断按钮展开态高 `74pt` 圆角 `22pt`。
  - 分类筛选标签、训练阶段胶囊、引导步骤指示胶囊：全圆角 `Capsule()`。

## Components

**设计节拍**　即时反馈 100–150 ms，常规状态切换 180–260 ms，画布或浮层过渡 220–320 ms。具体状态参考下方实现。避免阻塞操作或整张卡片大幅弹跳。

### Buttons & Glass Controls
- **Primary Action**　`.adaptiveGlassButtonStyle(prominent: true)` 在 26+ 使用 `.glassProminent`，14、15 使用 `.borderedProminent`。每个窗口或 Sheet 同时只强调一个主操作，如新建、保存或完成。
- **Secondary / Toolbar Actions**　次要操作使用 `.adaptiveGlassButtonStyle()`。自定义浮动按钮组复用 `AdaptiveGlassGroup(spacing: 8)`，例如录制页和 Inspector 的底栏。
- **Icon-Only & Destructive**　表格行内操作可用 `.buttonStyle(.borderless)`。Inspector 删除提供文字和图标，紧凑版使用带帮助与辅助功能标签的图标。两种布局都先显示确认对话框。

### Luminous Gesture Trail (`LuminousTrailGeometry` & `OverlayController`)
- **三层光学结构：** 外层柔光（`glowLayer`, `1.55×` 半径, `shadowRadius: 8.5`, `28%` 填充 + `95%` 阴影光晕）+ 中层饱和光带（`bodyPath`, `maxRadius: 2.8pt`, `95%` 不透明度）+ 内层高光芯线（`corePath`, `0.45×` 半径, `92%` 白色）+ 实时光头（`headOrbLayer`, `4.8pt` 直径）。
- **转角保真：** 使用固定锚点直线段合并（`endOfStraightRun`）与 Chaikin 细分，确保急转弯在绘制增长过程中始终锐利、不向后抖动。
- **现状**　`LiquidGlassSupport.swift` 的 `LuminousTrailGeometry` 根据速度平滑调节线宽。屏幕光轨要求 26+ 且未开启降低透明度。旧系统用 4 pt 描边。
- **匹配与结果**　[OverlayController](iGestures/UI/Overlay/OverlayController.swift) 在预览切换到新匹配时触发 80 ms 光头脉冲。收起时按预览匹配状态播放收束（240 ms）或淡出（130 ms）。这一步不确认动作成功。减少动态效果时跳过脉冲和收束，仍保留绘制路径。

### Floating HUD Capsules (`previewPanel` & `feedbackPanel`)
- **开关组合**　通用设置中，关闭轨迹会同时停止实时预览，仍可显示结果。关闭识别反馈会隐藏预览和结果，仍可绘制轨迹。两者都开启时才可能显示实时预览。诊断缓冲独立于显示开关，见 [AppModel](iGestures/App/AppModel.swift) 和 [OverlayEventBuffer.setEnabled](iGestures/Core/EventTap/OverlayEventBuffer.swift)。
- **Live Preview Pill（`previewPanel`）**　跟随光标偏移 (+20, −55) pt 并限制在当前显示器 `visibleFrame` 内，高度 38 pt，宽度随文案在 148–340 pt 之间调整。
  - 首次出现时缩放并淡入（140 ms），切换匹配时更新动作图标和文字。减少动态效果时跳过缩放和宽度补间。
- **Feedback HUD**　开启反馈时，以指针所在屏幕可见区底边上方 48 pt 为基准居中。常规 332 × 58 pt，停留 1.4 秒。诊断 452 × 74 pt，停留 6 秒，点击 `Inspect…` 进入帮助页诊断。只有诊断面板接收点击，预览、轨迹和普通反馈均透传。
  - **执行结果**　成功为绿色，未匹配或歧义为橙色，执行失败为红色，取消用次级标签色。入场上浮 6 pt 并缩放（200 ms），退场 160 ms。成功图标居中轻弹，未匹配、歧义或失败时图标轻摇。减少动态效果时取消位移、缩放与摇动，保留淡入淡出和语义提示。

### Gesture Preview & Drawing Pads (`GestureTemplatePreview`, `GestureDrawingPad`, `GesturePracticePad`)
- **回放**　活动窗口且允许动效时，点击 Inspector 预览可重播约 0.85 秒的轨迹。列表仅在启用行悬停 260 ms 后重播，离开即停止。缩略图不接管行点击。
- **画板**　录制区高 300 pt，绘制时突出光标附近的 24 pt 点阵。帮助页练习复用 `GestureDrawingPad`（260 pt），引导练习用 `GesturePracticePad`（250 pt）。保留交互画板的辅助功能名称和提示。

### Recording & Training Indicators (`GestureRecorderSheet`, `ShortcutRecorderView`, `TriggerButtonRecorderView`)
- **录制与保存**　[训练默认值](iGestures/Core/Gesture/GestureTrainingSession.swift) 为 3 次采样、2 次测试。节点和文字同步反馈进度。拒绝样本用橙色提示，减少动态效果时保留颜色并去掉位移。训练就绪、输入兼容、名称及动作有效后才能用默认操作保存。写入时禁止重复提交和交互关闭，失败时保留草稿并显示错误。
- **快捷键**　点击 [ShortcutRecorderControl](iGestures/UI/Settings/ShortcutRecorderView.swift) 后按组合键。按[录入规则](iGestures/Core/Shortcut/ShortcutRecordingSession.swift)，无修饰 Esc 取消并恢复，普通 Delete 清空。控件失焦、隐藏或窗口失活时取消监听。
- **触发键**　`SettingsRootView.swift` 中的 `TriggerButtonRecorderView` 仅在 Tap 运行时可用，接收鼠标按钮或键盘键。再次点录制按钮可取消，失焦、离开或 Tap 停止也会取消。两类录入的监听动效只在捕获时运行，减少动态效果时保留静态指示。

### Sidebar, Gesture List & Inspector (`GesturesSettingsView`, `SettingsRootView`)
- **侧边栏**　选全局、分组或应用后，在目标内按手势名或动作摘要搜索。全局和设置行最小高 38 pt，可展开的分类标题 34 pt，分组和应用子项 30 pt。现代布局悬停时计数切换为添加按钮，旧布局并列显示。
- **手势列表**　加载时显示进度，空列表提供录制入口，存储错误独立显示。`GestureLibraryRow` 用 `ViewThatFits` 在 76 × 54 pt 预览与 42 × 40 pt 紧凑预览间切换，窄布局允许名称和摘要各两行。禁用时预览与文字降至 48% 不透明度，开关仍可用。
- **Inspector 切换**　单选时编辑当前手势，保留多选与右键菜单路径。切换选择时由 `draftMappingID` 标识原草稿，先提交旧名称再同步新值，避免用 `.id(mapping.id)` 重建整个编辑区。
- **图标选择器 & 窗口布局预览：** `ApplicationIconPicker` 使用平滑框选过渡（`matchedGeometryEffect`）；`CustomWindowActionEditor` 窗口块位置/尺寸变化使用 `.snappy(duration: 0.22)` 补间动画。

## Do's and Don'ts

### Do:
- **Do** 使用与系统版本相符的原生窗口、工具栏、搜索和 Inspector。布局和玻璃支持分别判断。
- **Do** 为每一处新增动效提供 `accessibilityReduceMotion` 降级分支（移除位移/缩放/脉冲，保留清晰的透明度与语义色彩切换）以及 `accessibilityReduceTransparency` 实色退化。
- **Do** 保证所有持续型微动效（监听脉冲、光点闪烁、网格响应）仅在激活态运行，失焦、隐藏或空闲时立即停止，维持零后台空转。
- **Do** 自绘计数使用 `.monospacedDigit()`，遵循[数值过渡规则](#typography)，避免变化时挤压相邻控件。
- **Do** 同步维护[英文与简中资源](iGestures/Resources/Localizable.xcstrings)、`accessibilityLabel` 和 `accessibilityValue`。只对装饰图标和冗余缩略图使用 `.accessibilityHidden(true)`。

### Don't:
- **Don't** 在非浮动内容区域（如每一条手势列表行、整个设置页底板）叠加 `.glassEffect()`，避免多层毛玻璃互叠导致对比度下降和 GPU 掉帧。
- **Don't** 使用硬编码品牌色覆盖 macOS 系统强调色，或使用超过 `15%` 透明度的重色玻璃染色。
- **Don't** 添加阻塞交互的“仪式感长动画”（例如超过 `400ms` 的弹窗入场、不可打断的庆祝特效或带弹跳晃动的大卡片）。
- **Don't** 在事件回调或 HUD 动画路径中引入第三方 UI/动效依赖，也不要在 Event Tap 线程执行任何视图布局或识别预览计算。
- **Don't** 为不存在的跨平台场景发明 Web/iOS 风格的导航栏或悬浮 FAB；一切交互优先符合 macOS 键鼠指针精度与多窗口焦点习惯。

## 界面防退化

按改动选择下列操作，结合[本机验收](docs/VERIFICATION.md#本机验收)记录实测系统、输入设备、应用身份和未覆盖项。静态核对不能替代实机验证。

1. **窗口和编辑**　按[版本分支](#layout)打开设置，缩至最小再放大，检查侧栏、长名称、搜索和删除确认。编辑 A 的名称后直接选 B，确认只修改 A。切换中英文、浅深色，检查紧凑布局的开关和主操作可达。
2. **权限与录入**　在获授权的测试环境分别核对应用选择器和旧版拖放，确认当前应用身份、辅助条停靠和返回后的权限状态。录快捷键时取消、清空或切换窗口，确认不再捕获后续输入。用 VoiceOver 核对权限状态、图标按钮及画板提示。
3. **训练与显示**　录入有效和被拒样本，检查进度、保存条件和错误时的草稿。开启减少动态效果后仍能辨认拒绝状态。降低透明度后检查轨迹与控件对比度。
4. **多屏和诊断**　分别切换轨迹与识别反馈，核对四种组合。在屏幕边缘绘制，检查预览不越界、普通反馈不截获点击。区分预览匹配与执行失败。点击诊断按钮进入帮助页，再让浮层超时消失，从菜单栏 `Diagnose Last Gesture…` 复查最近诊断。
