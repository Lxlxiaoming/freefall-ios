# Freefall for iOS（社区 iOS 客户端）

## 此副本的 iOS 26.5 适配（1.5.3，构建号 12）

iOS 26.4 至 26.x 可选择本机或远程 Brain。下文早期版本的配对、引导和模式说明以本节为准。内置 XCTest 与远程配对分开判断。手机端免电脑配对入口仍保留给 iOS 27 及以上。本机控制路径参考 [Poki 的 iPhone 实现](https://github.com/JosssphZhou/poki/blob/main/native/ios-app/README.md)，需在自己的设备验证授权与操作。

1. 选「本机 Brain」，可暂时留空 API Key。完成引导后点聊天框旁的麦克风说「返回主屏幕」。约 1.8 秒静音后结束收音，或点发送。识别结果应成为用户消息。GUIDE 会说明缺少控制权限。键盘麦克风只听写到当前文本框。
2. 打开开发者模式和 UI 自动化。在 Windows 通过 USB 连接已解锁的手机，确认信任。用 [idevice_pair](https://github.com/jkcoxson/idevice_pair#usage) 选择 Remote pairing，创建、验证、保存这台 iPhone 的配对文件，私下传至手机。不要分享文件或截图显示内容。普通 Lockdown 文件不适用。
3. 在「设置 → 系统自动化」中导入 RPPairing。若已将 Freefall-RPPairing.plist 放进 Freefall 的文稿根目录，点「从 Freefall 文稿直接导入」。其他位置请点「从『文件』选择配对记录」。导入会校验格式并读回核对本机副本，不会覆盖已有记录或删除原件。导入不需要回环。
   启动时连接 Wi-Fi，开启本机回环至 10.7.0.1。点「启动本机控制（XCTest）」，等待镜像校验并在手机上确认系统授权。此时才会验证实际配对。也可以展开「已挂载镜像或已有 WDA」复用已挂载的开发者镜像、连接自己已授权的 WDA，或切换为已安装的兼容 Runner。
4. 顶部变为 AGENT 后再说「返回主屏幕」。这条完整指令直接请求主屏幕按键，无需模型或截图。它可以用于区分语音、控制和模型故障。测试后可在设置停止控制。控制仅在当前会话启用。
5. 要进行其他 AI 任务，请配置可信的 Chat Completions 地址和支持图片与工具调用的模型。默认 OpenAI 接口需要单独的 API 额度。API Key 按服务保存在本机钥匙串。生产部署建议通过自有后端管理密钥。除本机测试外的 AGENT 任务会将全屏截图传给模型并可能执行操作。请避开敏感页面。打开设置或点「停止任务」可停止后续步骤，已发出的操作无法撤回。
- 内置启动器从 iOS 26.4 开始使用 Cryptex 开发者镜像，按版本隔离缓存并校验各文件。手动 IPA 工作流在 macOS 上运行兼容性测试。实际配对、授权和触控仍需真机验证。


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
| 模型 | AGENT 需要图像输入和工具调用。保留用户已设置的模型 | `gpt-5.4-mini` |
| API Key | 仅保存在本机钥匙串。清空并保存可删除当前服务的密钥 | 空 |

内置 Brain 复刻了上游 brain 的输出契约：模型只回一个 JSON `{"say": "...", "draw": [...]}`，`draw` 用协议同一套绘制指令（box/highlight/circle/ellipse/arrow/line/underline/pen/label），App 直接把标注叠在画面上；`say` 走对话气泡 + 朗读。画布坐标空间 = 屏幕预览像素尺寸，会作为提示词的一部分告诉模型。

## 全系统自动化（Poki 原理，1.2.0 新增）

引导共 7 步（首次启动自动进入，设置里可「重新运行引导」）：
开发者模式 → 本地连接 → 本地连接快捷指令 → 配对 → UI 自动化 → 后台运行 → 连接模型。

实现原理与 [Poki](https://github.com/JosssphZhou/poki) 一致的分层：
1. **开发者模式**：iOS 的 Developer Mode 打开后，才允许本机调试通道与自动化。
2. **本地连接**：用 LocalDevVPN 之类的回环隧道把 10.7.0.1 映射到 iPhone 本机，让 App 能访问本机开发者服务（配对服务 / UI 自动化服务）。
3. **本地连接快捷指令**：把「开启回环」做成快捷指令，一键拉起。
4. **配对**：控制器与这台 iPhone 之间建立配对信任（Poki 的启动器会自动完成，本 App 直接复用同一台机器上已配对的自动化端点）。
5. **UI 自动化**：检测 WebDriverAgent 兼容端点（默认 `http://127.0.0.1:8100`，可在引导/设置里修改），端点就绪后顶部徽标从 `GUIDE` 变成 `AGENT`。
6. **后台运行**：静音音频保活（AVAudioSession playback + 循环静音播放 + 后台任务续期），切到别的 App 时代理不会停。
7. **连接模型**：OpenAI 兼容 Chat Completions 接口 + 模型 + Key。

### AGENT 模式（全系统操作）

当自动化端点在线时，本机 Brain 会进入 agent 循环（最多 12 步）：

1. `GET /screenshot` 取整屏截图 → 压成 JPEG 发给模型（带归一化 0-1000 坐标系说明）。
2. 模型返回 `tool_calls`，App 通过 WDA 端点执行：
   - `tap(x,y)` → `POST /wda/tap/0`
   - `swipe(x1,y1,x2,y2,duration)` → `POST /wda/dragfromtoforduration`
   - `type_text(text)` → `POST /wda/keys`
   - `press_button(name)` → `POST /wda/pressButton`（如 home）
   - `wait(seconds)`、`done()`
3. 执行结果作为 `tool` 消息回填，再截下一张屏幕继续，直到模型给出最终回答或调用 `done`。

### 语音输入

本机模式下点麦克风会走系统语音识别（SFSpeechRecognizer，zh-CN）：实时显示听写内容，说话结束自动把文字交给 AI（有自动化端点时走 AGENT 循环，否则走普通对话）。文字输入同样可用。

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
  Audio/    AudioIO.swift、SpeechInput.swift（语音识别）（MicCapture, VoicePlayer, Speaker）
  Capture/  ScreenFeed.swift（ReplayKit）
  Brain/    LocalBrain.swift（内置 Brain）、AgentBrain.swift（AGENT 工具循环）
  Automation/ WDAClient.swift（自动化端点 HTTP）、KeepAlive.swift（后台保活）
  Ink/      InkParser.swift
  UI/       RootView.swift、SetupWizardView.swift（7 步引导）, FeedRow.swift, InkCanvas.swift, SettingsView.swift
```

## 说明 / 限制

- 开源协议沿用上游仓库（见上游 LICENSE）。
- iOS 系统限制：不能读取其他 App 画面（仅能抓取本 App 画面），不能向其他 App 注入触控/键盘。因此本客户端定位为 **guide（讲解 + 标注）** 与 **语音/文本对话** 端，不代替 macOS/Linux/Windows 的执行端。
- 未在 App Store 分发，自签 IPA 需自备签名（Sideloadly / TrollStore / 企业证书 / 个人开发者账号）。

## 内置启动器（1.3.0，移植自 Poki 的 Rust launcher）

源码 `native/launcher`（Rust，配对 + DDI 挂载 + 启动 WDA Runner）与 `desktop/core`、`native/patches` 已引入本仓库；
静态库 `libpoki_launcher.a` 由 `.github/workflows/build-launcher.yml` 在 macOS runner 上编译，发布在 release `launcher-v1`，
App 构建时由 `scripts/fetch-launcher.sh` 自动下载，链接进 `Freefall`（C ABI 见 `native/launcher/include/poki_launcher.h`）。

App 里的入口（设置 → 系统自动化，仅本机 Brain 模式）：
1. 「① 配对这台 iPhone」→ 调 `poki_pair_start`，用 `NetService` 广播 `_remotepairing-pairable-host._tcp`，屏幕显示 PIN；
   iOS 27 上到「设置 → 隐私与安全性 → 远程配对」选 Freefall 输入 PIN，配对文件存到 Documents/pairing.plist。
2. 「② 启动自动化服务」→ 先由 `DeveloperDiskImage` 下载对应版本的 DDI 到 Documents/ddi，再调 `poki_launcher_new/start`
   （`in_process=false`，走 WDA Runner 路径），事件实时回显在设置页。

仍需外部条件：手机上装有 WDA Runner（如 Poki Runner）才会有 127.0.0.1:8100 端点；
或进一步移植 Poki 的 iOS 27 in-process 自动化（`InProcess.m` 等）后即可完全独立。

## iOS 27 进程内自动化（1.4.0）

移植了 Poki 的 in-process 自动化桥：`Native/InProcess.{h,m}`（PKInProcess，206 KB，动态调用 XCTest 私有框架完成截图/触控/输入/按键/启动 App）、`Native/RecoveredNative.{h,m}`、`Native/DuoDisplayMatch.h`，以及 Swift 侧 `Automation/ScreenDriver.swift`（`ScreenDriver` 协议 + `InProcessDriver`）。

流程（设置 → 系统自动化）：
1. 「① 配对这台 iPhone」→ 屏幕显示 PIN，在系统「设置 → 隐私与安全性 → 远程配对」选 Freefall 输入 PIN。
2. 「② 启动自动化服务」→ App 下载 DDI，调 `poki_launcher`（`in_process=true`，只挂 DDI）→ 状态变 running 后自动调 `PKInProcess.shared().prepare()`（系统会弹 UI 自动化授权，点允许）。
3. 就绪后顶部徽标变 `AGENT`，Agent 循环通过 `InProcessDriver` 直接在本进程内截图 / `tap` / `swipe` / `type_text` / `press_button` / `open_app`，不再依赖 8100 端口和外部 Runner。
