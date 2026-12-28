# 项目上下文：极简 YouTube 音频播放器（iOS MVP）

## 产品定位
一款极简播客式音频播放器。用户通过搜索或粘贴视频/频道链接，将公开内容以音频流形式播放，支持后台收听、锁屏控制与本地播放队列。
产品对外表述永远围绕“播放、收听、流式传输、队列”，严禁出现“下载器、提取器、转换器”定位。

## 技术栈（锁定）
- 语言/UI：Swift + SwiftUI（iOS 17+）
- 音频：AVFoundation / AVPlayer + AVAudioSession(.playback) + MPRemoteCommandCenter / Now Playing
- 本地存储：SwiftData（队列/订阅/进度）+ UserDefaults（偏好设置）
- 内购：StoreKit 2，非消耗型买断（Non-consumable）
- 后端：无用户服务器、无账号数据库；仅允许无状态解析中转（不落盘、不存用户标识）

## 协作纪律
1. 所有新功能开发必须先走 Plan 模式，输出目标/非目标/涉及文件/验收标准，确认后再改代码。
2. 任何涉及网络解析、媒体流、付费、后台权限的改动，必须检查 `.qoder/rules/00-constitution.md`。
3. 禁止一次性大范围重构；按模块小步提交并给出验证方式。
4. 用户数据仅存设备本地；禁止引入用户注册/登录/自建用户表。