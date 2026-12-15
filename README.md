# Freefall for iOS（社区 iOS 客户端）

[Freefall](https://github.com/walidboulanouar/freefall) 的 iOS 客户端，SwiftUI，无第三方依赖。
通过 Freefall 原生 v1 WebSocket 协议（`/v1/session`）连接你自己的 Freefall Brain。

## 功能

- **连接**：ws://（局域网）或 wss://（远程 Brain），可选 `Authorization: Bearer`。
- **文本**：`input.text.append` 发送任务。
- **实时语音**：`live.start` + 24kHz PCM16 麦克风帧（`audio_in`）+ 播放 Brain 的 `voice_out`（或 AVSpeechSynthesizer 朗读 `say`）。
- **会话界面**：`say` / `live.transcript` / `live.state` / `live.activity` / `task.updated` / `confirm.request`（允许/拒绝）/ `error`。
- **屏幕共享（应用内）**：ReplayKit 抓取本应用画面 → JPEG 帧 → Brain 能"看到"。
- **Guide 模式**：iOS 无法向其他 App 注入输入，本客户端以 `mode: guide`、`capabilities: [live, voice.out, draw]` 接入；收到 draw 类指令（box/circle/ellipse/arrow/line/point/step/label/card/answer/marker/highlight/erase/clear）时在画面预览上叠加绘制并回 `observed.via = overlay`，其余指令回 `ok=false`（不执行）。

## 构建

```bash
xcodegen generate
open Freefall.xcodeproj   # Xcode 15+, iOS 16.0+
```
或直接使用 GitHub Actions 云 Mac 产物 IPA。

## 使用

1. 在 Mac 上运行 Freefall Brain（`freefall brain`，默认 `127.0.0.1:8765`）。
2. 手机与 Mac 同一 Wi-Fi 时：Brain 监听 0.0.0.0，App 填 `ws://<Mac-IP>:8765/v1/session`。
3. 远程时：用你自己的反向代理/隧道提供 `wss://…/v1/session`，在设置里填 Bearer Token。
4. 设置页点「连接」，开始说话或输入。

## 目录

```
Freefall/
  App/      FreefallApp.swift, AppModel.swift
  Core/     JSONValue.swift, MediaFrame.swift（来自上游 FreefallCore）, Wire.swift
  Net/      BrainSocket.swift（URLSessionWebSocketTask）
  Audio/    AudioIO.swift（MicCapture, VoicePlayer, Speaker）
  Capture/  ScreenFeed.swift（ReplayKit）
  Ink/      InkParser.swift
  UI/       RootView.swift, FeedRow.swift, InkCanvas.swift, SettingsView.swift
```

## 说明 / 限制

- 开源协议沿用上游仓库（见上游 LICENSE）。
- iOS 系统限制：不能读取其他 App 画面（仅能抓取本 App 画面），不能向其他 App 注入触控/键盘。因此本客户端定位为 **guide（讲解 + 标注）** 与 **语音/文本对话** 端，不代替 macOS/Linux/Windows 的执行端。
- 未在 App Store 分发，自签 IPA 需自备签名（Sideloadly / TrollStore / 企业证书 / 个人开发者账号）。
