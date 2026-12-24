import SwiftUI
import UniformTypeIdentifiers

/// iOS 26.4–26.x: use an authorized XCTest session or a compatible WDA.
struct RunnerSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var removing = false

    var body: some View {
        Section("系统自动化 · \(model.support.versionLabel)") {
            Text("GUIDE 只对话。开启 AGENT 后，AI 任务会把全屏截图发给所选模型，并可操作手机。请只连接可信的服务。")
                .font(.footnote).foregroundStyle(.secondary)
            if model.brainMode == "local" {
                LabeledContent("控制状态", value: model.automationReady ? "AGENT" : "GUIDE")
                if !model.wdaInfo.isEmpty {
                    Text(model.wdaInfo)
                        .font(.footnote).foregroundStyle(model.automationReady ? Color.green : Color.secondary)
                }
                if model.launcherActive {
                    Text("启动器 · \(model.launcherState) \(model.launcherDetail)")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !model.usesInProcess && model.launcherState == "running" && !model.wdaOnline {
                        Button("重新检测 WDA") { model.checkWDA() }
                    }
                    Button("停止本机控制", role: .destructive) { model.stopAutomationLauncher() }
                } else if model.wdaOnline {
                    Button("断开 WDA") { model.disconnectWDA() }
                } else {
                    Group {
                        Text("首次配置本机控制").font(.headline)
                        Text("1. 在 iPhone 设置中打开开发者模式和 UI 自动化。\n2. USB 连接 Windows，解锁并信任电脑。用 idevice_pair 选择 Remote pairing，创建、验证并保存文件。\n3. 把文件私下传到这台 iPhone，勿分享。连接 Wi-Fi，开启指向 10.7.0.1 的本地回环（如 LocalDevVPN）。")
                            .font(.footnote)
                        if model.hasPairing {
                            Label("已导入远程配对记录", systemImage: "doc.badge.checkmark")
                            Button(model.preferRunner ? "启动已安装的 Runner" : "启动本机控制（XCTest）") {
                                model.startAutomationLauncher()
                            }
                        } else {
                            Button("导入 RPPairing 文件") { choosing = true }
                        }
                        DisclosureGroup("已挂载镜像或已有 WDA") {
                            if !model.preferRunner {
                                Button("尝试使用已挂载的开发者镜像") { model.useMountedImage() }
                            }
                            if model.hasPairing {
                                Toggle("改用已安装的 WDA Runner", isOn: $model.preferRunner)
                                Button("移除本机配对副本", role: .destructive) { removing = true }
                            }
                            TextField("已运行的 WDA 地址", text: $model.wdaBase)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                            Button("检测并连接 WDA") { model.checkWDA() }
                        }
                    }
                    .disabled(model.localBusy)
                }
                if model.automationReady {
                    Text("回到主页，点麦克风说「返回主屏幕」。这条测试指令在本机执行，不向模型发送截图，也不需要 API Key。")
                        .font(.footnote)
                }
                Toggle("后台保活（静音音频）", isOn: $model.keepAliveOn)
            } else {
                Text("如需控制手机，请先选择本机 Brain。").font(.footnote)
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
