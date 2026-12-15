# Freefall for iOS（社区 iOS 客户端）

[Freefall](https://github.com/walidboulanouar/freefall) 的 iOS 客户端，SwiftUI，无第三方依赖。
两种模式：
- **本机 Brain（内置，1.0.1 新增）**：Brain 服务直接跑在 App 里，不依赖任何 Mac / Python / 服务器。填一个 OpenAI 兼容的 Chat Completions 接口地址 + 模型名 + API Key 即可对话，可看到 App 内屏幕预览（多模态模型）并在画面上画标注。
- **远程 Brain**：走 Freefall 原生 v1 WebSocket 协议（`/v1/session`）连接你自己部署的 Freefall Brain。

## 功能

- **连接**：ws://（局域网）或 wss://（远程 Brain），可选 `Authorization: Bearer`。
- **文本**：`input.text.append` 发送任务。
- **实时语音**：`live.start` + 24kHz PCM16 麦克风帧（`audio_in`）+ 播放 Brain 的 `voice_out`（或 AVSpeechSynthesizer 朗读 `say`）。
- **会话界面**：`say` / `live.transcript` / `live.state` / `live.activity` / `task.updated` / `confirm.request`（允许/拒绝）/ `error`。
- **屏幕共享（应用内）**：ReplayKit 抓取本应用画面 → JPEG 帧 → Brain 能"看到"。
- **Guide 模式**：iOS 无法向其他 App 注入输入，本客户端以 `mode: guide`、`capabilities: [live, voice.out, draw]` 接入；收到 draw 类指令（box/circle/ellipse/arrow/line/point/step/label/card/answer/marker/highlight/erase/clear）时在画面预览上叠加绘制并回 `observed.via = overlay`，其余指令回 `ok=false`（不执行）。

## 本机 Brain（内置）

设置 → Brain 模式选「本机 Brain（内置）」，填写：

| 项 | 说明 | 默认 |
|---|---|---|
| 接口地址 | OpenAI 兼容的 `/v1` 根地址（会请求 `<地址>/chat/completions`） | `https://api.openai.com/v1` |
| 模型 | 支持多模态更好（能看到屏幕预览）；纯文本模型也能用 | `gpt-4o-mini` |
| API Key | 仅保存到本机 UserDefaults，随 App 卸载删除 | 空 |

内置 Brain 复刻了上游 brain 的输出契约：模型只回一个 JSON `{"say": "...", "draw": [...]}`，`draw` 用协议同一套绘制指令（box/highlight/circle/ellipse/arrow/line/underline/pen/label），App 直接把标注叠在画面上；`say` 走对话气泡 + 朗读。画布坐标空间 = 屏幕预览像素尺寸，会作为提示词的一部分告诉模型。

## 构建

```bash
xcodegen generate
open Freefall.xcodeproj   # Xcode 15+, iOS 16.0+
```
或直接使用 GitHub Actions 云 Mac 产物 IPA。

## 使用

0. 不想部署 Brain：设置里选「本机 Brain（内置）」，填接口地址 / 模型 / API Key 就行。
1. 想用远程 Brain：在 Mac / Linux / Windows 上运行 Freefall Brain（默认 `127.0.0.1:8765`）。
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
  Brain/    LocalBrain.swift（内置 Brain：OpenAI 兼容 Chat Completions + 绘制指令）
  Ink/      InkParser.swift
  UI/       RootView.swift, FeedRow.swift, InkCanvas.swift, SettingsView.swift
```

## 说明 / 限制

- 开源协议沿用上游仓库（见上游 LICENSE）。
- iOS 系统限制：不能读取其他 App 画面（仅能抓取本 App 画面），不能向其他 App 注入触控/键盘。因此本客户端定位为 **guide（讲解 + 标注）** 与 **语音/文本对话** 端，不代替 macOS/Linux/Windows 的执行端。
- 未在 App Store 分发，自签 IPA 需自备签名（Sideloadly / TrollStore / 企业证书 / 个人开发者账号）。
