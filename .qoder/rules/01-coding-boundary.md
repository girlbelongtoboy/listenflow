---
trigger: glob
glob: "**/*.swift"
---
# 编码与命名边界

# 解析范围边界：

1. StreamResolver 在架构上保持可扩展，但 MVP 仅处理公开可访问的链接，不处理需登录、付费、DRM、私有或受版权保护限制的内容。
2. 不得在 UI、文案、ASO 或审核备注中宣称“万能解析”“支持所有视频网站”“下载/提取任意平台音频”。
3. 解析结果仅用于 AVPlayer 流式播放，不落盘、不转格式、不导出。
4. 若未来扩展多来源解析，必须逐个评估 App Store 审核与平台条款风险。

## UI 文案禁区（Views/*.swift）
- 禁止出现“下载”“保存文件”“导出”“转换格式”。
- 入口按钮统一使用：“播放”“添加到队列”“搜索频道/视频”“粘贴链接”。
- 付费入口统一使用：“解锁 Pro”“恢复购买”。

## 音频服务禁区（Services/Audio/*.swift）

- 仅使用 AVPlayer / AVQueuePlayer 进行流播放。
- 禁止调用 FileManager 将远程媒体完整写入 Documents/Caches 作为离线文件。
- 必须实现 AVAudioSession 中断处理与路由变化恢复。

## 存储边界（Storage/*.swift）
- SwiftData/UserDefaults 仅存：播放进度、队列、收藏/订阅列表、播放速度等偏好。
- 禁止建立 User / Account / Session 模型。

## 内购边界（StoreKit/*.swift）
- 使用 StoreKit 2 Transaction 本地验证。
- 必须暴露 restorePurchases() 并绑定“恢复购买”按钮。

