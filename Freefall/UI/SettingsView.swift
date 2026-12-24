import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Brain 来源") {
                    Picker("运行位置", selection: $model.brainMode) {
                        Text("本机 Brain（内置）").tag("local")
                        Text("远程 Brain（WebSocket）").tag("remote")
                    }
                    .pickerStyle(.segmented)

                    if model.brainMode == "local" {
                        Text("大脑直接运行在 App 里：用自己的 OpenAI 兼容接口（Chat Completions）做对话 + 看屏幕 + 画标注，不需要电脑上的 brain 服务。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("连接到电脑上运行的 Freefall brain（ws://…:8765/v1/session）。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if model.brainMode == "local" {
                    Section("本机 Brain 模型") {
                        TextField("https://api.openai.com/v1", text: $model.llmBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("模型名，如 gpt-4o-mini / qwen-vl-plus", text: $model.llmModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("API Key", text: $model.llmKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        ModelKeyHint()
                        Button("保存并启用本机 Brain") {
                            model.connect()
                            dismiss()
                        }
                    }
                } else {
                    Section("远程 Brain") {
                        TextField("ws://192.168.1.10:8765/v1/session", text: $model.urlText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        SecureField("访问令牌（可选，Bearer）", text: $model.tokenText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(model.phase == .ready ? "重新连接" : "连接") {
                            model.connect()
                            dismiss()
                        }
                    }
                }

                if model.support.usesRemotePairingFile {
                    RunnerSettings()
                } else {
                    Section("系统自动化") {
                        TextField("自动化端点（WDA），默认 http://127.0.0.1:8100", text: $model.wdaBase)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        HStack {
                            Text(model.wdaInfo.isEmpty ? "尚未检测" : model.wdaInfo)
                                .font(.footnote)
                                .foregroundStyle(model.automationReady ? .green : .secondary)
                            Spacer()
                            Button("检测") { model.checkWDA() }
                        }
                        Toggle("后台保活（静音音频）", isOn: $model.keepAliveOn)

                        if model.brainMode == "local" && model.usesInProcess {
                            Divider()
                            if model.pairingOn {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(model.pairingPIN.isEmpty ? "正在等待系统发起配对…" : "PIN：\(model.pairingPIN)")
                                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                                    Text("去 设置 → 隐私与安全性 → 开发者模式 → 「与 Nova 配对」，输入上面的 PIN。\n前提：① 已连 Wi‑Fi ② 开发者模式已开启 ③ LocalDevVPN 已连接 ④ 首次配对时允许「本地网络」权限（若没弹过或之前拒绝过：设置 → 隐私与安全性 → 本地网络 → 打开 Freefall）。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(model.pairingLog.isEmpty ? "" : "状态：\(model.pairingLog)")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                    HStack {
                                        Button("打开设置 App") { model.openSettingsApp() }
                                            .buttonStyle(.bordered)
                                        Button("打开 Freefall 设置") { model.openAppSettingsPage() }
                                            .buttonStyle(.bordered)
                                        Button("取消配对") { model.cancelPairing() }
                                            .buttonStyle(.bordered)
                                    }
                                }
                            } else {
                                Button {
                                    model.beginPairing()
                                } label: {
                                    Label("① 配对这台 iPhone（iOS 27 免电脑）", systemImage: "link.badge.plus")
                                }
                            }
                            Button {
                                model.startAutomationLauncher()
                            } label: {
                                Label("② 启动自动化服务（自动挂载 DDI）", systemImage: "play.circle")
                            }
                            Button(role: .destructive) {
                                model.resetPairingData()
                            } label: {
                                Label("重置配对数据（清除配对文件与身份密钥）", systemImage: "trash")
                            }
                            if model.launcherState != "idle" {
                                HStack {
                                    Text("启动器：\(model.launcherState)\(model.launcherDetail.isEmpty ? "" : " · " + model.launcherDetail)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("停止") { model.stopAutomationLauncher() }
                                }
                            }
                        }
                        Button("重新运行引导") { model.setupDone = false; dismiss() }
                    }
                }
                Section("语音与朗读") {
                    Toggle("朗读回复（系统 TTS）", isOn: $model.ttsOn)
                }
                Section("当前会话") {
                    LabeledContent("状态", value: statusText)
                    LabeledContent("Brain", value: model.brainName.isEmpty ? "—" : model.brainName)
                    LabeledContent("模型", value: model.brainModel.isEmpty ? "—" : model.brainModel)
                    LabeledContent("模式", value: model.automationReady ? "AGENT" : "GUIDE")
                }
                Section {
                    Button("清空对话") { model.clearFeed() }
                    Button("断开连接", role: .destructive) {
                        if model.launcherActive { model.stopAutomationLauncher() } else { model.disconnectWDA() }
                        model.disconnect()
                    }
                }
                Section("关于") {
                    Text("Freefall for iOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · 社区客户端")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onChange(of: model.brainMode) { newMode in
                if newMode == "local" {
                    model.connect()
                } else {
                    if model.support.usesRemotePairingFile {
                        if model.launcherActive { model.stopAutomationLauncher() } else { model.disconnectWDA() }
                    }
                    model.disconnect()
                }
            }
            .navigationTitle("设置")
            .onDisappear { model.saveModelKey() }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .fileImporter(isPresented: $model.choosingPairing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): model.importPairing(from: url)
            case .failure(let error): model.pairingSelectionFailed(error)
            }
        }
    }

    var statusText: String {
        switch model.phase {
        case .offline: return "未连接"
        case .connecting: return "连接中"
        case .ready: return model.brainMode == "local" ? "本机 Brain 就绪" : "已连接"
        case .failed(let e): return "失败：\(e)"
        }
    }
}

struct ModelKeyHint: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if model.usesOpenAI {
                if model.missingOpenAIKey {
                    Link("前往 OpenAI 创建 API Key", destination: URL(string: "https://platform.openai.com/api-keys")!)
                    Text("API 与 ChatGPT 订阅分开计费。未填密钥也可以测试听写和本机主屏幕按键。")
                }
                if model.llmModel == "gpt-4o-mini" {
                    Button("切换到 gpt-5.4-mini") { model.llmModel = "gpt-5.4-mini" }
                        .buttonStyle(.bordered)
                }
            }
            Text("密钥按接口保存在本机钥匙串。只填写可信服务的专用密钥。")
            if !model.keyWarning.isEmpty { Text(model.keyWarning).foregroundStyle(.orange) }
        }
        .font(.footnote)
    }
}
