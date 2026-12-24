import SwiftUI
import UIKit

struct WizardStep {
    var icon: String
    var title: String
    var lead: String
    var bullets: [String]
    var buttonTitle: String?
    var action: String?
}

struct SetupWizardView: View {
    @EnvironmentObject var model: AppModel
    @State private var step = 0

    private var steps: [WizardStep] {
        guard model.support.usesRemotePairingFile else { return standardSteps }
        return [
            WizardStep(icon: "brain.head.profile", title: "连接模型",
                       lead: "选择本机 Brain 使用模型接口，或连接自己部署的远程 Brain。",
                       bullets: ["本机模式支持 OpenAI 兼容的 Chat Completions 接口。", "可以先跳过 API Key。在主页点麦克风测试听写，键盘上的麦克风只会填写当前输入框。"],
                       buttonTitle: nil, action: "chooseBrain"),
            WizardStep(icon: "hand.tap.fill", title: "按需开启自动化",
                       lead: "\(model.support.versionLabel) 初始为 GUIDE。启用本机控制后，主页会显示 AGENT。",
                       bullets: ["点「完成」，再到「设置 → 系统自动化」导入 Windows 生成的远程配对文件，启动本机控制。也可连接已有的 WDA。",
                                 "在 AGENT 模式说「返回主屏幕」可单独测试手机控制，无需 API Key。",
                                 "其他 AI 任务会将全屏截图发送给所选模型。请只连接可信的服务。"],
                       buttonTitle: nil, action: "finish")
        ]
    }

    private let standardSteps: [WizardStep] = [
        WizardStep(icon: "hammer.fill", title: "开发者模式",
                   lead: "打开 iPhone 的开发者模式，这是整条自动化链路的第一把钥匙。",
                   bullets: ["打开「设置 → 隐私与安全性 → 开发者模式」", "打开开关并按提示输入密码、重启 iPhone", "重启后解锁手机，再次确认打开开发者模式"],
                   buttonTitle: "打开设置", action: "settings"),
        WizardStep(icon: "link", title: "本地连接",
                   lead: "在 iPhone 本机建立一条回环通道。Poki 用 LocalDevVPN 把 10.7.0.1 映射回本机，这样 App 才能访问开发者服务（配对服务、UI 自动化）。",
                   bullets: ["在 App Store 安装 LocalDevVPN 类本地回环 VPN", "打开 VPN 开关，状态栏出现 VPN 标记", "回到本页点下一步"],
                   buttonTitle: "打开 App Store", action: "appstore"),
        WizardStep(icon: "square.stack.3d.up.fill", title: "本地连接快捷指令",
                   lead: "把「打开本地连接」做成一个快捷指令，一键启用回环通道，重启手机后也能马上恢复。",
                   bullets: ["打开「快捷指令」，新建一个 Shortcut 运行 LocalDevVPN 的开关", "把它加到控制中心或轻点背面", "每次重启手机后先执行一次"],
                   buttonTitle: "打开快捷指令", action: "shortcuts"),
        WizardStep(icon: "person.badge.key.fill", title: "配对",
                   lead: "让这台 iPhone 信任自己的自动化控制器。Poki 的引导里这一步由启动器自动完成；本 App 直接连接已经配对的自动化端点。",
                   bullets: ["已安装 Poki 的话：按它的引导完成「配对」，共享同一套本机自动化端点", "配对记录只保存在本机，不会上传", "下一步会检测自动化服务是否在线"],
                   buttonTitle: nil, action: nil),
        WizardStep(icon: "hand.tap.fill", title: "UI 自动化",
                   lead: "读屏、点按、打字、滑动全靠它。内置的启动器会完成配对和开发者镜像（DDI）挂载，让 iPhone 具备自动化能力。",
                   bullets: ["① 先确认：连上 Wi‑Fi、设置 → 隐私与安全性 → 开发者模式 已开启、LocalDevVPN 已连接；再点「配对这台 iPhone」，允许「本地网络」权限",
                             "系统会跳到设置 App：进入 设置 → 隐私与安全性 → 开发者模式 → 「与 Nova 配对」，输入 App 屏幕（或通知）上显示的 PIN",
                             "② 点「启动自动化服务」，App 会自动下载并挂载 DDI（需要网络能访问 GitHub raw，失败可重试）",
                             "③ 启动完成后点「检测自动化服务」，状态变绿即为 AGENT 模式",
                             "如果显示「无法连接服务器」：说明自动化服务还没启动或配对失败，按 ①②③ 重试即可"],
                   buttonTitle: nil, action: nil),
        WizardStep(icon: "moon.zzz.fill", title: "后台运行",
                   lead: "切到别的 App 时代理不能睡。开启静音音频保活和后台任务续期，AI 在后台也能继续看屏幕、执行操作。",
                   bullets: ["静音音频循环保持进程存活", "后台任务每 20 秒续期", "建议同时关闭低电量模式"],
                   buttonTitle: nil, action: nil),
        WizardStep(icon: "brain.head.profile", title: "连接模型",
                   lead: "最后填上你的模型接口，AI 大脑就绪。支持任何 OpenAI 兼容的 Chat Completions 接口。",
                   bullets: ["接口地址例如 https://api.openai.com/v1", "模型建议选支持图像输入的多模态模型", "API Key 只保存在本机"],
                   buttonTitle: "完成，开始使用", action: "finish"),
    ]
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.06, blue: 0.10), Color(red: 0.10, green: 0.11, blue: 0.20)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(0..<steps.count, id: \.self) { i in
                        Capsule().fill(i <= step ? Color.white : Color.white.opacity(0.18)).frame(height: 3)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 14)

                TabView(selection: $step) {
                    ForEach(0..<steps.count, id: \.self) { i in
                        stepPage(i).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                HStack {
                    if step > 0 {
                        Button("上一步") { withAnimation { step -= 1 } }
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Button(step == steps.count - 1 ? "完成" : "下一步") {
                        if step == steps.count - 1 {
                            model.setupDone = true
                            model.connect()
                        } else {
                            withAnimation { step += 1 }
                        }
                    }
                    .font(.headline)
                    .padding(.horizontal, 26).padding(.vertical, 12)
                    .background(Color.white.opacity(0.92), in: Capsule())
                    .foregroundStyle(.black)
                }
                .padding(.horizontal, 24).padding(.bottom, 18)
            }
        }
    }

    @ViewBuilder
    private func stepPage(_ i: Int) -> some View {
        let st = steps[i]
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Spacer(minLength: 12)
                HStack { Spacer()
                    Image(systemName: st.icon)
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 112, height: 112)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    Spacer()
                }
                Text("第 \(i + 1) / \(steps.count) 步").font(.caption).foregroundStyle(.white.opacity(0.5))
                Text(st.title).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                Text(st.lead).font(.body).foregroundStyle(.white.opacity(0.82)).lineSpacing(4)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(st.bullets, id: \.self) { b in
                        HStack(alignment: .top, spacing: 10) {
                            Circle().fill(Color.white.opacity(0.45)).frame(width: 6, height: 6).padding(.top, 7)
                            Text(b).foregroundStyle(.white.opacity(0.75)).font(.subheadline)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                stepControl(i)
                Spacer(minLength: 20)
            }
            .padding(.horizontal, 24)
        }
    }
    @ViewBuilder
    private func stepControl(_ i: Int) -> some View {
        let st = steps[i]
        VStack(alignment: .leading, spacing: 12) {
            if let title = st.buttonTitle, st.action != "finish" {
                Button(title) { open(st.action) }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
            }
            if st.action == "chooseBrain" {
                Picker("运行位置", selection: $model.brainMode) {
                    Text("本机 Brain").tag("local")
                    Text("远程 Brain").tag("remote")
                }.pickerStyle(.segmented)
            }
            if i == 4 {
                TextField("http://127.0.0.1:8100", text: $model.wdaBase)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                Button("检测自动化服务") { model.checkWDA() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .foregroundStyle(.white)
                Text(model.wdaInfo.isEmpty ? "尚未检测" : model.wdaInfo)
                    .font(.footnote)
                    .foregroundStyle(model.wdaOnline ? .green : .white.opacity(0.6))
            }
            if i == 5 {
                Toggle("开启后台保活", isOn: $model.keepAliveOn)
                    .tint(.green)
                    .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            if i == 6 || st.action == "chooseBrain" {
                Group {
                    if st.action == "chooseBrain" && model.brainMode == "remote" {
                        TextField("WebSocket 地址", text: $model.urlText)
                        SecureField("访问令牌（可选）", text: $model.tokenText)
                    } else {
                        TextField("接口地址", text: $model.llmBaseURL)
                        TextField("模型", text: $model.llmModel)
                        SecureField("API Key", text: $model.llmKey)
                    }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                if model.brainMode == "local" {
                    ModelKeyHint().foregroundStyle(.white)
                }
            }
        }
    }

    private func open(_ action: String?) {
        guard let action else { return }
        var s = ""
        switch action {
        case "settings": s = "App-Prefs:Privacy&path=DEVELOPER_MODE"
        case "appstore": s = "https://apps.apple.com/search?term=LocalDevVPN"
        case "shortcuts": s = "shortcuts://"
        default: return
        }
        if let u = URL(string: s) { UIApplication.shared.open(u) }
    }
}
