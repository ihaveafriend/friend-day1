import FriendDay1Shared
import SwiftUI

enum WorkbenchTab: String, CaseIterable, Identifiable {
    case missionAndTasks = "主线与小事"
    case memories = "长期记忆"
    case library = "实战库与情报"

    var id: String { rawValue }
}

private enum LibraryFilter: String, CaseIterable, Identifiable {
    case intel = "每小时情报"
    case money = "赚钱方向"
    case cases = "真实案例"
    case agent = "Agent 技巧"

    var id: String { rawValue }

    var knowledgeCategory: String? {
        switch self {
        case .intel: return nil
        case .money: return "money_directions"
        case .cases: return "cases_and_data"
        case .agent: return "agent_tips"
        }
    }
}

private struct IdentifiableImageURL: Identifiable {
    let id = UUID()
    let urlString: String
}

struct WorkbenchDrawerSheet: View {
    @ObservedObject var store: MissionStore
    let onEditStep: () -> Void
    let onCompleteMission: () -> Void
    let onAbandonMission: () -> Void
    let onOpenHistory: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: WorkbenchTab = .missionAndTasks

    // Small tasks state
    @State private var smallTasks: [SmallTaskItem] = []
    @State private var newSmallTaskTitle = ""
    @State private var isLoadingTasks = false

    // Memories state
    @State private var memories: [AgentMemoryItem] = []
    @State private var isLoadingMemories = false
    @State private var showAddMemorySheet = false
    @State private var newMemoryCategory = "profile"
    @State private var newMemoryFact = ""
    @State private var isRunningSlim = false
    @State private var slimCandidates: [AgentMemorySlimCandidate] = []
    @State private var showSlimReviewSheet = false
    @State private var slimCleanMessage: String?

    // Knowledge & Intel state
    @State private var libraryFilter: LibraryFilter = .intel
    @State private var intelItems: [IntelEntry] = []
    @State private var knowledgeItems: [KnowledgeArticle] = []
    @State private var isLoadingLibrary = false
    @State private var isScouting = false
    @State private var selectedArticle: KnowledgeArticle?

    @State private var errorToast: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("工作台分区", selection: $selectedTab) {
                    ForEach(WorkbenchTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                if let err = errorToast {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                        Text(err)
                            .font(.caption)
                            .lineLimit(2)
                        Spacer()
                        Button("关闭") { errorToast = nil }
                            .font(.caption2.bold())
                    }
                    .foregroundStyle(MorningGold.verdictDrop)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(MorningGold.verdictDrop.opacity(0.08))
                }

                Group {
                    switch selectedTab {
                    case .missionAndTasks:
                        missionAndTasksTab
                    case .memories:
                        memoriesTab
                    case .library:
                        libraryTab
                    }
                }
            }
            .background(MorningGold.bgTop.ignoresSafeArea())
            .navigationTitle("工作台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(MorningGold.gold)
                }
            }
            .task {
                await loadSmallTasks()
            }
            .onChange(of: selectedTab) { _, tab in
                Task {
                    switch tab {
                    case .missionAndTasks:
                        await loadSmallTasks()
                    case .memories:
                        await loadMemories()
                    case .library:
                        await loadLibrary()
                    }
                }
            }
            .sheet(isPresented: $showAddMemorySheet) {
                addMemorySheet
            }
            .sheet(isPresented: $showSlimReviewSheet) {
                MemorySlimReviewSheet(candidates: slimCandidates) { idsToDelete in
                    Task { await confirmSlimDelete(ids: idsToDelete) }
                }
            }
            .sheet(item: $selectedArticle) { article in
                KnowledgeDetailSheet(article: article)
            }
        }
    }

    // MARK: - Tab 1: 唯一主线 & 小事清空箱

    private var missionAndTasksTab: some View {
        List {
            Section {
                if let mission = store.activeMission {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("唯一主线", systemImage: "pin.fill")
                                .font(.caption.bold())
                                .foregroundStyle(MorningGold.gold)
                            Spacer()
                            Button("历史战绩 (\(store.historyMissions.count))") {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    onOpenHistory()
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(MorningGold.mutedText)
                        }

                        Text(mission.title)
                            .font(.headline)
                            .foregroundStyle(MorningGold.warmWhite)

                        Button {
                            store.toggleFirstStepDone()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: mission.firstStepDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(mission.firstStepDone ? MorningGold.verdictGo : MorningGold.gold)
                                Text(mission.firstStep)
                                    .font(.subheadline)
                                    .strikethrough(mission.firstStepDone)
                                    .foregroundStyle(mission.firstStepDone ? MorningGold.mutedText : MorningGold.warmWhite)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 10) {
                            Button("改第一步") {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { onEditStep() }
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(MorningGold.cardElevated)
                            .clipShape(Capsule())

                            Button("完成主线") {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { onCompleteMission() }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(MorningGold.gold)
                            .clipShape(Capsule())

                            Spacer()

                            Button("归档", role: .destructive) {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { onAbandonMission() }
                            }
                            .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("当前暂无唯一主线")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MorningGold.warmWhite)
                            Spacer()
                            if !store.historyMissions.isEmpty {
                                Button("历史战绩 (\(store.historyMissions.count))") {
                                    dismiss()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                        onOpenHistory()
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(MorningGold.gold)
                            }
                        }
                        Text("一次只盯一件能赚钱的大事。在聊天里跟教练聊透方向后，随时可一键锁定。")
                            .font(.caption)
                            .foregroundStyle(MorningGold.mutedText)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("专注唯一主线")
            }

            Section {
                HStack(spacing: 8) {
                    TextField("随手记一件小事（不打扰主线）…", text: $newSmallTaskTitle)
                        .font(.subheadline)
                        .submitLabel(.done)
                        .onSubmit {
                            Task { await addSmallTask() }
                        }
                    Button {
                        Task { await addSmallTask() }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(newSmallTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty ? MorningGold.dimText : MorningGold.gold)
                    }
                    .disabled(newSmallTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    .buttonStyle(.plain)
                }

                if isLoadingTasks && smallTasks.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if smallTasks.isEmpty {
                    Text("清空箱是空的，脑子很清爽。")
                        .font(.caption)
                        .foregroundStyle(MorningGold.mutedText)
                } else {
                    ForEach(smallTasks) { task in
                        HStack(spacing: 10) {
                            Button {
                                Task { await toggleSmallTask(task) }
                            } label: {
                                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(task.done ? MorningGold.verdictGo : MorningGold.mutedText)
                                    .font(.system(size: 18))
                            }
                            .buttonStyle(.plain)

                            Text(task.title)
                                .font(.subheadline)
                                .strikethrough(task.done)
                                .foregroundStyle(task.done ? MorningGold.mutedText : MorningGold.warmWhite)

                            Spacer()
                        }
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                Task { await removeSmallTask(task) }
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("小事清空箱")
                    Spacer()
                    if smallTasks.contains(where: { $0.done }) {
                        Button("清空已完成") {
                            Task { await clearDoneSmallTasks() }
                        }
                        .font(.caption)
                        .foregroundStyle(MorningGold.gold)
                        .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await loadSmallTasks() }
    }

    // MARK: - Tab 2: 长期记忆 & 一键记忆瘦身

    private var memoriesTab: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Button {
                        Task { await runMemorySlim() }
                    } label: {
                        HStack(spacing: 6) {
                            if isRunningSlim {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(isRunningSlim ? "正在体检…" : "一键记忆瘦身")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(MorningGold.goldButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunningSlim || memories.isEmpty)

                    Button {
                        newMemoryFact = ""
                        newMemoryCategory = "profile"
                        showAddMemorySheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                            Text("添加")
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(MorningGold.warmWhite)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(MorningGold.cardElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                if let msg = slimCleanMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(MorningGold.verdictGo)
                }
            }

            if isLoadingMemories && memories.isEmpty {
                Section {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } else if memories.isEmpty {
                Section {
                    Text("还没有长期记忆。聊起你的背景、项目、踩坑或偏好时，教练会自动沉淀，也可以手动添加。")
                        .font(.caption)
                        .foregroundStyle(MorningGold.mutedText)
                }
            } else {
                ForEach(memoryCategoryOrder, id: \.0) { catKey, catLabel in
                    let items = memories.filter { $0.category == catKey }
                    if !items.isEmpty {
                        Section(header: Text("\(catLabel) (\(items.count))")) {
                            ForEach(items) { mem in
                                Text(mem.fact)
                                    .font(.subheadline)
                                    .foregroundStyle(MorningGold.warmWhite)
                                    .swipeActions(edge: .trailing) {
                                        Button("删除", role: .destructive) {
                                            Task { await deleteSingleMemory(mem) }
                                        }
                                    }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await loadMemories() }
    }

    private var memoryCategoryOrder: [(String, String)] {
        [
            ("profile", "我的背景"),
            ("project", "当前项目"),
            ("pitfall", "踩过的坑"),
            ("rule", "规则偏好"),
        ]
    }

    private var addMemorySheet: some View {
        NavigationStack {
            Form {
                Picker("分类", selection: $newMemoryCategory) {
                    ForEach(memoryCategoryOrder, id: \.0) { key, label in
                        Text(label).tag(key)
                    }
                }
                TextField("输入一条长期记住的事实…", text: $newMemoryFact, axis: .vertical)
                    .lineLimit(3...6)
            }
            .navigationTitle("添加长期记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddMemorySheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await createMemory() }
                    }
                    .disabled(newMemoryFact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Tab 3: 实战库与情报

    private var libraryTab: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LibraryFilter.allCases) { f in
                        let active = libraryFilter == f
                        Button {
                            libraryFilter = f
                            Task { await loadLibrary() }
                        } label: {
                            Text(f.rawValue)
                                .font(.system(size: 13, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? .white : MorningGold.warmWhite)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(active ? MorningGold.gold : MorningGold.cardElevated)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }

            if libraryFilter == .intel {
                intelListView
            } else {
                knowledgeListView
            }
        }
    }

    private var intelListView: some View {
        List {
            Section {
                Button {
                    Task { await triggerScoutNow() }
                } label: {
                    HStack {
                        if isScouting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                        Text(isScouting ? "正在出去搜最新实战情报…" : "立即搜一条最新情报")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    .foregroundStyle(MorningGold.gold)
                }
                .disabled(isScouting)
            }

            if isLoadingLibrary && intelItems.isEmpty {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else if intelItems.isEmpty {
                Section {
                    Text("还没有整点情报。点上方按钮立即抓一条，或等待每小时自动巡逻。")
                        .font(.caption)
                        .foregroundStyle(MorningGold.mutedText)
                }
            } else {
                Section(header: Text("最近整点情报 (\(intelItems.count))")) {
                    ForEach(intelItems) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if !item.topic.isEmpty {
                                    Text(item.topic)
                                        .font(.caption2.bold())
                                        .foregroundStyle(MorningGold.recommendText)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(MorningGold.recommendBg)
                                        .clipShape(Capsule())
                                }
                                Spacer()
                                Text(item.createdAt)
                                    .font(.caption2)
                                    .foregroundStyle(MorningGold.dimText)
                            }
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(MorningGold.warmWhite)
                            Text(item.body)
                                .font(.footnote)
                                .foregroundStyle(MorningGold.mutedText)
                                .fixedSize(horizontal: false, vertical: true)
                            if let url = URL(string: item.sourceUrl), !item.sourceUrl.isEmpty {
                                Link(destination: url) {
                                    Label("查看原来源", systemImage: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundStyle(MorningGold.gold)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await loadLibrary() }
    }

    private var knowledgeListView: some View {
        List {
            if isLoadingLibrary && knowledgeItems.isEmpty {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else if knowledgeItems.isEmpty {
                Section {
                    Text("该分类下暂无条目。")
                        .font(.caption)
                        .foregroundStyle(MorningGold.mutedText)
                }
            } else {
                ForEach(knowledgeItems) { item in
                    Button {
                        selectedArticle = item
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if !item.subTopic.isEmpty {
                                    Text(item.subTopic)
                                        .font(.caption2.bold())
                                        .foregroundStyle(MorningGold.recommendText)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(MorningGold.recommendBg)
                                        .clipShape(Capsule())
                                }
                                if !item.images.isEmpty {
                                    Label("\(item.images.count) 图", systemImage: "photo")
                                        .font(.caption2)
                                        .foregroundStyle(MorningGold.mutedText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(MorningGold.dimText)
                            }

                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(MorningGold.warmWhite)
                                .multilineTextAlignment(.leading)

                            Text(item.summary)
                                .font(.caption)
                                .foregroundStyle(MorningGold.mutedText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await loadLibrary() }
    }

    // MARK: - API Actions

    private func loadSmallTasks() async {
        isLoadingTasks = true
        defer { isLoadingTasks = false }
        do {
            smallTasks = try await APIClient.shared.listSmallTasks()
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func addSmallTask() async {
        let trimmed = newSmallTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newSmallTaskTitle = ""
        do {
            let created = try await APIClient.shared.createSmallTask(title: trimmed)
            smallTasks.insert(created, at: 0)
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func toggleSmallTask(_ task: SmallTaskItem) async {
        do {
            let updated = try await APIClient.shared.updateSmallTask(id: task.id, done: !task.done)
            if let idx = smallTasks.firstIndex(where: { $0.id == task.id }) {
                smallTasks[idx] = updated
            }
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func removeSmallTask(_ task: SmallTaskItem) async {
        do {
            try await APIClient.shared.deleteSmallTask(id: task.id)
            smallTasks.removeAll { $0.id == task.id }
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func clearDoneSmallTasks() async {
        do {
            _ = try await APIClient.shared.clearDoneSmallTasks()
            smallTasks.removeAll { $0.done }
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func loadMemories() async {
        isLoadingMemories = true
        defer { isLoadingMemories = false }
        do {
            memories = try await APIClient.shared.listMemories()
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func createMemory() async {
        let fact = newMemoryFact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fact.isEmpty else { return }
        showAddMemorySheet = false
        do {
            let created = try await APIClient.shared.createMemory(category: newMemoryCategory, fact: fact)
            memories.insert(created, at: 0)
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func deleteSingleMemory(_ mem: AgentMemoryItem) async {
        do {
            try await APIClient.shared.deleteMemory(id: mem.id)
            memories.removeAll { $0.id == mem.id }
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func runMemorySlim() async {
        isRunningSlim = true
        slimCleanMessage = nil
        defer { isRunningSlim = false }
        do {
            let resp = try await APIClient.shared.slimMemories()
            if resp.candidates.isEmpty {
                slimCleanMessage = "已检查 \(resp.totalChecked) 条记忆，目前都很清爽，无需清理。"
            } else {
                slimCandidates = resp.candidates
                showSlimReviewSheet = true
            }
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func confirmSlimDelete(ids: [String]) async {
        guard !ids.isEmpty else { return }
        do {
            let deleted = try await APIClient.shared.batchDeleteMemories(ids: ids)
            memories.removeAll { ids.contains($0.id) }
            slimCleanMessage = "已按你的勾选清理了 \(deleted) 条过期/重复记忆。"
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func loadLibrary() async {
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        do {
            if libraryFilter == .intel {
                intelItems = try await APIClient.shared.listIntel()
            } else {
                knowledgeItems = try await APIClient.shared.listKnowledge(category: libraryFilter.knowledgeCategory)
            }
        } catch {
            errorToast = error.localizedDescription
        }
    }

    private func triggerScoutNow() async {
        isScouting = true
        defer { isScouting = false }
        do {
            let fresh = try await APIClient.shared.scoutIntel()
            intelItems.removeAll { $0.id == fresh.id }
            intelItems.insert(fresh, at: 0)
        } catch {
            errorToast = error.localizedDescription
        }
    }
}

// MARK: - Memory Slim Review Sheet (User Must Explicitly Check & Confirm)

private struct MemorySlimReviewSheet: View {
    let candidates: [AgentMemorySlimCandidate]
    let onConfirmDelete: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<String>

    init(candidates: [AgentMemorySlimCandidate], onConfirmDelete: @escaping ([String]) -> Void) {
        self.candidates = candidates
        self.onConfirmDelete = onConfirmDelete
        self._selectedIDs = State(initialValue: Set(candidates.map { $0.id }))
    }

    var body: some View {
        NavigationStack {
            List {
                Section(footer: Text("机器人不会擅自删除任何记忆，请勾选确认要清理的条目。")) {
                    ForEach(candidates) { item in
                        let checked = selectedIDs.contains(item.id)
                        Button {
                            if checked { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(checked ? MorningGold.verdictDrop : MorningGold.mutedText)
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.fact)
                                        .font(.subheadline)
                                        .foregroundStyle(MorningGold.warmWhite)
                                    Text("建议理由：\(item.reason)")
                                        .font(.caption)
                                        .foregroundStyle(MorningGold.mutedText)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("记忆瘦身清单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认清理 (\(selectedIDs.count))", role: .destructive) {
                        onConfirmDelete(Array(selectedIDs))
                        dismiss()
                    }
                    .disabled(selectedIDs.isEmpty)
                }
            }
        }
    }
}

// MARK: - Knowledge Article Detail Sheet (Lazy Remote AsyncImage Gallery + Full-Screen Zoom)

private struct KnowledgeDetailSheet: View {
    let article: KnowledgeArticle
    @Environment(\.dismiss) private var dismiss
    @State private var viewingImage: IdentifiableImageURL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !article.subTopic.isEmpty {
                        Text(article.subTopic)
                            .font(.caption.bold())
                            .foregroundStyle(MorningGold.recommendText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(MorningGold.recommendBg)
                            .clipShape(Capsule())
                    }

                    Text(article.title)
                        .font(.title3.bold())
                        .foregroundStyle(MorningGold.warmWhite)

                    Text(article.fullText)
                        .font(.system(size: 15.5))
                        .lineSpacing(6)
                        .foregroundStyle(MorningGold.warmWhite)
                        .textSelection(.enabled)

                    if !article.images.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("原图资料（点图放大，云端按需加载）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(MorningGold.mutedText)

                            LazyVStack(spacing: 12) {
                                ForEach(article.images, id: \.self) { urlStr in
                                    Button {
                                        viewingImage = IdentifiableImageURL(urlString: urlStr)
                                    } label: {
                                        AsyncImage(url: URL(string: urlStr)) { phase in
                                            switch phase {
                                            case .empty:
                                                RoundedRectangle(cornerRadius: 12)
                                                    .fill(MorningGold.cardElevated)
                                                    .frame(height: 180)
                                                    .overlay(ProgressView())
                                            case .success(let image):
                                                image
                                                    .resizable()
                                                    .scaledToFit()
                                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                            case .failure:
                                                RoundedRectangle(cornerRadius: 12)
                                                    .fill(MorningGold.cardElevated)
                                                    .frame(height: 90)
                                                    .overlay(
                                                        Label("图片加载失败", systemImage: "photo")
                                                            .font(.caption)
                                                            .foregroundStyle(MorningGold.mutedText)
                                                    )
                                            @unknown default:
                                                EmptyView()
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }

                    if let url = URL(string: article.sourceUrl), !article.sourceUrl.isEmpty {
                        Link(destination: url) {
                            Label("打开原帖链接", systemImage: "arrow.up.right.square")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(MorningGold.gold)
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(18)
            }
            .background(MorningGold.bgTop.ignoresSafeArea())
            .navigationTitle("实战详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(MorningGold.gold)
                }
            }
            .fullScreenCover(item: $viewingImage) { item in
                FullScreenImageViewer(urlString: item.urlString)
            }
        }
    }
}

private struct FullScreenImageViewer: View {
    let urlString: String
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                AsyncImage(url: URL(string: urlString)) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in scale = max(1.0, min(value, 4.0)) }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation { scale = scale > 1.2 ? 1.0 : 2.2 }
                            }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(20)
            }
        }
    }
}
