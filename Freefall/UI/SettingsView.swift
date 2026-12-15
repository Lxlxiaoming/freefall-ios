import SwiftUI
import UIKit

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

                Section("系统自动化") {
                    TextField("自动化端点（WDA），默认 http://127.0.0.1:8100", text: $model.wdaBase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    HStack {
                        Text(model.wdaInfo.isEmpty ? "尚未检测" : model.wdaInfo)
                            .font(.footnote)
                            .foregroundStyle(model.wdaOnline ? .green : .secondary)
                        Spacer()
                        Button("检测") { model.checkWDA() }
                    }
                    Toggle("后台保活（静音音频）", isOn: $model.keepAliveOn)
                    Button {
                        if let u = URL(string: "https://github.com/JosssphZhou/poki") {
                            UIApplication.shared.open(u)
                        }
                    } label: {
                        Label("查看 Poki 安装说明（启动 Runner）", systemImage: "safari")
                    }
                    Button("重新运行引导") { model.setupDone = false; dismiss() }
                }
                Section("语音与朗读") {
                    Toggle("朗读回复（系统 TTS）", isOn: $model.ttsOn)
                }
                Section("当前会话") {
                    LabeledContent("状态", value: statusText)
                    LabeledContent("Brain", value: model.brainName.isEmpty ? "—" : model.brainName)
                    LabeledContent("模型", value: model.brainModel.isEmpty ? "—" : model.brainModel)
                    LabeledContent("模式", value: "guide（只解释/标注，不代替操作）")
                }
                Section {
                    Button("清空对话") { model.clearFeed() }
                    Button("断开连接", role: .destructive) { model.disconnect() }
                }
                Section("关于") {
                    Text("Freefall for iOS 1.0.1 · 第三方 iOS 客户端 + 内置本机 Brain，按 Freefall v1 协议实现，与上游 Freefall 项目无隶属关系。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onChange(of: model.brainMode) { newMode in
                if newMode == "local" {
                    model.connect()
                } else {
                    model.disconnect()
                }
            }
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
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
