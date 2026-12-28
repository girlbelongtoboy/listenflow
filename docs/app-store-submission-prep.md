# App Store 提交与云端构建准备

> 状态说明：本文件是阶段 7 的提交/构建准备材料，不代表已完成签名、商品配置、云端构建或真机验证。

## 1. 版本号与构建号

| 项目 | 当前配置 | 说明 |
| --- | --- | --- |
| 营销版本号 | `1.0` | `project.yml` 中 `MARKETING_VERSION`，`Info.plist` 通过 `$(MARKETING_VERSION)` 引用 |
| 构建号 | `1` | `project.yml` 中 `CURRENT_PROJECT_VERSION`，`Info.plist` 通过 `$(CURRENT_PROJECT_VERSION)` 引用 |
| 最低系统 | iOS 17.0 | `project.yml` deploymentTarget 与 `Info.plist` 保持一致 |
| Bundle 显示名 | `ListenFlow` | `Config/Info.plist` 的 `CFBundleDisplayName` |

后续每次上传 App Store Connect 前需递增构建号；版本号是否升级按发布计划确认。

## 2. 占位配置与替换清单

| 配置项 | 当前值/位置 | 状态 | 提交前动作 |
| --- | --- | --- | --- |
| 签名团队 | `PLACEHOLDER_TEAM_ID`（`project.yml`） | 占位 | 替换为真实 Apple Developer Team ID |
| 应用 Bundle ID | `com.placeholder.listenflow`（`project.yml`） | 占位 | 在 App Store Connect 注册并替换为真实 Bundle ID |
| 测试 Bundle ID | `com.placeholder.listenflow.tests`（`project.yml`） | 占位 | 随目标 Bundle ID 一并调整 |
| Pro 商品 ID | `com.placeholder.listenflow.pro.lifetime`（`ListenFlow/StoreKit/PurchaseProviding.swift`） | 占位 | 在 App Store Connect 创建非消耗型商品后替换 |
| AppIcon | `ASSETCATALOG_COMPILER_APPICON_NAME` 为空（`project.yml`），且无 AppIcon 资源集 | 缺失/占位 | 添加完整 AppIcon 资源并确认构建设置 |
| AccentColor | `Assets.xcassets/AccentColor.colorset` 无显式色值 | 占位/默认 | 按设计确认是否补充品牌色 |
| 搜索/解析来源 | `AppDependencies.simulation` 使用 `SimulationFixtures`（`InMemory*` 替身）；`Placeholder*` 保留用于占位依赖 | 替身 | 接入真实来源前不得对外宣称已支持真实平台 |
| 云端工作流 | `codemagic.yaml` 仅执行未签名模拟器构建与单测 | 仅测试 | 提交/上架前另行配置签名、归档与导出流程 |

## 3. 产品与商业化口径

- 免费版队列最多 3 条；Pro 解锁无限队列。
- 内购仅为非消耗型一次性买断（`com.placeholder.listenflow.pro.lifetime` 为待替换占位 ID）。
- 设置页提供“解锁 Pro”与“恢复购买”，权益仅以已验证的 StoreKit 交易为准。
- 不提供订阅、月费、自动续费或促销优惠；不提供账号系统或服务器收据校验。
- 用户搜索/解析当前为占位或演示替身，不声称已接入真实第三方来源。

## 4. App Privacy 与出口合规

- `Config/PrivacyInfo.xcprivacy`：声明不跟踪（`NSPrivacyTracking=false`）、不收集数据类型（`NSPrivacyCollectedDataTypes` 为空）、仅声明 UserDefaults 访问理由 `CA92.1`。
- 本地数据：播放队列、当前项、播放进度保存在本地 SwiftData；播放速度/跳转间隔保存在本地 UserDefaults；无用户账号、无自有服务器、无第三方分析 SDK。
- `Config/Info.plist`：`ITSAppUsesNonExemptEncryption=false`；仅声明 `UIBackgroundModes: audio`，用于音频后台播放。
- App Store Connect 提交时仍需按实际集成情况如实填写 App Privacy 问卷与出口合规问题；若后续新增网络/加密实现，需重新评估出口合规与隐私声明。

## 5. 审核备注草稿

> 本应用为音频播放器，所有内容均通过流式方式播放，不提供媒体下载、格式转换、文件导出或文件管理功能。应用无账号系统、无登录注册、无自有服务器，无需提供演示账号。内购仅为一次性买断的非消耗型商品，用于解锁 Pro（免费版队列最多 3 条，Pro 解锁无限队列），并提供“恢复购买”按钮；不存在订阅、月费、自动续费或促销优惠。播放队列、播放进度与偏好仅保存在设备本地；应用使用后台音频播放以支持锁屏与后台连续收听。

提交前请确认已替换占位 Bundle ID、签名团队与 Pro 商品 ID，并完成真机与 StoreKit 沙盒验证后再使用以上备注。

## 6. 验收结论口径

三类验收必须分开记录，不得混用：

| 验收类别 | 当前状态 | 通过条件 |
| --- | --- | --- |
| 静态审查 | 阶段 7 完成后记录为静态审查通过 | 合规文案、白名单、占位配置、受保护文件、测试替身与静态代码检查均通过 |
| 云端构建与单元测试 | 未验证 | Codemagic macOS/Xcode 执行 xcodegen、模拟器构建与全部单测通过 |
| 真机与 StoreKit 沙盒 | 未验证 | 真机后台音频/锁屏控制/中断恢复、StoreKit 沙盒购买/恢复/待处理/退款撤销与 UI 状态验证通过 |
| App Store Connect 配置 | 未验证 | 真实 Bundle ID、签名团队、AppIcon、非消耗型商品、元数据、隐私与出口合规均已配置 |

阶段 6 完成时仅做了静态检查，尚未推送 Codemagic；在云端任务实际通过前，不得标记“云端构建与单测通过”。

## 7. 待云端/真机/商店配置项

- [ ] Codemagic 执行 `xcodegen generate`、模拟器构建与全部单元测试。
- [ ] 配置真实签名团队、Bundle ID 与归档/导出工作流。
- [ ] 替换 Pro 商品占位 ID，在 App Store Connect 创建非消耗型商品并配置审核截图与说明。
- [ ] 补齐 AppIcon 资源，确认 AccentColor 与启动画面配置。
- [ ] 填写 App Privacy、出口合规、版本号 1.0、构建号 1、审核备注与截图。
- [ ] 真机验证后台播放 ≥ 10 分钟、锁屏/控制中心 Now Playing、快进快退 15 秒、来电/闹钟打断恢复与路由变化。
- [ ] 真机/沙盒验证购买成功、取消、pending 后自动解锁、验证失败、恢复购买、退款/撤销回退免费版且保留历史超过 3 条的队列。
- [ ] 验证免费版队列最多 3 条提示、Pro 解锁无限队列、冷启动队列与进度恢复。
- [ ] 确认最终产品口径仅描述免费队列最多 3 条、Pro 解锁无限队列，不出现其他未实现权益描述。
