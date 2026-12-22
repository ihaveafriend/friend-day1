import FriendDay1Shared
import PhotosUI
import SwiftUI

struct FocusHomeView: View {
    @ObservedObject var viewModel: FocusViewModel
    @ObservedObject private var store: MissionStore
    @ObservedObject private var recorder: ForegroundVoiceRecorder

    @State private var showHistory = false
    @State private var showSettings = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    @State private var showEditStepAlert = false
    @State private var editingStepText = ""

    @State private var showFinishSheet = false
    @State private var finishTargetStatus: MissionStatus = .completed
    @State private var finishReviewNote = ""

    @FocusState private var isInputFocused: Bool

    init(viewModel: FocusViewModel) {
        self.viewModel = viewModel
        self._store = ObservedObject(wrappedValue: viewModel.store)
        self._recorder = ObservedObject(wrappedValue: viewModel.recorder)
    }

    var body: some View {
        ZStack {
            MorningGold.backgroundGradient
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                missionSection
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                if let err = viewModel.errorMessage {
                    errorBanner(err)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                chatStream
                bottomInputBar
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        viewModel.selectedImageData = data
                    }
                }
                await MainActor.run {
                    selectedPhotoItem = nil
                }
            }
        }
        .sheet(isPresented: $showHistory) {
            HistorySheet(missions: store.historyMissions)
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
        }
        .sheet(isPresented: $showFinishSheet) {
            finishMissionSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .alert("修改今天第一步", isPresented: $showEditStepAlert) {
            TextField("写下今天唯一要完成的具体动作", text: $editingStepText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                store.updateFirstStep(editingStepText)
            }
        } message: {
            Text("保持一步到位、今天就能验证的粒度。")
        }
        .alert("当前已有进行中的唯一主线", isPresented: $viewModel.showReplaceMissionConfirm) {
            Button("继续死磕旧主线", role: .cancel) {
                viewModel.pendingLockEvaluation = nil
            }
            Button("归档旧主线并锁定新主线", role: .destructive) {
                viewModel.confirmReplaceMission()
            }
        } message: {
            if let current = store.activeMission, let next = viewModel.pendingLockEvaluation {
                Text("Friend Day1 一次只允许锁定 1 条主线。是否将「\(current.title)」移入历史复盘，并切换为「\(next.suggestedTitle)」？")
            } else {
                Text("是否归档当前主线并锁定新主线？")
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Image("BrandLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(MorningGold.gold.opacity(0.45), lineWidth: 0.8)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("Friend Day1")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(MorningGold.warmWhite)
                Text("一次只干一件事 · AI 军师")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(MorningGold.gold.opacity(0.85))
            }

            Spacer()

            Button {
                showHistory = true
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(MorningGold.warmWhite.opacity(0.9))
                    .frame(width: 36, height: 36)
                    .background(MorningGold.cardSurface)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(MorningGold.gold.opacity(0.24), lineWidth: 0.8))
            }
            .accessibilityLabel("历史战绩")

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(MorningGold.warmWhite.opacity(0.9))
                    .frame(width: 36, height: 36)
                    .background(MorningGold.cardSurface)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(MorningGold.gold.opacity(0.24), lineWidth: 0.8))
            }
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Current Unique Mission Card

    @ViewBuilder
    private var missionSection: some View {
        if let mission = store.activeMission {
            activeMissionCard(mission)
        } else {
            emptyMissionCard
        }
    }

    private var emptyMissionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(MorningGold.gold)
                    .frame(width: 7, height: 7)
                    .shadow(color: MorningGold.gold.opacity(0.8), radius: 4)
                Text("当前暂无锁定主线")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MorningGold.gold)
                Spacer()
                Text("DAY 1")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(MorningGold.amber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MorningGold.bronze.opacity(0.35))
                    .clipShape(Capsule())
            }

            Text("把脑子里的新想法说给我听——先泼冷水验靠谱，过了再开干。")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(MorningGold.warmWhite)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(3)

            Text("支持直接说话、打字或发截图；一次只锁定 1 件值得死磕的事。")
                .font(.system(size: 12))
                .foregroundStyle(MorningGold.mutedText)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(MorningGold.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(MorningGold.goldStrokeGradient, lineWidth: 1)
        )
    }

    private func activeMissionCard(_ mission: FocusMission) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("当前唯一主线")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MorningGold.gold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MorningGold.gold.opacity(0.14))
                    .clipShape(Capsule())

                verdictBadge(mission.verdict)

                Spacer()

                Button {
                    finishTargetStatus = .abandoned
                    finishReviewNote = ""
                    showFinishSheet = true
                } label: {
                    Text("放弃/复盘")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MorningGold.mutedText)
                }
            }

            Text(mission.title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(MorningGold.warmWhite)
                .fixedSize(horizontal: false, vertical: true)

            if !mission.summary.isEmpty {
                Text(mission.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(MorningGold.mutedText)
                    .lineLimit(2)
            }

            // Today's First Step row
            HStack(alignment: .center, spacing: 10) {
                Button {
                    store.toggleFirstStepDone()
                } label: {
                    Image(systemName: mission.firstStepDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(mission.firstStepDone ? MorningGold.verdictGo : MorningGold.gold)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text("今天第一步")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MorningGold.amber)
                    Text(mission.firstStep)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(mission.firstStepDone ? MorningGold.mutedText : MorningGold.warmWhite)
                        .strikethrough(mission.firstStepDone)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button {
                    editingStepText = mission.firstStep
                    showEditStepAlert = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MorningGold.gold.opacity(0.85))
                        .padding(6)
                        .background(MorningGold.gold.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(MorningGold.cardElevated)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.8)
            )

            Button {
                finishTargetStatus = .completed
                finishReviewNote = ""
                showFinishSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "flag.checkered")
                        .font(.system(size: 13, weight: .bold))
                    Text("干完了，开下一件")
                        .font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(MorningGold.goldButtonGradient)
                .foregroundStyle(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(MorningGold.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(MorningGold.goldStrokeGradient, lineWidth: 1.1)
        )
    }

    // MARK: - Advisor Chat Stream

    private var chatStream: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if store.displayedMessages.isEmpty {
                        quickStartHints
                            .padding(.top, 18)
                    } else {
                        ForEach(store.displayedMessages) { message in
                            messageRow(message)
                                .id(message.id)
                        }
                    }

                    if viewModel.isSending {
                        thinkingBubble
                            .id("thinking-indicator")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture {
                isInputFocused = false
            }
            .onChange(of: store.displayedMessages.count) { _, _ in
                if let last = store.displayedMessages.last {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .onChange(of: viewModel.isSending) { _, sending in
                if sending {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("thinking-indicator", anchor: .bottom)
                    }
                }
            }
        }
    }

    private var quickStartHints: some View {
        VStack(spacing: 10) {
            Text(store.activeMission == nil ? "试试直接对军师说" : "主线推进中，随时问军师")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MorningGold.dimText)

            let prompts = store.activeMission == nil
                ? [
                    "我想做一个给独立开发者用的单线程工具，帮我泼泼冷水",
                    "帮我评估下这个副业方向靠不靠谱，最大硬伤是什么"
                ]
                : [
                    "我现在卡在第一步，帮我拆成 30 分钟内能干完的动作",
                    "这个环节值不值得现在花时间，还是直接砍掉？"
                ]

            ForEach(prompts, id: \.self) { prompt in
                Button {
                    viewModel.inputText = prompt
                } label: {
                    HStack {
                        Text(prompt)
                            .font(.system(size: 13))
                            .foregroundStyle(MorningGold.warmWhite.opacity(0.85))
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MorningGold.gold)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(MorningGold.cardSurface.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(MorningGold.gold.opacity(0.18), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ message: AdvisorMessage) -> some View {
        if message.isUser {
            HStack {
                Spacer(minLength: 42)
                VStack(alignment: .trailing, spacing: 8) {
                    if let filename = message.imageFilename, let uiImage = store.loadImage(filename: filename) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 200, maxHeight: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(MorningGold.gold.opacity(0.35), lineWidth: 0.8)
                            )
                    }
                    if !message.text.isEmpty {
                        Text(message.text)
                            .font(.system(size: 15))
                            .foregroundStyle(MorningGold.warmWhite)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                LinearGradient(
                                    colors: [MorningGold.bronze.opacity(0.9), MorningGold.amber.opacity(0.45)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(MorningGold.gold.opacity(0.32), lineWidth: 0.8)
                            )
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("AI 军师")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MorningGold.gold)
                    if let provider = message.provider, !provider.isEmpty {
                        Text(provider.uppercased())
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(MorningGold.mutedText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                    }
                }

                if let eval = message.evaluation {
                    evaluationCard(eval)
                }

                Text(message.text)
                    .font(.system(size: 15))
                    .foregroundStyle(MorningGold.warmWhite.opacity(0.94))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                if let nextStep = message.nextStep, !nextStep.isEmpty, store.activeMission != nil {
                    Button {
                        store.updateFirstStep(nextStep)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12))
                            Text("采纳为今天第一步：\(nextStep)")
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(MorningGold.gold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(MorningGold.gold.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(MorningGold.gold.opacity(0.32), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MorningGold.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.9)
            )
        }
    }

    private func evaluationCard(_ eval: AdvisorEvaluationResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                verdictBadge(eval.verdict, labelOverride: eval.verdictLabel)
                Spacer()
                Text(eval.suggestedTitle)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(MorningGold.warmWhite)
                    .lineLimit(1)
            }

            Text(eval.summary)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MorningGold.warmWhite)

            Divider().overlay(MorningGold.gold.opacity(0.18))

            evalField(title: "最大硬伤", content: eval.fatalFlaw, accent: MorningGold.verdictDrop)
            evalField(title: "怎么改更靠谱", content: eval.howToFix, accent: MorningGold.gold)
            evalField(title: "今天第一步", content: eval.firstStep, accent: MorningGold.verdictGo)

            Button {
                viewModel.requestLockMission(eval)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text("锁定为当前唯一主线")
                        .font(.system(size: 13, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(MorningGold.goldButtonGradient)
                .foregroundStyle(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(12)
        .background(MorningGold.cardElevated)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(MorningGold.goldStrokeGradient, lineWidth: 1)
        )
    }

    private func evalField(title: String, content: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(accent)
            Text(content)
                .font(.system(size: 13))
                .foregroundStyle(MorningGold.warmWhite.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func verdictBadge(_ verdict: AdvisorVerdict, labelOverride: String? = nil) -> some View {
        let color = MorningGold.verdictColor(verdict)
        return Text(labelOverride ?? verdict.label)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(color.opacity(0.16))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(color.opacity(0.4), lineWidth: 0.8))
    }

    private var thinkingBubble: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(MorningGold.gold)
                .scaleEffect(0.85)
            Text("军师正在拆解...")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MorningGold.gold)
            Spacer()
        }
        .padding(14)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.8)
        )
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(MorningGold.verdictDrop)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(MorningGold.warmWhite)
                .lineLimit(3)
            Spacer()
            Button {
                viewModel.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MorningGold.mutedText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MorningGold.verdictDrop.opacity(0.16))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(MorningGold.verdictDrop.opacity(0.35), lineWidth: 0.8)
        )
    }

    // MARK: - Bottom All-in-One Input Bar

    private var bottomInputBar: some View {
        VStack(spacing: 8) {
            // Mode Switcher Capsule + Live Recording Indicator
            HStack(spacing: 8) {
                if store.activeMission != nil {
                    modePill(.coach)
                    modePill(.evaluate)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 11))
                        Text("新想法泼冷水模式")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(MorningGold.gold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(MorningGold.gold.opacity(0.14))
                    .clipShape(Capsule())
                }

                Spacer()

                if recorder.isRecording {
                    recordingStatusPill
                } else if viewModel.isTranscribing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .tint(MorningGold.gold)
                            .scaleEffect(0.75)
                        Text("语音转写中...")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(MorningGold.gold)
                    }
                }
            }
            .padding(.horizontal, 16)

            // Selected Image Preview Chip
            if let data = viewModel.selectedImageData, let uiImage = UIImage(data: data) {
                HStack(spacing: 10) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("已附带图片，发送后随文字一起提交")
                        .font(.system(size: 12))
                        .foregroundStyle(MorningGold.mutedText)
                    Spacer()
                    Button {
                        viewModel.selectedImageData = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(MorningGold.mutedText)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(MorningGold.cardElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            }

            // Input Row: Photo + TextField + Large Gold Mic + Send
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(MorningGold.gold)
                        .frame(width: 40, height: 42)
                        .background(MorningGold.inputSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(MorningGold.gold.opacity(0.24), lineWidth: 0.8)
                        )
                }

                TextField(
                    "",
                    text: $viewModel.inputText,
                    prompt: Text(store.activeMission == nil ? "说说你的新想法..." : "聊聊卡点，或切换评估新想法...")
                        .foregroundStyle(MorningGold.dimText),
                    axis: .vertical
                )
                .lineLimit(1...4)
                .font(.system(size: 15))
                .foregroundStyle(MorningGold.warmWhite)
                .focused($isInputFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(MorningGold.inputSurface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(MorningGold.gold.opacity(0.25), lineWidth: 0.8)
                )

                // Large Morning-Gold Foreground Mic Button
                Button {
                    Task {
                        await viewModel.toggleRecording()
                    }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(
                                recorder.isRecording
                                    ? LinearGradient(colors: [MorningGold.verdictDrop, MorningGold.amber], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    : MorningGold.goldButtonGradient
                            )
                            .frame(width: 46, height: 42)
                            .shadow(color: (recorder.isRecording ? MorningGold.verdictDrop : MorningGold.gold).opacity(0.4), radius: 6)

                        Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(recorder.isRecording ? Color.white : Color.black)
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isTranscribing)
                .accessibilityLabel(recorder.isRecording ? "停止录音" : "开始语音输入")

                // Send Button
                Button {
                    isInputFocused = false
                    Task {
                        await viewModel.sendCurrentInput()
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(viewModel.canSend ? MorningGold.gold : MorningGold.bronze)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canSend)
                .accessibilityLabel("发送")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .padding(.top, 8)
        .background(
            MorningGold.bgBottom.opacity(0.96)
                .overlay(
                    Rectangle()
                        .fill(MorningGold.gold.opacity(0.16))
                        .frame(height: 0.6),
                    alignment: .top
                )
        )
    }

    private func modePill(_ mode: AdvisorMode) -> some View {
        let selected = viewModel.selectedMode == mode
        return Button {
            viewModel.selectedMode = mode
        } label: {
            Text(mode.label)
                .font(.system(size: 11, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? Color.black : MorningGold.mutedText)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(selected ? MorningGold.gold : MorningGold.cardSurface)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(selected ? Color.clear : MorningGold.gold.opacity(0.2), lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private var recordingStatusPill: some View {
        HStack(spacing: 6) {
            // 4 live waveform bars driven by recorder.audioLevel
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { idx in
                    let factor = CGFloat(max(0.2, min(1.0, Double(recorder.audioLevel) * (idx % 2 == 0 ? 1.0 : 0.72))))
                    Capsule()
                        .fill(MorningGold.gold)
                        .frame(width: 2.5, height: 4 + 12 * factor)
                        .animation(.easeOut(duration: 0.08), value: recorder.audioLevel)
                }
            }
            Text(String(format: "%02d:%02d", Int(recorder.elapsedSeconds) / 60, Int(recorder.elapsedSeconds) % 60))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(MorningGold.verdictDrop)

            Button {
                viewModel.cancelRecording()
            } label: {
                Text("取消")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MorningGold.mutedText)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(MorningGold.verdictDrop.opacity(0.16))
        .clipShape(Capsule())
    }

    // MARK: - Finish / Abandon Sheet

    private var finishMissionSheet: some View {
        NavigationStack {
            ZStack {
                MorningGold.backgroundGradient.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 16) {
                    Text(finishTargetStatus == .completed ? "干完了，写一句收官复盘（可选）" : "放弃这条主线，记下踩坑复盘（可选）")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MorningGold.warmWhite)

                    TextEditor(text: $finishReviewNote)
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(MorningGold.warmWhite)
                        .padding(10)
                        .frame(height: 120)
                        .background(MorningGold.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(MorningGold.gold.opacity(0.28), lineWidth: 0.8)
                        )

                    Button {
                        if finishTargetStatus == .completed {
                            viewModel.completeActiveMission(note: finishReviewNote)
                        } else {
                            viewModel.abandonActiveMission(note: finishReviewNote)
                        }
                        showFinishSheet = false
                    } label: {
                        Text(finishTargetStatus == .completed ? "确认干完，归入战绩" : "确认放弃并归档")
                            .font(.system(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(finishTargetStatus == .completed ? AnyShapeStyle(MorningGold.goldButtonGradient) : AnyShapeStyle(MorningGold.verdictDrop))
                            .foregroundStyle(finishTargetStatus == .completed ? Color.black : Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle(finishTargetStatus == .completed ? "完成主线" : "放弃 / 复盘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showFinishSheet = false }
                        .foregroundStyle(MorningGold.mutedText)
                }
            }
        }
    }
}
