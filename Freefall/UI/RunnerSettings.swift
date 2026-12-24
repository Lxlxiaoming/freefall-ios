import SwiftUI
import UniformTypeIdentifiers

/// iOS 26.4–26.x: an external WDA or an installed runner with an authorized remote record.
struct RunnerSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var removing = false

    var body: some View {
        Section("系统自动化 · \(model.support.versionLabel)") {
            Text("普通对话无需 WDA。连接后，AGENT 模式会把屏幕截图发给所选模型，并可在设备上执行操作。")
                .font(.footnote).foregroundStyle(.secondary)
            if model.brainMode == "local" {
                if !model.launcherActive {
                    TextField("已运行的 WDA 地址", text: $model.wdaBase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .disabled(model.localBusy)
                    Button(model.wdaOnline ? "断开 WDA" : "检测并连接 WDA") {
                        if model.wdaOnline { model.disconnectWDA() } else { model.checkWDA() }
                    }
                    .disabled(model.localBusy)
                } else {
                    LabeledContent("本机 WDA", value: WDAClient.loopback)
                    Text("启动器 · \(model.launcherState) \(model.launcherDetail)")
                        .font(.footnote).foregroundStyle(.secondary)
                    if model.launcherState == "running" && !model.wdaOnline {
                        Button("重新检测 WDA") { model.checkWDA() }
                    }
                    Button("停止本机 Runner") { model.stopAutomationLauncher() }
                        .disabled(model.localBusy)
                }
                Text(model.wdaInfo.isEmpty ? "当前使用 GUIDE 模式" : model.wdaInfo)
                    .font(.footnote).foregroundStyle(model.wdaOnline ? Color.green : Color.secondary)
                if !model.launcherActive && !model.wdaOnline {
                    DisclosureGroup("从本机启动已安装的 Runner") {
                        Text("需要已签名安装的 WDA Runner、开发者模式及本地回环连接。请用电脑为这台 iPhone 完成远程配对，再导入自己的 RPPairing 文件。文件只保存在此 App，请勿分享。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if model.hasPairing {
                            Button("校验 Cryptex 镜像并启动 Runner") { model.startAutomationLauncher() }
                            Button("移除本机配对副本", role: .destructive) { removing = true }
                        } else {
                            Button("导入 RPPairing 文件") { choosing = true }
                        }
                    }
                    .disabled(model.localBusy)
                }
                Toggle("后台保活（静音音频）", isOn: $model.keepAliveOn)
            } else {
                Text("如需连接 WDA，请先选择本机 Brain。").font(.footnote)
            }
            Button("重新运行引导") { model.setupDone = false; dismiss() }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): model.importPairing(from: url)
            case .failure: model.wdaInfo = "未能读取所选文件。"
            }
        }
        .confirmationDialog("只移除 Freefall 保存的副本，原文件不受影响。", isPresented: $removing,
                            titleVisibility: .visible) {
            Button("移除副本", role: .destructive) { model.removeImportedPairing() }
            Button("取消", role: .cancel) {}
        }
    }
}
