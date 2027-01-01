# 验收指南

## 本地命令

在仓库根目录用 Apple Silicon Mac。README 的源码构建环境是 Xcode 27，CI 使用 macos-26 上的稳定 Xcode。先用 `xcodebuild -version`、`swift --version` 核对。若 Xcode 安装在 README 所示位置，可在当前 shell 执行 `export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer`。

[Package.swift](../Package.swift) 需要 Swift tools 6.2，仅把 Core 与 Services 编入库。核心检查是可执行程序，不覆盖 App、UI、Supporting 和 Resources。新增 Swift 文件、资源或测试需核对 [Xcode 工程](../iGestures.xcodeproj/project.pbxproj) 的目标成员和构建阶段，核心依赖不可反向引用应用或界面。

```sh
swift format lint --strict --recursive iGestures iGesturesTests iGesturesCoreChecks Package.swift
swift run iGesturesCoreChecks
swift run -c release iGesturesCoreChecks
```

**运行 XCTest 前**　[共享 scheme](../iGestures.xcodeproj/xcshareddata/xcschemes/iGestures.xcscheme) 会启动 Debug 宿主。即使只选一例并注入临时存储，宿主自己的 [AppModel](../iGestures/App/AppModel.swift) 仍会加载真实 Debug 数据，可能写入迁移结果、在权限齐备时启动 Tap，并在有更新源时自动联网检查更新。若任务禁止这些副作用且环境未隔离，跳过宿主测试及应用启动，说明缺口。下列独立目录只隔离构建产物。

```sh
xcodebuild -project iGestures.xcodeproj -scheme iGestures -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/Tests \
  CODE_SIGNING_ALLOWED=NO test
```

局部回归在上面 `test` 前加 `-only-testing:iGesturesTests/GestureSessionTests`，可重复传参或追加 `/testOrdinaryRightClickIsReplayed`。确认实际执行了目标用例。交互验证用 Xcode Run 或下面的 Debug 构建，保留项目签名设置。启动会接入真实桌面，先核对是否已有实例在捕获输入。

```sh
xcodebuild -project iGestures.xcodeproj -scheme iGestures -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/Run build
open "build/Run/Build/Products/Debug/iGestures Debug.app"
```

同一 DerivedData 或 SwiftPM 的 `.build` 避免并发写。并行时分别指定唯一的 `-derivedDataPath` 或 `swift run --scratch-path build/CoreA iGesturesCoreChecks` 等独立路径。缓存异常先在新目录复核，勿清理他人缓存。宿主测试与交互验证可能共用 Debug 偏好和权限，分开运行，数据用临时目录、独立 defaults suite 和注入的服务。

## 按改动选测

下表列出 [iGesturesTests](../iGesturesTests/) 的相关类和建议核验场景，含待补测项。例如 `UpdateFileDownloaderTests` 目前只测正常下载进度。修复先复现，再补最小反例和正常路径。能隔离的权限、系统事件和动作使用测试替身。

| 范围 | XCTest | 关键场景 |
| --- | --- | --- |
| 输入、识别 | `GestureSessionTests`、`GestureInputRoutingTests`、`GestureRecognizerTests` | 普通点击、边界移动、重复松开、禁用恢复、合成事件、歧义与作用域 |
| 动作与录制 | `ShortcutExecutorTests`、`ShortcutRecordingSessionTests`、`GestureTrainingSessionTests` | 顺序、取消、冲突、拒绝样本和失败反馈 |
| 数据与导入 | `MappingStoreTests`、`ScriptLibraryTests`、`SettingsWindowTests` | 旧数据、导入后撤销、预览过期、保存失败与退出等待 |
| 窗口、权限、轨迹 | `SettingsWindowTests`、`PermissionCoordinatorTests`、`OverlayEventBufferTests` | 窗口挂载、版本分支、拒绝和恢复、缓冲区上限与隐藏 |
| 偏好、诊断、更新 | `AppPreferencesStoreTests`、`DiagnosticLoggerTests`、`UpdateFileDownloaderTests`、`UpdatePackageInstallerTests` | 迁移、日志开关和轮换、下载失败及安装验证 |

## 本机验收

按影响选择，记录系统版本、构建身份、输入设备、步骤、期望和实测结果。缺少设备或权限时列为未测。

- **入口与权限**　按[应用身份](DEVELOPMENT.md#应用与权限)分别验证。看见菜单栏图标，点开菜单进入设置，关窗再打开，核实暂停和恢复。macOS 27.3 起检查输入监控和系统与 App 保护覆盖的“+”、最近请求、文件选择器的 ⇧⌘G 粘贴、取消与确认，核对 Debug 与 Release 的路径。较早系统验证拖动隐藏浮条、取消及完成后恢复。让系统设置占满可见高度，检查浮条让出控件，并在窗口缩小后恢复。分别记录条目出现、开关开启、返回刷新、Tap 运行或创建失败。只在授权环境调整权限，保留原状态。
- **输入与界面**　在安全目标窗口用无害动作验证普通点击、手势仅触发一次、排除应用、练习暂停和 Esc 取消。涉及键盘、触控板、辅助键或多屏时用对应设备复测。检查列表切换不串草稿、录制失败不丢输入、窗口缩放、浅深色、中英文、键盘焦点、VoiceOver、减少动态效果和降低透明度。
- **性能**　同设备、同 Release 配置、同映射数量和输入序列多次对比空闲与连续绘制。用 Instruments 查进程及 WindowServer CPU、帧流畅度和 `EventTapCallback`、`GestureProcessing` 等 signpost 的耗时，报告噪声、覆盖范围和输入正确性。不要把局部计时当成端到端延迟。

## 集成与发布

- 负责人合并代码后在最终 SHA 上完整回归。以 [ci.yml](../.github/workflows/ci.yml) 为准，核对格式、英文源与非空简中翻译、仓库卫生、两种核心检查、全量 XCTest、Release 构建、arm64 和 ad hoc 签名校验。纯文档核对相对链接、命令来源、差异与未跟踪文件即可，远端 CI 状态另报。
- 推送 `main` 通过 CI 后会更新 `continuous` 预发布。推送 `v*` 标签触发 [release.yml](../.github/workflows/release.yml)，校验标签匹配 `v` 加 `MARKETING_VERSION`。两个工作流门禁有差别，禁止用推送代替本地验证。
- 授权发布前检查上述适用本机流程和系统分支，隔离验证 DMG、校验文件、首次启动、升级保留数据和权限恢复。README 记录 macOS 14 仅编译检查，14、15 未实机验证。版本判断测试、构建成功都不能替代对应系统实测。
