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

iGestures 是一款运行在菜单栏（`LSUIElement`）的原生 macOS 鼠标手势工具。它的工作模式属于 **Operate（高效操作型）**：在日常使用时完全隐身，只在用户按住触发键绘制轨迹的几百毫秒内，以一条通透、锐利、带有物理光感的手势光迹与悬浮玻璃胶囊提供即时反馈；在打开设置窗口时，则完全融入 macOS 27 的原生 Liquid Glass 桌面秩序。

整体界面严格遵循 macOS 27 Human Interface Guidelines 的骨架（统一工具栏、三栏 `NavigationSplitView` + `.inspector`、语义化分组表单与浮动玻璃控制层），绝不制造“跨平台网页套壳感”或多余的装饰性渐变。产品的品牌辨识度与巧思集中体现在**高频交互触点的微动效与几何指示器**：光迹的物理收锋与命中收束、悬浮玻璃胶囊的流畅形变、录制与训练阶段的极简几何步进器、快捷键录入的微脉冲监听与数字滚动过渡。

**Key Characteristics:**
- **100% 原生 macOS 27 骨架：** 导航、工具栏、搜索、表单与弹窗使用系统原生 Liquid Glass 组件（`NSGlassEffectView`、`.glassEffect`、`.buttonStyle(.glass)` / `.glassProminent`、`GlassEffectContainer`），并保留 macOS 14–15 的干净退化路径。
- **克制的几何微动效：** 吸收极简几何微状态指示器（进度节点、波形监听条、描边打勾、滚动数字）的表达力，只出现在有明确状态语义的瞬间（识别命中、样本采集、监听按键、计数变化）。
- **光学层级分明：** 浮动控制层与 HUD 使用 Liquid Glass 折射材质；内容列表、编辑画布与手势预览保持通透、高对比、低干扰的中性底色。
- **零延迟、零空转：** 任何动效绝不阻塞手势识别或快捷操作；非活动状态（失焦、空闲、未悬停）严格保持静止，且完整适配 `Reduce Motion` 与 `Reduce Transparency`。

## Colors

iGestures 不硬编码孤立的品牌色板，而是以 **macOS 系统动态强调色** 为核心信号源，搭配系统语义状态色与极低透明度的中性层次底色，自动适应浅色（Aqua）与深色（Dark Aqua）外观。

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

**The 10% Glass Tint Ceiling Rule.** 任何 `NSGlassEffectView` 或 `.glassEffect(.regular.tint(...))` 的语义染色透明度不得超过 `15%`（成功 `8%`、警示/失败 `10%`、聚焦 `14%`），避免玻璃变成浑浊的彩色塑料块。

## Typography

**Display & UI Font:** San Francisco (`SF Pro Display` / `SF Pro Text`，通过 SwiftUI 语义字阶 `.largeTitle`、`.title2`、`.headline`、`.body`、`.callout`、`.caption` 调用)
**Monospace / Code Font:** `SF Mono`（`.system(.body, design: .monospaced)` / `.system(.caption, design: .monospaced)`）

**Character:** 清晰、紧凑、原生桌面信息密度；所有随状态跳动的数字（手势计数、触发延迟秒数、采样步骤、自定义窗口百分比、诊断时间戳）强制使用等宽数字（`.monospacedDigit()`）并在变化时配合 `.contentTransition(.numericText())` 实现顺滑滚动更新，消除宽度抖动。

### Hierarchy
- **Display** (`.largeTitle.bold()`, ~26pt, 700): 仅用于首次启动引导 `OnboardingView` 主标题。
- **Title** (`.title2.semibold()`, ~17pt, 600): 用于独立 Sheet（录制手势、动作编辑器、手势模板、配置集、命名动作、脚本库）顶部标题。
- **Headline** (`.headline`, ~14pt, 600): 用于权限总览状态、帮助页规则标题、诊断摘要与反馈 HUD 主文本（AppKit 14pt Medium）。
- **Body** (`.body` / `.body.weight(.medium)`, 13pt, 400–500): 用于侧边栏导航项、手势列表名称、表单控件与实时预览 HUD（AppKit 13pt Medium）。
- **Callout / Caption** (`.callout` / `.caption`, 11–12pt, 400–500): 用于动作摘要、应用范围副标题、表单辅助说明与侧边栏分组标题（保持原大小写 `.textCase(nil)`）。
- **Monospace** (`SF Mono`, 11–12pt, 500): 仅用于脚本编辑器源码、导入审核脚本预览与 Debug 徽标。

### Named Rules
**The Zero-Jitter Numerals Rule.** 凡是实时更新或可步进修改的数值（列表计数、延迟秒数、进度、时间戳）必须同时具备 `.monospacedDigit()`；在 SwiftUI 视图中配合轻量数值过渡，杜绝数字跳动引发布局左右抖动。

## Layout

iGestures 采用标准 macOS 27 多栏桌面工作区空间模型，确保窗口可平滑缩放且不遮挡工具栏玻璃区。

- **主设置窗口（`SettingsRootView`）**：
  - 尺寸：`minWidth: 900`, `idealWidth: 1100`, `minHeight: 600`, `idealHeight: 700`。
  - 窗口样式：`.fullSizeContentView` + `toolbarStyle = .unified`。
  - 三栏架构（macOS 26+）：
    1. **Sidebar (`NavigationSplitView`)**：宽度 `min: 236 / ideal: 264 / max: 340`（Legacy 固定 `232pt`），底部通过 `.safeAreaInset(edge: .bottom)` 挂载缺失权限警示玻璃卡。
    2. **Content List (`List(.inset)`)**：承载目标范围下的手势列表，配备顶部统一工具栏搜索（`.searchable(placement: .toolbar)`）、主操作按钮（`New Gesture` + `More`）和右侧 Inspector 切换按钮（经 `ToolbarSpacer(.fixed)` 分隔）。
    3. **Inspector (`.inspector`)**：宽度 `min: 340 / ideal: 384 / max: 460`，采用 `.formStyle(.grouped)`，底部使用 `.safeAreaInset(edge: .bottom)` 挂载排序/复制/删除玻璃工具条。
- **辅助窗口与 Sheet 节奏**：
  - `OnboardingView`：`660 × 560` 固定舒适比例，内边距 `28pt`。
  - `GestureHelpView`：`min 530 × 430` / `ideal 610 × 660`，顶栏居中分段切换器（`maxWidth: 320`）。
  - `GestureRecorderSheet`：`min 560 × 480` / `ideal 640 × 700`，内容区内边距 `24pt`，底部操作栏通过 `.safeAreaInset(edge: .bottom)` 承载 `AdaptiveGlassGroup`。
  - `GestureActionEditorSheet` / `ActionPresetLibraryView` / `ScriptLibraryView`：统一 `20–24pt` 外边距、`12–16pt` 区块垂直节奏与 `8pt` 按钮组间距。
- **对齐控制尺度**：自定义下拉菜单与范围按钮遵循 `SettingsAlignedControlMetrics`（标签宽 `166pt`、控件宽 `190pt`），右侧窄屏通过 `ViewThatFits(in: .horizontal)` 自动折行，避免截断。

## Elevation & Depth

iGestures 采用 **Liquid Glass 光学分层 + 极简中性面** 的混合深度体系：工作区内部尽量平面克制，只将真正“悬浮于内容之上”的操作层提升为玻璃层。

- **Layer 0 — 窗口底层与侧边栏材质**：由 macOS 27 `NavigationSplitView` 与系统分组表单自动管理，不手绘伪阴影。
- **Layer 1 — 内容内嵌卡片（Flat Tonal Layer）**：手势预览块、画板区域、帮助页规则卡片与图标选择瓦片使用 `Color.primary.opacity(0.035–0.05)` 填充 + `1pt` `Color.primary.opacity(0.07–0.10)` 描边，**不加外阴影**。
- **Layer 2 — 浮动玻璃交互层（Liquid Glass Chrome）**：工具栏主按钮、Inspector 底部操作条、录制页底部按钮组、分类筛选胶囊、缺失权限悬浮卡、快捷键录制胶囊，统一使用 `.adaptiveGlassButtonStyle` / `.adaptiveGlassCard` / `.adaptiveGlassCapsule` 并包裹在 `AdaptiveGlassGroup(spacing: 8)` 中共享折射场。
- **Layer 3 — 系统级屏幕悬浮层（Status-Bar Overlay）**：多显示器透明轨迹画布（无阴影，光轨自带 `CAShapeLayer` 柔光 `shadowRadius: 8.5`）与 `NSGlassEffectView` 悬浮 HUD（`previewPanel` & `feedbackPanel`，系统窗口阴影 `hasShadow = true`，层级 `.statusBar`）。
- **失焦降噪（Window Focus Attenuation）**：通过 `.adaptiveWindowFocusOpacity(inactive: 0.72)`（描边 `0.45`）响应 `@Environment(\.appearsActive)`，以 `0.18s easeInOut` 在窗口失焦时温和降权。

### Named Rules
**The Chrome-Only Glass Rule.** Liquid Glass 只用于浮动控制层、胶囊指示器与 HUD；绝不给滚动列表的每一行或大面积表单背景套用 `.glassEffect()`，否则会破坏可读性并增加合成开销。

**The Accessibility Solid-Surface Fallback Rule.** 当 `accessibilityReduceTransparency` 开启时，所有玻璃染色自动归零、光轨退化为高对比度实心 4pt 矢量描边，确保弱视或偏好高对比度用户清晰可见。

## Shapes

所有圆角强制采用 **Continuous Curvature（`.continuous` 超椭圆曲线）**，根据容器面积形成清晰的嵌套圆角阶梯：

- **小缩略图 / 行内选择器（`10pt`）**：列表行 `76×54` 手势缩略图、网站预设选择器按钮、Legacy 卡片。
- **标准卡片与瓦片（`14pt`）**：应用图标选择卡、侧边栏权限提示卡、引导页检查清单卡、帮助页规则/诊断卡片。
- **画布与大预览卡（`16pt`）**：Inspector 顶部 `220×148` 手势预览卡、`GestureDrawingPad` 与 `GesturePracticePad`。
- **胶囊与药丸（`Capsule()` / 高度一半）**：
  - `ShortcutRecorderControl`：高度 `24pt`，圆角 `12pt`。
  - `previewPanel`（实时识别预览 HUD）：高度 `38pt`，圆角 `19pt`。
  - `feedbackPanel`（执行结果 HUD）：单行紧凑态高 `58pt` 圆角 `29pt`；带诊断按钮展开态高 `74pt` 圆角 `22pt`。
  - 分类筛选标签、训练阶段胶囊、引导步骤指示胶囊：全圆角 `Capsule()`。

## Components

所有组件在遵循 macOS 27 原生触感的同时，遵循统一动效节拍：**即时反馈 `100–150ms`、常规状态切换 `180–260ms`、画布/浮层过渡 `220–320ms`，退场略快于入场**；严禁滥用大幅弹性回弹。

### Buttons & Glass Controls
- **Primary Action：** `.adaptiveGlassButtonStyle(prominent: true)`（macOS 26+ 为 `.glassProminent`，Legacy 为 `.borderedProminent`），每个窗口/Sheet 视图同时仅保留一个视觉主按钮（如 `New Gesture`、`Save Gesture`、`Done`）。
- **Secondary / Toolbar Actions：** `.adaptiveGlassButtonStyle()`，成组放置时必须包裹在 `AdaptiveGlassGroup(spacing: 8)` 中。
- **Icon-Only & Destructive：** 表格行内删除/收藏使用 `.buttonStyle(.borderless)`；关键破坏性操作（如 Inspector 底部 `Delete Gesture`）保留文字与图标并配合确认对话框。

### Luminous Gesture Trail (`LuminousTrailGeometry` & `OverlayController`)
- **三层光学结构：** 外层柔光（`glowLayer`, `1.55×` 半径, `shadowRadius: 8.5`, `28%` 填充 + `95%` 阴影光晕）+ 中层饱和光带（`bodyPath`, `maxRadius: 2.8pt`, `95%` 不透明度）+ 内层高光芯线（`corePath`, `0.45×` 半径, `92%` 白色）+ 实时光头（`headOrbLayer`, `4.8pt` 直径）。
- **转角保真：** 使用固定锚点直线段合并（`endOfStraightRun`）与 Chaikin 细分，确保急转弯在绘制增长过程中始终锐利、不向后抖动。
- **动效巧思方向：**
  - **速度感应收锋：** 按瞬时绘制速度微调光带半径（快划纤细、停顿聚光）。
  - **命中脉冲与收束：** 实时预览首次命中时，光头给一次 `60–90ms` 轻微亮度/半径脉冲；松手执行成功时，轨迹可沿起笔→落笔方向快速收束至光点并绽放消散（`240ms`），未命中则轻柔雾化淡出（`130ms`）。

### Floating HUD Capsules (`previewPanel` & `feedbackPanel`)
- **Live Preview Pill（`previewPanel`）：** 跟随光标偏移 `(+20, -55)` 并钳位在当前显示器 `visibleFrame` 内，高度 `38pt`、宽度随文案动态适配 `148–340pt`。
  - **动效巧思：** 首次出现伴随轻柔微缩放（`0.95→1.0`）与淡入（`140ms`）；切换不同匹配手势时宽度平滑补间，左侧图标按目标动作语义切换（而非恒定静态图标），文案做轻量过渡。
- **Feedback HUD（`feedbackPanel`）：** 居中停靠在当前屏幕底部上方 `48pt` 处。常规提示 `332×58pt` 停留 `1.4s`；含 `Inspect…` 的诊断提示 `452×74pt` 停留 `6s` 且开启鼠标交互。
  - **动效巧思：** 入场伴随 `6pt` 上浮 + 微缩放（`200ms`），退场略快（`160ms`）；成功态图标采用描边绘制/轻弹效果，失败或歧义态图标给极克制的水平微抖（`±3pt`）以传达“未识别”，整张卡片保持稳重。

### Gesture Preview & Drawing Pads (`GestureTemplatePreview`, `GestureDrawingPad`, `GesturePracticePad`)
- **缩略图与大预览：** 列表行 `76×54pt`（`10pt` 圆角），Inspector 预览 `220×148pt`（`16pt` 圆角）。起点白芯描边圆点、终点强调色白边圆点。
- **动效巧思：**
  - Inspector 回放采用拟人起笔→加速→收尾曲线（约 `0.85s`）替代机械线性匀速，点击预览区可随时重播；列表行悬停超过 `250ms` 时缩略图可轻快重播方向轨迹。
  - 绘制画板（`height: 300pt`）的 `24pt` 精密点阵在绘制光标经过的局部半径内做微妙提亮，松手即归位，静止时零绘制开销。

### Recording & Training Indicators (`GestureRecorderSheet`, `ShortcutRecorderView`, `TriggerButtonRecorderView`)
- **训练阶段胶囊：** 将“3 次采样 + 2 次测试”表现为可视化几何节点步进器（`●—●—○ | ○—○`），每次录入有效样本弹簧点亮并推进连线，样本被拒时当前节点微震并短暂泛琥珀色，全部通过时收拢为绿色描边打勾。
- **快捷键 / 触发键监听胶囊：** 激活态移除“禁用变灰”的误导视觉，改为 `14%` 强调色玻璃染色 + 极细呼吸脉冲或 3 条微型动态监听条（仅在监听中运行）；按下快捷键后字符俐落滚动落定并触发轻确认反馈。

### Sidebar, Gesture List & Inspector (`GesturesSettingsView`, `SettingsRootView`)
- **侧边栏行：** 全局/设置项最小高 `38pt`，分组/应用子项 `30pt`；悬停时右侧计数平滑原位切换为 `+` 快捷添加按钮，减少静态视觉噪音。
- **手势列表行：** 禁用态（`!mapping.isEnabled`）将缩略图与文字平滑降至 `48%` 透明度，同时保持最右侧 mini 开关 `100%` 清晰可点。
- **Inspector 切换：** 避免通过 `.id(mapping.id)` 暴力销毁重建整个右侧栏；保持表单容器稳定，仅对预览轨迹和字段值做 `180ms` 轻量过渡。
- **图标选择器 & 窗口布局预览：** `ApplicationIconPicker` 使用平滑框选过渡（`matchedGeometryEffect`）；`CustomWindowActionEditor` 窗口块位置/尺寸变化使用 `.snappy(duration: 0.22)` 补间动画。

## Do's and Don'ts

### Do:
- **Do** 严格遵守 macOS 27 原生层级：窗口框架、工具栏、搜索框与 Inspector 使用系统组件，把品牌巧思留给光迹、HUD、画板与几何微指示器。
- **Do** 为每一处新增动效提供 `accessibilityReduceMotion` 降级分支（移除位移/缩放/脉冲，保留清晰的透明度与语义色彩切换）以及 `accessibilityReduceTransparency` 实色退化。
- **Do** 保证所有持续型微动效（监听脉冲、光点闪烁、网格响应）仅在激活态运行，失焦、隐藏或空闲时立即停止，维持零后台空转。
- **Do** 对一切变化数值使用 `.monospacedDigit()`，并在 SwiftUI 中统一使用低振幅、高阻尼曲线（`120–260ms`），确保高频操作下“跟手且不拖沓”。
- **Do** 保持双语本地化（`Localizable.xcstrings` 中英文）与可访问性标签（`accessibilityLabel` / `accessibilityValue`）同步，装饰性图标和预览画布一律标记 `.accessibilityHidden(true)`。

### Don't:
- **Don't** 在非浮动内容区域（如每一条手势列表行、整个设置页底板）叠加 `.glassEffect()`，避免多层毛玻璃互叠导致对比度下降和 GPU 掉帧。
- **Don't** 使用硬编码品牌色覆盖 macOS 系统强调色，或使用超过 `15%` 透明度的重色玻璃染色。
- **Don't** 添加阻塞交互的“仪式感长动画”（例如超过 `400ms` 的弹窗入场、不可打断的庆祝特效或带弹跳晃动的大卡片）。
- **Don't** 在事件回调或 HUD 动画路径中引入第三方 UI/动效依赖，也不要在 Event Tap 线程执行任何视图布局或识别预览计算。
- **Don't** 为不存在的跨平台场景发明 Web/iOS 风格的导航栏或悬浮 FAB；一切交互优先符合 macOS 键鼠指针精度与多窗口焦点习惯。
