import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0.045, green: 0.05, blue: 0.075).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                feedList
                liveBubble
                if let c = model.confirm { confirmCard(c) }
                if let t = model.task { taskStrip(t) }
                composer
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .fullScreenCover(isPresented: Binding(get: { !model.setupDone }, set: { _ in })) {
            SetupWizardView().environmentObject(model)
        }
        .onChange(of: scenePhase) { ph in
            if ph == .active { model.autoCheckWDA() }
            if ph == .background { model.cancelSpeech() }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 10) {
            Circle().fill(dotColor).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.brainName.isEmpty ? "Freefall" : model.brainName)
                    .font(.system(size: 16, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(model.automationReady ? "AGENT" : "GUIDE")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background((model.automationReady ? Color.orange : Color.cyan).opacity(0.18))
                .foregroundStyle(model.automationReady ? .orange : .cyan)
                .clipShape(Capsule())
            Button {
                model.cancelSpeech()
                model.cancelAgent()
                showSettings = true
            } label: {
                Image(systemName: "gearshape").font(.system(size: 18))
            }
            .foregroundStyle(.white.opacity(0.8))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.04))
    }

    private var dotColor: Color {
        switch model.phase {
        case .ready: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .offline: return .gray
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .ready:
            if model.speechOn { return model.speechPartial.isEmpty ? "正在听…" : "正在听：\(model.speechPartial)" }
            if model.localBusy { return model.automationReady ? "正在执行…" : "等待模型回复…" }
            if model.brainMode == "local" {
                if model.missingOpenAIKey { return "未填 API Key · 可测试听写" }
                return "本机 · \(model.llmModel)"
            }
            return model.brainModel.isEmpty ? "已连接" : "已连接 · \(model.brainModel)"
        case .connecting: return "连接中…"
        case .failed(let why): return "失败：\(why)"
        case .offline: return "未连接"
        }
    }
}
extension RootView {
    var feedList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if model.feed.isEmpty { emptyHint }
                    ForEach(model.feed) { item in
                        FeedRow(item: item)
                            .id(item.id)
                    }
                    if !model.guideSteps.isEmpty { guideStrip.id("guide") }
                    Color.clear.frame(height: 4).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
            }
            .onChange(of: model.feed.count) { _ in scroll(proxy) }
            .onChange(of: model.inkTick) { _ in scroll(proxy) }
            .onChange(of: model.liveAgent) { _ in scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Freefall for iOS").font(.system(size: 22, weight: .bold))
            Text(model.automationReady ? "AGENT 已启用。说「返回主屏幕」可以在本机测试控制。其他 AI 任务会把全屏截图传给模型并可能执行操作。" : "GUIDE 只回答和标注。要操作其他 App，请先在「设置 → 本机 Brain → 系统自动化」启用控制。")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            if model.brainMode == "local" {
                Text("点下方麦克风说话，停顿约 2 秒后自动发送。再点一次可立即结束收音。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if model.phase != .ready {
                Button("连接 Brain") { model.connect() }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var guideStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("GUIDE").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.cyan)
            ForEach(Array(model.guideSteps.enumerated()), id: \.offset) { _, step in
                Text(step).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.72))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
extension RootView {
    @ViewBuilder var liveBubble: some View {
        if model.liveActive || !model.liveUser.isEmpty || !model.liveAgent.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !model.liveUser.isEmpty {
                    Text(model.liveUser).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                if !model.liveAgent.isEmpty {
                    Text(model.liveAgent).font(.system(size: 15))
                }
                HStack(spacing: 6) {
                    Circle().fill(.cyan).frame(width: 6, height: 6)
                    Text(model.liveActive ? "Live · 正在聆听" : "Live").font(.system(size: 10, design: .monospaced)).foregroundStyle(.cyan)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cyan.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
    }

    func confirmCard(_ c: ConfirmPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(c.title).font(.system(size: 15, weight: .semibold))
            if !c.detail.isEmpty { Text(c.detail).font(.system(size: 12)).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                Button("拒绝") { model.replyConfirm(false) }
                    .buttonStyle(.bordered).tint(.gray)
                Button("允许") { model.replyConfirm(true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 14).padding(.bottom, 6)
    }

    func taskStrip(_ t: TaskInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checklist").font(.system(size: 12))
            Text(t.title.isEmpty ? t.state : t.title).font(.system(size: 12)).lineLimit(1)
            Spacer()
            Text(t.state).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 14).padding(.bottom, 6)
    }
}
extension RootView {
    var composer: some View {
        VStack(spacing: 6) {
            if model.speechOn {
                HStack {
                    Image(systemName: "waveform").foregroundStyle(.red)
                    Text(model.speechPartial.isEmpty ? "正在听…" : model.speechPartial)
                        .font(.callout).lineLimit(4)
                    Spacer()
                    Button("取消") { model.cancelSpeech() }
                    Button("发送") { model.toggleMic() }
                        .disabled(model.speechPartial.isEmpty)
                }
                .padding(.horizontal, 16).padding(.top, 8)
            }
            if model.agentTask != nil {
                Button("停止任务", role: .destructive) { model.cancelAgent() }
                    .buttonStyle(.bordered)
            }
            if model.shareScreen { screenPreview }
            if model.phase != .ready {
                Button { model.connect() } label: {
                    Text(model.phase == .connecting ? "正在连接…" : (model.brainMode == "local" ? "启用本机 Brain" : "连接远程 Brain"))
                        .font(.system(size: 13))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.accentColor.opacity(0.9))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .disabled(model.phase == .connecting)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button { model.shareScreen.toggle() } label: {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 17))
                        .frame(width: 38, height: 38)
                        .background(Color.white.opacity(model.shareScreen ? 0.22 : 0.08))
                        .clipShape(Circle())
                }
                .foregroundStyle(model.shareScreen ? Color.cyan : Color.white)
                TextField("对 Freefall 说点什么…", text: $model.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .disabled(model.speechOn)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                if model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    micButton
                } else {
                    Button { model.sendDraft() } label: {
                        Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold))
                            .frame(width: 38, height: 38).background(Color.accentColor).clipShape(Circle())
                    }.foregroundStyle(.white)
                        .disabled(model.localBusy)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }

    var micButton: some View {
        Button { model.toggleMic() } label: {
            ZStack {
                Circle().fill(model.micOn || model.speechOn ? Color.red : Color.white.opacity(0.14)).frame(width: 38, height: 38)
                Image(systemName: model.micOn || model.speechOn ? "waveform" : "mic.fill").font(.system(size: 15))
            }
        }
        .foregroundStyle(.white)
        .disabled(model.localBusy)
        .accessibilityLabel(model.speechOn ? "结束听写并发送" : (model.micOn ? "结束语音" : "开始语音"))
    }

    var screenPreview: some View {
        ZStack {
            Color.black
            if let img = model.preview {
                Image(uiImage: img).resizable().scaledToFit()
                InkCanvas(scene: model.ink, logical: model.previewAspect)
            } else {
                HStack(spacing: 8) { ProgressView().tint(.white); Text("等待屏幕画面…").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
        }
        .frame(height: 170)
        .frame(maxWidth: .infinity)
        .clipped()
    }
}
