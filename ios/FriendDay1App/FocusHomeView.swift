import FriendDay1Shared
import PhotosUI
import SwiftUI
import UIKit

struct FocusHomeView: View {
    @ObservedObject var viewModel: FocusViewModel
    @ObservedObject private var store: MissionStore
    @ObservedObject private var recorder: ForegroundVoiceRecorder
    @ObservedObject private var profile: AdvisorProfileStore
    @ObservedObject private var nudgeScheduler: HourlyNudgeScheduler

    @Environment(\.colorScheme) private var systemColorScheme
    @AppStorage("themeMode") private var themeModeRaw: String = Day1ThemeMode.system.rawValue

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isMissionBarCollapsed: Bool = false
    @State private var showMissionDrawer = false
    @State private var showAdvisorProfile = false
    @State private var showSettings = false
    @State private var showHistory = false
    @State private var showWorkbench = false
    @State private var selectableTextItem: SelectableTextItem?
    @State private var showFinishSheet = false
    @State private var finishIsAbandon = false
    @State private var reviewNote = ""
    @State private var showEditStepAlert = false
    @State private var editingStepText = ""
    @FocusState private var inputFocused: Bool

    init(viewModel: FocusViewModel) {
        self.viewModel = viewModel
        self._store = ObservedObject(wrappedValue: viewModel.store)
        self._recorder = ObservedObject(wrappedValue: viewModel.recorder)
        self._profile = ObservedObject(wrappedValue: viewModel.profile)
        self._nudgeScheduler = ObservedObject(wrappedValue: viewModel.nudgeScheduler)
    }

    private var isEffectiveDark: Bool {
        let mode = Day1ThemeMode(rawValue: themeModeRaw) ?? .system
        switch mode {
        case .dark: return true
        case .light: return false
        case .system: return systemColorScheme == .dark
        }
    }

    var body: some View {
        ZStack {
            MorningGold.backgroundGradient.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if let mission = store.activeMission {
                    pinnedMissionStrip(mission)
                        .padding(.top, 4)
                        .padding(.bottom, 6)
                }

                chatStream

                if let err = viewModel.errorMessage {
                    errorBanner(err)
                }

                bottomInputArea
            }
        }
        .sheet(isPresented: $showAdvisorProfile) {
            AdvisorProfileSheet(profile: profile) {
                viewModel.scheduleHourlyNudgesInBackground()
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(
                profile: profile,
                nudgeScheduler: nudgeScheduler,
                activeMission: store.activeMission
            ) {
                viewModel.scheduleHourlyNudgesInBackground()
            }
        }
        .sheet(isPresented: $showHistory) {
            HistorySheet(missions: store.historyMissions)
        }
        .sheet(isPresented: $showWorkbench) {
            WorkbenchDrawerSheet(
                store: store,
                onEditStep: {
                    if let m = store.activeMission {
                        editingStepText = m.firstStep
                        showEditStepAlert = true
                    }
                },
                onCompleteMission: {
                    finishIsAbandon = false
                    reviewNote = ""
                    showFinishSheet = true
                },
                onAbandonMission: {
                    finishIsAbandon = true
                    reviewNote = ""
                    showFinishSheet = true
                },
                onOpenHistory: {
                    showHistory = true
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $selectableTextItem) { item in
            SelectableTextSheet(text: item.text)
        }
        .sheet(isPresented: $showMissionDrawer) {
            if let mission = store.activeMission {
                MissionDrawerSheet(
                    mission: mission,
                    advisorName: profile.displayName,
                    onToggleStep: { store.toggleFirstStepDone() },
                    onEditStep: {
                        showMissionDrawer = false
                        editingStepText = mission.firstStep
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showEditStepAlert = true
                        }
                    },
                    onComplete: {
                        showMissionDrawer = false
                        finishIsAbandon = false
                        reviewNote = ""
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showFinishSheet = true
                        }
                    },
                    onAbandon: {
                        showMissionDrawer = false
                        finishIsAbandon = true
                        reviewNote = ""
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showFinishSheet = true
                        }
                    }
                )
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showFinishSheet) {
            finishMissionSheet
        }
        .alert("修改今天第一步", isPresented: $showEditStepAlert) {
            TextField("具体可执行的一小步", text: $editingStepText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                viewModel.updateFirstStep(editingStepText)
            }
        }
        .alert("切换当前唯一主线？", isPresented: $viewModel.showReplaceMissionConfirm) {
            Button("取消", role: .cancel) {
                viewModel.pendingLockMission = nil
            }
            Button("归档旧主线并切换", role: .destructive) {
                viewModel.confirmReplaceMission()
            }
        } message: {
            Text("一次只盯一件事。切换会把当前主线归档到历史战绩，确定吗？")
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    viewModel.selectedImageData = data
                }
                selectedPhotoItem = nil
            }
        }
    }

    // MARK: - Top Bar (Floating Centered Advisor Avatar + Subtle Theme Toggle)

    private var topBar: some View {
        ZStack {
            // Left & Right controls
            HStack {
                Button {
                    showWorkbench = true
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(MorningGold.mutedText)
                        .frame(width: 34, height: 34)
                        .background(MorningGold.topIconBg)
                        .clipShape(Circle())
                }
                .accessibilityLabel("工作台")

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            themeModeRaw = isEffectiveDark
                                ? Day1ThemeMode.light.rawValue
                                : Day1ThemeMode.dark.rawValue
                        }
                    } label: {
                        Image(systemName: isEffectiveDark ? "sun.max" : "moon")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MorningGold.mutedText)
                            .frame(width: 34, height: 34)
                            .background(MorningGold.topIconBg)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("切换深浅色")

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(MorningGold.mutedText)
                            .frame(width: 34, height: 34)
                            .background(MorningGold.topIconBg)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("设置")
                }
            }

            // Centered Floating Circular Advisor Avatar + Subtle Subtitle
            Button {
                showAdvisorProfile = true
            } label: {
                VStack(spacing: 4) {
                    Group {
                        if let img = profile.avatarImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image("BrandLogo")
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(MorningGold.gold.opacity(0.68), lineWidth: 1.5)
                    )
                    .shadow(color: Color.black.opacity(isEffectiveDark ? 0.45 : 0.14), radius: 7, y: 3)

                    Text(topSubtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MorningGold.mutedText)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("军师改名与换头像")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    private var topSubtitle: String {
        if let active = store.activeMission {
            return "\(profile.displayName) · 正在盯：\(active.shortTitle)"
        }
        return "\(profile.displayName) · 认死理"
    }

    // MARK: - Pinned Mission Strip (Left-Collapsible + Tap Drawer)

    @ViewBuilder
    private func pinnedMissionStrip(_ mission: FocusMission) -> some View {
        if isMissionBarCollapsed {
            HStack {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        isMissionBarCollapsed = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(MorningGold.gold)
                            .frame(width: 6, height: 6)
                        Text("主线")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MorningGold.warmWhite)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MorningGold.mutedText)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .padding(.vertical, 7)
                    .background(MorningGold.cardSurface)
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 16,
                            topTrailingRadius: 16
                        )
                    )
                    .overlay(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 16,
                            topTrailingRadius: 16
                        )
                        .stroke(MorningGold.hairline, lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(isEffectiveDark ? 0.25 : 0.06), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .gesture(
                    DragGesture(minimumDistance: 16)
                        .onEnded { val in
                            if val.translation.width > 24 {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                    isMissionBarCollapsed = false
                                }
                            }
                        }
                )

                Spacer()
            }
            .transition(.move(edge: .leading).combined(with: .opacity))
        } else {
            HStack(spacing: 10) {
                // Tap body to open MissionDrawerSheet
                Button {
                    showMissionDrawer = true
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(MorningGold.gold)
                            .frame(width: 7, height: 7)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("唯一主线")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(MorningGold.gold)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(MorningGold.recommendBg)
                                    .clipShape(Capsule())

                                Text(mission.title)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(MorningGold.warmWhite)
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }

                            Text("下一步：\(mission.firstStep)")
                                .font(.system(size: 11.5))
                                .textSelection(.enabled)
                                .foregroundStyle(mission.firstStepDone ? MorningGold.dimText : MorningGold.mutedText)
                                .strikethrough(mission.firstStepDone)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Quick complete first step circle
                Button {
                    store.toggleFirstStepDone()
                } label: {
                    Image(systemName: mission.firstStepDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19))
                        .foregroundStyle(mission.firstStepDone ? MorningGold.verdictGo : MorningGold.gold.opacity(0.75))
                }
                .buttonStyle(.plain)

                // Subtle collapse-to-left button
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        isMissionBarCollapsed = true
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MorningGold.dimText)
                        .frame(width: 22, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("向左收起主线条")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(MorningGold.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(MorningGold.gold.opacity(isEffectiveDark ? 0.28 : 0.22), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(isEffectiveDark ? 0.28 : 0.05), radius: 8, y: 3)
            .padding(.horizontal, 16)
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { val in
                        if val.translation.width < -36 {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                isMissionBarCollapsed = true
                            }
                        }
                    }
            )
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    // MARK: - 100% Pure Chat Stream + Compact Capsule Option Card

    private var chatStream: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if store.displayedMessages.isEmpty {
                        welcomeConversation
                    } else {
                        let messages = store.displayedMessages
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, msg in
                            let isLatestAssistant = !msg.isUser && index == messages.count - 1
                            messageBlock(msg, isLatestAssistant: isLatestAssistant)
                                .id(msg.id)
                        }
                    }

                    if viewModel.isSending || viewModel.liveStatusText != nil {
                        thinkingRow
                            .id("thinking-indicator")
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }

                    Color.clear
                        .frame(height: 8)
                        .id("chat-bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.displayedMessages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: viewModel.isSending) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: viewModel.liveStatusText) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
        }
    }

    private var welcomeConversation: some View {
        VStack(alignment: .leading, spacing: 14) {
            advisorHeaderLabel

            advisorBubbleText("嗨，过来啦～今天想聊点什么？随便说说就行，我在这儿。")
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private func messageBlock(_ msg: AdvisorMessage, isLatestAssistant: Bool) -> some View {
        if msg.isUser {
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 6) {
                    if let filename = msg.imageFilename, let uiImage = store.loadImage(filename: filename) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 200, maxHeight: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    if !msg.text.isEmpty {
                        Text(msg.text)
                            .font(.system(size: 15.5))
                            .foregroundStyle(MorningGold.warmWhite)
                            .lineSpacing(4)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 10)
                            .background(MorningGold.userBubble)
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 18,
                                    bottomLeadingRadius: 18,
                                    bottomTrailingRadius: 6,
                                    topTrailingRadius: 18
                                )
                            )
                            .shadow(color: Color.black.opacity(isEffectiveDark ? 0.30 : 0.08), radius: 6, x: 0, y: 2)
                            .contextMenu { bubbleMenu(msg.text) }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                advisorHeaderLabel

                advisorBubbleText(msg.text)

                if let sources = msg.searchSources, !sources.isEmpty {
                    SearchSourcesFooter(sources: sources)
                }

                // Compact Interactive Capsule Option Card ONLY under the latest advisor message
                // 0.4.3：只有真的有选项 / 主线建议 / 新第一步建议时才出卡片，否则只显示干净气泡。
                if isLatestAssistant && !viewModel.isSending && msg.isNudge != true {
                    let options = msg.quickOptions ?? []
                    let sm = store.activeMission == nil ? msg.suggestedMission : nil
                    let stepCandidate = store.activeMission != nil ? msg.suggestedFirstStep : nil
                    let step: String? = {
                        guard let s = stepCandidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !s.isEmpty, s != store.activeMission?.firstStep else { return nil }
                        return s
                    }()
                    let prompt = (msg.cardPrompt?.isEmpty == false) ? msg.cardPrompt! : "要不要定一下？"

                    if !options.isEmpty || sm != nil || step != nil {
                        compactOptionCard(
                            prompt: prompt,
                            options: options,
                            suggestedMission: sm,
                            suggestedFirstStep: step
                        )
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func advisorBubbleText(_ text: String) -> some View {
        HStack {
            Text(text)
                .font(.system(size: 15.5))
                .foregroundStyle(MorningGold.warmWhite)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(MorningGold.advisorBubble)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 6,
                        bottomLeadingRadius: 18,
                        bottomTrailingRadius: 18,
                        topTrailingRadius: 18
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 6,
                        bottomLeadingRadius: 18,
                        bottomTrailingRadius: 18,
                        topTrailingRadius: 18
                    )
                    .stroke(MorningGold.advisorBubbleBorder, lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(isEffectiveDark ? 0.30 : 0.08), radius: 6, x: 0, y: 2)
                .contextMenu { bubbleMenu(text) }
            Spacer(minLength: 40)
        }
    }

    @ViewBuilder
    private func bubbleMenu(_ text: String) -> some View {
        Button {
            UIPasteboard.general.string = text
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Label("复制", systemImage: "doc.on.doc")
        }
        Button {
            selectableTextItem = SelectableTextItem(text: text)
        } label: {
            Label("选择文本", systemImage: "text.cursor")
        }
    }

    private var advisorHeaderLabel: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(MorningGold.gold)
                .frame(width: 6, height: 6)
            Text(profile.displayName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MorningGold.gold)
        }
    }

    private func compactOptionCard(
        prompt: String,
        options: [QuickOptionItem],
        suggestedMission: SuggestedMissionItem?,
        suggestedFirstStep: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(MorningGold.warmWhite)

            Day1FlowLayout(spacing: 8) {
                ForEach(Array(options.prefix(3).enumerated()), id: \.element.id) { idx, option in
                    let isPrimary = (idx == 0)
                    Button {
                        inputFocused = false
                        Task { await viewModel.sendQuickOption(option) }
                    } label: {
                        Text(option.label)
                            .font(.system(size: 13.5, weight: isPrimary ? .semibold : .medium))
                            .foregroundStyle(isPrimary ? MorningGold.recommendText : MorningGold.warmWhite)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(isPrimary ? MorningGold.recommendBg : MorningGold.cardElevated)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isPrimary ? MorningGold.recommendBorder : Color.clear,
                                        lineWidth: 0.9
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }

                // Fixed gentle fallback pill
                Button {
                    inputFocused = false
                    Task { await viewModel.sendFallbackDigestOption() }
                } label: {
                    Text("我暂时还没新想法")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(MorningGold.mutedText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(MorningGold.cardElevated.opacity(0.85))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if let sm = suggestedMission {
                Button {
                    viewModel.requestLockMission(sm)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11))
                        Text("锁定为唯一主线：\(sm.title)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(MorningGold.goldButtonGradient)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else if let step = suggestedFirstStep,
                      !step.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      step != store.activeMission?.firstStep {
                Button {
                    viewModel.updateFirstStep(step)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 12))
                        Text("设为今天第一步：\(step)")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(MorningGold.gold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(MorningGold.recommendBg.opacity(0.7))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(MorningGold.recommendBorder, lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
            }

            Text("点选即回复，进入下一轮")
                .font(.system(size: 11))
                .foregroundStyle(MorningGold.dimText)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(MorningGold.hairline, lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(isEffectiveDark ? 0.25 : 0.06), radius: 12, y: 4)
    }

    private var thinkingRow: some View {
        LiveWorkingIndicator(text: viewModel.liveStatusText ?? "\(profile.displayName)正在想…")
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(MorningGold.verdictDrop)
                .font(.system(size: 13))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(MorningGold.warmWhite)
                .lineLimit(2)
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
        .background(MorningGold.cardSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(MorningGold.verdictDrop.opacity(0.4), lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    // MARK: - Bottom Minimal Input Area

    private var bottomInputArea: some View {
        VStack(spacing: 8) {
            if let data = viewModel.selectedImageData, let img = UIImage(data: data) {
                HStack(spacing: 8) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 50, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("已附带图片，发送后一起给\(profile.displayName)看")
                        .font(.system(size: 12))
                        .foregroundStyle(MorningGold.mutedText)
                    Spacer()
                    Button {
                        viewModel.selectedImageData = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(MorningGold.mutedText)
                    }
                }
                .padding(.horizontal, 14)
            }

            if recorder.isRecording || viewModel.isTranscribing {
                HStack(spacing: 10) {
                    Circle()
                        .fill(viewModel.isTranscribing ? MorningGold.gold : MorningGold.verdictDrop)
                        .frame(width: 8, height: 8)
                    Text(
                        viewModel.isTranscribing
                            ? "正在转文字…"
                            : "录音中 \(String(format: "%.1fs", recorder.elapsedSeconds)) · 再点麦克风停止"
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(MorningGold.warmWhite)
                    Spacer()
                    if recorder.isRecording {
                        Button("取消") {
                            viewModel.cancelRecording()
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(MorningGold.mutedText)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(MorningGold.cardSurface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(MorningGold.hairline, lineWidth: 0.8))
                .padding(.horizontal, 14)
            }

            HStack(alignment: .center, spacing: 10) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Image(systemName: "photo")
                        .font(.system(size: 19))
                        .foregroundStyle(MorningGold.mutedText)
                        .frame(width: 34, height: 34)
                }
                .disabled(viewModel.isSending || recorder.isRecording)

                TextField("直接聊，或点上面卡片…", text: $viewModel.inputText, axis: .vertical)
                    .focused($inputFocused)
                    .lineLimit(1...4)
                    .font(.system(size: 15))
                    .foregroundStyle(MorningGold.warmWhite)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(MorningGold.inputSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(MorningGold.hairline, lineWidth: 0.9)
                    )

                Button {
                    inputFocused = false
                    Task { await viewModel.toggleRecording() }
                } label: {
                    Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 40, height: 40)
                        .background(
                            recorder.isRecording
                                ? AnyShapeStyle(MorningGold.verdictDrop)
                                : AnyShapeStyle(MorningGold.goldButtonGradient)
                        )
                        .clipShape(Circle())
                        .shadow(color: MorningGold.gold.opacity(0.3), radius: 6, y: 2)
                }
                .disabled(viewModel.isSending || viewModel.isTranscribing)

                Button {
                    inputFocused = false
                    Task { await viewModel.sendCurrentInput() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(viewModel.canSend ? Color.white : MorningGold.dimText)
                        .frame(width: 34, height: 34)
                        .background(
                            viewModel.canSend
                                ? AnyShapeStyle(MorningGold.goldButtonGradient)
                                : AnyShapeStyle(MorningGold.cardElevated)
                        )
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(
                                viewModel.canSend ? Color.clear : MorningGold.hairline,
                                lineWidth: 0.8
                            )
                        )
                }
                .disabled(!viewModel.canSend)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .background(MorningGold.bgBottom.opacity(0.96))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(MorningGold.hairline)
                .frame(height: 0.6)
        }
    }

    // MARK: - Finish / Review Sheet

    private var finishMissionSheet: some View {
        NavigationStack {
            ZStack {
                MorningGold.backgroundGradient.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 14) {
                    Text(finishIsAbandon ? "为什么打算换主线？留一句复盘避免下次踩同一个坑：" : "干完了！留一句战绩复盘，归档后就可以开下一件：")
                        .font(.system(size: 14))
                        .foregroundStyle(MorningGold.mutedText)

                    TextField("一句话复盘（可选）", text: $reviewNote, axis: .vertical)
                        .lineLimit(3...6)
                        .padding(12)
                        .background(MorningGold.cardSurface)
                        .foregroundStyle(MorningGold.warmWhite)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(MorningGold.hairline, lineWidth: 0.8)
                        )

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle(finishIsAbandon ? "复盘并换主线" : "干完了，收口归档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showFinishSheet = false }
                        .foregroundStyle(MorningGold.mutedText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(finishIsAbandon ? "确认归档" : "确认干完") {
                        if finishIsAbandon {
                            viewModel.abandonActiveMission(note: reviewNote)
                        } else {
                            viewModel.completeActiveMission(note: reviewNote)
                        }
                        showFinishSheet = false
                    }
                    .foregroundStyle(finishIsAbandon ? MorningGold.verdictDrop : MorningGold.verdictGo)
                    .fontWeight(.bold)
                }
            }
        }
    }
}

// MARK: - Mission Drawer Sheet (Matches v041_02_drawer_and_nudge.png)

private struct MissionDrawerSheet: View {
    let mission: FocusMission
    let advisorName: String
    let onToggleStep: () -> Void
    let onEditStep: () -> Void
    let onComplete: () -> Void
    let onAbandon: () -> Void

    var body: some View {
        ZStack {
            MorningGold.backgroundGradient.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(MorningGold.gold)
                        .frame(width: 7, height: 7)
                    Text("唯一主线")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MorningGold.gold)
                }

                Text(mission.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(MorningGold.warmWhite)
                    .textSelection(.enabled)

                Divider()
                    .overlay(MorningGold.hairline)

                VStack(alignment: .leading, spacing: 8) {
                    Text("今天第一步")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MorningGold.mutedText)

                    HStack(spacing: 12) {
                        Button(action: onToggleStep) {
                            Image(systemName: mission.firstStepDone ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22))
                                .foregroundStyle(mission.firstStepDone ? MorningGold.verdictGo : MorningGold.gold)
                        }
                        .buttonStyle(.plain)

                        Text(mission.firstStep)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(mission.firstStepDone ? MorningGold.dimText : MorningGold.warmWhite)
                            .strikethrough(mission.firstStepDone)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Button(action: onEditStep) {
                            Image(systemName: "pencil")
                                .font(.system(size: 14))
                                .foregroundStyle(MorningGold.mutedText)
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .background(MorningGold.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(MorningGold.hairline, lineWidth: 0.8)
                    )
                }

                HStack(spacing: 12) {
                    Button(action: onComplete) {
                        Text("干完了，开下一件")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(MorningGold.goldButtonGradient)
                            .clipShape(Capsule())
                            .shadow(color: MorningGold.gold.opacity(0.28), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)

                    Button(action: onAbandon) {
                        Text("复盘 / 换主线")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(MorningGold.mutedText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.plain)
                }

                Text("\(advisorName)会死盯这条主线，直到你干完或正式复盘切换")
                    .font(.system(size: 12))
                    .foregroundStyle(MorningGold.dimText)
                    .frame(maxWidth: .infinity, alignment: .center)

                Spacer(minLength: 0)
            }
            .padding(22)
        }
    }
}

// MARK: - Adaptive Capsule Flow Layout (iOS 16+ Layout Protocol)

private struct Day1FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            totalWidth = max(totalWidth, currentX - spacing)
        }
        return CGSize(width: min(totalWidth, maxWidth), height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Long-press "选择文本": free drag-select & copy any substring
struct SelectableTextItem: Identifiable {
    let id = UUID()
    let text: String
}

struct SelectableTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .padding(.horizontal, 12)
                .background(MorningGold.cardSurface)
                .navigationTitle("选择文本")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            UIPasteboard.general.string = text
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            Label("复制全部", systemImage: "doc.on.doc")
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}

struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.backgroundColor = .clear
        tv.font = .systemFont(ofSize: 17)
        tv.textColor = .label
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 4, bottom: 12, right: 4)
        tv.dataDetectorTypes = []
        tv.text = text
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text { uiView.text = text }
    }
}


// MARK: - v0.5.1 Live working indicator (Grok-Bot-style pulsing icon + live step text)

private struct LiveWorkingIndicator: View {
    let text: String
    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(MorningGold.gold.opacity(0.22))
                    .frame(width: 22, height: 22)
                    .scaleEffect(pulsing ? 1.25 : 0.8)
                    .opacity(pulsing ? 0.15 : 0.9)
                Image(systemName: iconName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MorningGold.gold)
                    .symbolEffectPulse()
            }
            .frame(width: 24, height: 24)

            Text(text)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(MorningGold.mutedText)
                .lineLimit(2)
                .contentTransition(.opacity)
                .id(text)
                .transition(.opacity)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .animation(.easeInOut(duration: 0.25), value: text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }

    private var iconName: String {
        if text.contains("搜索") || text.contains("查到") { return "globe.asia.australia.fill" }
        if text.contains("记忆") { return "brain.head.profile" }
        if text.contains("连接") { return "ellipsis" }
        return "sparkles"
    }
}

private extension View {
    @ViewBuilder
    func symbolEffectPulse() -> some View {
        if #available(iOS 18.0, *) {
            self.symbolEffect(.pulse, options: .repeating)
        } else {
            self
        }
    }
}

// MARK: - v0.5.1 Collapsible web sources footer

private struct SearchSourcesFooter: View {
    let sources: [SearchSource]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 11, weight: .semibold))
                    Text("已联网检索 \(sources.count) 条来源")
                        .font(.system(size: 12.5, weight: .medium))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(MorningGold.gold)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(MorningGold.gold.opacity(0.10)))
                .overlay(Capsule().stroke(MorningGold.gold.opacity(0.28), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                sourceRow(index: index, source: source)
                            }
                        } else {
                            sourceRow(index: index, source: source)
                        }
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(MorningGold.advisorBubble)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MorningGold.advisorBubbleBorder, lineWidth: 0.8))
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.leading, 2)
    }

    private func sourceRow(index: Int, source: SearchSource) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(index + 1).")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MorningGold.mutedText)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.title)
                    .font(.system(size: 13))
                    .foregroundStyle(MorningGold.warmWhite)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !source.host.isEmpty {
                    Text(source.host)
                        .font(.system(size: 11))
                        .foregroundStyle(MorningGold.mutedText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "arrow.up.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(MorningGold.mutedText)
        }
    }
}
