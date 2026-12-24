import SwiftUI

/// iOS 26.4–26.x: use an authorized XCTest session or a compatible WDA.
struct RunnerSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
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
                        if !model.pairingNotice.isEmpty {
                            Text(model.pairingNotice).font(.footnote).foregroundStyle(.primary)
                        }
                        if model.hasPairing {
                            Label("已导入远程配对记录", systemImage: "doc.badge.checkmark")
                            Text("启动前请打开开发者模式和 UI 自动化，连接 Wi-Fi，开启指向 10.7.0.1 的本地回环。")
                                .font(.footnote)
                            Button(model.preferRunner ? "启动已安装的 Runner" : "启动本机控制（XCTest）") {
                                model.startAutomationLauncher()
                            }
                        } else if model.importingPairing {
                            ProgressView()
                        } else {
                            Text("如果已用 USB 把 Freefall-RPPairing.plist 传到 Freefall 文稿，请直接导入。此步骤无需回环。")
                                .font(.footnote)
                            Button("从 Freefall 文稿直接导入") { model.importUSBPairing() }
                            Button("从「文件」选择配对记录") { model.choosePairing() }
                            Text("首次配对请用 USB 连接 Windows，解锁并信任电脑。在 idevice_pair 选择 Remote pairing，创建、验证并保存文件。只传给这台 iPhone，切勿分享。")
                                .font(.footnote).foregroundStyle(.secondary)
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
                    .disabled(model.localBusy || model.importingPairing)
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
        .confirmationDialog("只移除 Freefall 保存的副本，原文件不受影响。", isPresented: $removing,
                            titleVisibility: .visible) {
            Button("移除副本", role: .destructive) { model.removeImportedPairing() }
            Button("取消", role: .cancel) {}
        }
    }
}
