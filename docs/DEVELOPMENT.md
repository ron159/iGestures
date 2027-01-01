# 实现与变更指南

下列源码路径相对 [iGestures/](../iGestures/)。按需查对应段，测试见[验收指南](VERIFICATION.md)。

## 应用与权限

- [Config.xcconfig](../iGestures/Supporting/Config.xcconfig) 定义 arm64、macOS 14.0 起、Swift 6 严格并发和 `LSUIElement`。Debug 是 `iGestures Debug.app`（`com.ron159.igestures.debug`），Release 是 `iGestures.app`（`com.ron159.igestures.dev`）。核对实际路径、签名与 bundle ID，临时签名变化可能触发重新授权。
- [IGesturesApp.swift](../iGestures/App/IGesturesApp.swift) 持有 `AppModel` 和 `SettingsWindowController`。普通启动由 `AppDelegate` 安装 `StatusBarController`（`NSStatusItem`）。Debug 还会主动打开设置。重新打开应用走 `applicationShouldHandleReopen`，恢复状态项并显示设置。保留菜单和 ⌘, 两条入口，别只改 SwiftUI 的空 Settings 场景。
- [PermissionCoordinator.swift](../iGestures/Services/PermissionCoordinator.swift) 的 `refresh()` 无提示检查辅助功能信任、输入监听、事件发送，三项齐备进入 `.checking`。[AppModel.swift](../iGestures/App/AppModel.swift) 的 `refreshPermissions` 与 `handleEventTapState` 结合 Tap 运行结果确认 `.granted` 或 `.tapCreationFailed`。缺权限时停止 Tap。菜单的 `isGestureRecognitionActive` 还要求启用、非练习、Tap 正在运行。请求授权走显式操作，AppleScript 的目标应用自动化授权另算。
- [权限辅助条](../iGestures/UI/Settings/PermissionDragHelperView.swift) 和引导卡在 macOS 27.3 起使用系统应用选择器。点“+”选择当前运行的 `.app`，可主动复制 `Bundle.main.bundleURL` 的路径，在文件选择器中按 ⇧⌘G 后粘贴。已有条目时检查对应开关。原 `Privacy_Accessibility` 链接在 27.3 起打开“系统与 App 保护覆盖”，27.0–27.2 对应“设备控制和数据访问”，更早系统对应“辅助功能”。如果系统要求选择要控制的 App，仅选择手势工作流需要的目标。
- 较早系统仍使用当前 App 的文件 URL 拖放，拖放结束触发复查。系统设置窗口位置未知、或界面上下空间不足时隐藏浮条。27.3 起还将系统设置所拥有的选择器和确认窗纳入停靠范围，引导条使用普通窗口层级。系统负责添加和授权，诊断以权限检查和 Tap 状态为准。
- `AppModel` 在主 actor 编排服务、发布状态，设置视图经模型方法修改。回调切回主 actor，长生命周期订阅、录制令牌、观察者和定时器要有对应结束路径。退出有待写任务时走 `.terminateLater` 和 `finishPendingWrites()`，失败由用户决定是否放弃。最终停止 Tap、刷新日志。

## 输入与执行

1. [EventTapManager.handle](../iGestures/Core/EventTap/EventTapManager.swift) 在专用 RunLoop 分流快捷键、滚轮、直接动作和绘制。先放行 `EventSourceMarker` 标记的合成事件。改触发键时一起查 `syncDynamicTaps`、录制、辅助触发、应用排除和按下/松开配对，避免多吞或多发一次事件。
2. [GestureSession](../iGestures/Core/Gesture/GestureSession.swift) 决定放行、抑制及后续效果，管理待点击、跟踪与取消。`EventTapManager.apply` 执行效果。保留普通点击回放，覆盖超时、失权、Esc、配置切换和禁用后的清理。未成手势的待点击与已完成但无匹配的轨迹要分开处理。
3. `enqueueRecognition` 捕获 `CompiledMappingSnapshot`，在同一 RunLoop 排队并检查配置代次，再由 `GestureNormalizer` 和 [GestureRecognizer](../iGestures/Core/Gesture/GestureRecognizer.swift) 归一化、过滤和判定。作用域、设备、组合键、上下文和歧义都影响结果。连接设备缓存只说明设备在场，不能证明某次输入来自哪台鼠标。
4. 识别命中后，[ShortcutExecutor.swift](../iGestures/Core/Shortcut/ShortcutExecutor.swift) 的 `ActionDispatcher` actor 按入队顺序执行，`SystemGestureActionExecutor` 返回执行结果。新增动作沿 `Core/Mapping/GestureMapping.swift` 的 `GestureAction`、校验与编码、`CompiledMappingSnapshot` 命名动作展开、执行器、`GestureActionEditor` / `GestureActionSummary`、诊断分类逐项检查。若提供预设，再看 `Services/ActionPresetLibrary.swift`。

**性能边界**　保持 Tap 的锁区短小，跨线程传值或快照。不要把窗口枚举、设备扫描或预览匹配搬到逐点路径。轨迹经 [OverlayEventBuffer](../iGestures/Core/EventTap/OverlayEventBuffer.swift) 限长、降采样，主线程显示链路按帧取点。实时预览由 `OverlayController.schedulePreview` 合并请求、后台匹配并丢弃过期结果，不能替代松手后的最终识别。

## 写入与兼容

- `Services/AppPreferencesStore.swift` 用 UserDefaults 保存偏好。映射与脚本分别由 [MappingStore](../iGestures/Core/Mapping/MappingStore.swift) 和 [ScriptLibraryStore](../iGestures/Services/ScriptLibrary.swift) 两个 actor 管理，在用户 Application Support 的 bundle ID 子目录写 `gesture-mappings.json` 和 `script-library.json`。保持大小限制、校验、备份和安全替换。
- `MappingStore.load()` 遇到不支持的 schema、文件字节数超限或文件系统失败直接报错。映射或模板数量超限等内容校验错误可触发备份恢复。备份有效时先留存损坏文件副本，再恢复主文件。
- `MappingStore.save(_:)` 按上次加载或写入的库核对磁盘内容。遇到 `saveConflict` 时保留主文件和备份，由最后一项排队编辑重新加载并提示用户核对后重试，不自动重放旧快照。
- 编辑走 `GestureMappingDraft` → `GestureLibrary` → `AppModel.apply`，先验证并安装快照，再排队保存。失败回退前检查当前版本，避免覆盖更新的编辑。`saveRecording` 等待写入成功才返回 ID。改格式先查 `GestureDatabase.init(from:)`、导入导出、旧值默认和迁移，补旧版、损坏、未来版本及写失败样例。
- 设置导入走 `prepareImport` → 接收 `PreparedMappingImport` 的 `importConfiguration`。合并和替换都用已审核数据，不能改用会重读文件的 URL 重载。预览过期需重新核对，编辑库后不可再撤销上次导入。
- `makeImportPlan` 清除导入脚本的确认状态，禁用关联映射及命名动作，并取消相关命名动作的 App Intent 授权。执行前检查 `isConfirmed`，应用还注入 `ScriptExecutionNoticeAuthorizer` 做首次风险提示。不得以已看过提示代替脚本确认。
- 用 `Services/DiagnosticLogger.swift` 记录分类、结果、计数、错误类型和关联 ID。文件记录需用户开启。不要把按键内容、原始轨迹、脚本、私人路径或凭据写入日志或报告。存储、权限与执行失败要在对应界面可见。
- 更新相关类型也在 `AppPreferencesStore.swift`。区分 GitHub Release 与可选签名清单两条路径，改动时核对 `AppModel.checkForUpdates`、下载验证和 `UpdatePackageInstaller`，用隔离副本测试替换与失败恢复。

## 界面实现

[DESIGN.md](../DESIGN.md) 管视觉规则与尺寸，以下补充实现位置和系统例外。

- [SettingsRootView](../iGestures/UI/Settings/SettingsRootView.swift) 的 `usesSplitView` 在 macOS 26 及以上采用现代布局，**27.0.x 除外**。该版本反复失效窗口约束，和 14、15 一样走 `legacyWorkspace`。挂载前先给宿主视图 `contentLayoutRect`。保留 900 × 600 最小内容区，调整布局同时核对两条路径。
- [GesturesSettingsView](../iGestures/UI/Settings/GesturesSettingsView.swift) 管侧栏、筛选、多选和编辑。现代布局用工具栏搜索、原生副标题和 Inspector。切换时保持容器稳定，以 `draftMappingID` 隔离编辑草稿。紧凑表单复用 `SettingsAlignedControlMetrics`、`ViewThatFits`，按钮组间隔 8 pt，Sheet 常用 20–24 pt 内边距。
- [LiquidGlassSupport.swift](../iGestures/UI/Settings/LiquidGlassSupport.swift) 提供 `AdaptiveGlassGroup`、自适应按钮、卡片与 `numericIndicator`。玻璃限浮动控件与 HUD，保留旧系统降级。用系统强调色、语义字阶与状态色，跟随系统或用户指定浅深色。文案用 `String(localized:)`，维护 [Localizable.xcstrings](../iGestures/Resources/Localizable.xcstrings) 的英文与简中、格式参数及辅助功能标签。
- 录制见 `GestureRecorderSheet.swift` 和 `ShortcutRecorderView.swift`。隐藏、失焦、空闲时停持续动效。减少动态效果时保留状态反馈，降低透明度时保证实色可读。[OverlayController](../iGestures/UI/Overlay/OverlayController.swift) 按屏幕定位，预览限制在 `visibleFrame`。轨迹和预览不拦点击，仅含详情的反馈面板接受鼠标交互。
