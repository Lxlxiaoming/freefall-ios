import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Freefall Brain") {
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
                Section("语音与朗读") {
                    Toggle("朗读回复（系统 TTS 兜底）", isOn: $model.ttsOn)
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
                    Text("Freefall for iOS 1.0.0 · 第三方 iOS 客户端，按 Freefall v1 协议（protocol/freefall-protocol.v1.json）实现，与上游 Freefall 项目无隶属关系。")
                        .font(.footnote).foregroundStyle(.secondary)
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
        case .ready: return "已连接"
        case .failed(let e): return "失败：\(e)"
        }
    }
}
