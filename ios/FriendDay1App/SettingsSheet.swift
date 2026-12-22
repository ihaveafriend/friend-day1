import FriendDay1Shared
import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var profile: AdvisorProfileStore
    @ObservedObject var nudgeScheduler: HourlyNudgeScheduler
    let activeMission: FocusMission?
    var onRescheduleNudges: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("themeMode") private var themeModeRaw: String = Day1ThemeMode.system.rawValue

    @State private var selectedProvider: AdvisorProviderOption = AppGroupStore.shared.advisorProvider
    @State private var customApiKey: String = ""
    @State private var customModel: String = AppGroupStore.shared.advisorCustomModel
    @State private var showProfileSheet = false

    @State private var healthStatus: String = "检查中…"
    @State private var healthOK = false
    @State private var isTesting = false
    @State private var testStatus: String?
    @State private var nudgeTestFeedback: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("外观主题", selection: $themeModeRaw) {
                        ForEach(Day1ThemeMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button {
                        showProfileSheet = true
                    } label: {
                        HStack(spacing: 12) {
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
                            .frame(width: 34, height: 34)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(MorningGold.gold.opacity(0.6), lineWidth: 1))

                            VStack(alignment: .leading, spacing: 2) {
                                Text("军师改名与换头像")
                                    .foregroundStyle(MorningGold.warmWhite)
                                Text("当前署名：\(profile.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(MorningGold.mutedText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(MorningGold.dimText)
                        }
                    }
                } header: {
                    Text("外观与军师")
                }

                Section {
                    Toggle("整点 AI 轻提醒（本地免联网）", isOn: $nudgeScheduler.isEnabled)
                        .tint(MorningGold.gold)
                        .onChange(of: nudgeScheduler.isEnabled) { _, _ in
                            onRescheduleNudges()
                        }

                    HStack {
                        Text("排程状态")
                        Spacer()
                        Text(
                            nudgeScheduler.scheduledCount > 0
                                ? "已排程 \(nudgeScheduler.scheduledCount) 条 · 下次 \(nudgeScheduler.formattedNextFire)"
                                : (activeMission == nil ? "锁定主线后自动开启" : "暂无排程")
                        )
                        .font(.caption)
                        .foregroundStyle(MorningGold.mutedText)
                    }

                    Button {
                        Task {
                            nudgeTestFeedback = await nudgeScheduler.scheduleTestNudgeIn10Seconds(
                                mission: activeMission,
                                advisorName: profile.displayName
                            )
                        }
                    } label: {
                        Label("10 秒后测试一条提醒", systemImage: "bell.badge")
                            .foregroundStyle(MorningGold.gold)
                    }

                    if let nudgeTestFeedback {
                        Text(nudgeTestFeedback)
                            .font(.caption)
                            .foregroundStyle(MorningGold.mutedText)
                    }
                } header: {
                    Text("整点提醒")
                } footer: {
                    Text("按手机本地时间在白天 08:00–22:00 整点离线触发，每小时话术各不相同，夜间自动静音。")
                }

                Section {
                    Picker("军师引擎", selection: $selectedProvider) {
                        ForEach(AdvisorProviderOption.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .onChange(of: selectedProvider) { _, newValue in
                        loadKeyFor(newValue)
                    }

                    if selectedProvider != .builtin {
                        SecureField("填入你的 \(selectedProvider.displayName) API Key", text: $customApiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField(
                            "自定义模型名（可选，默认 \(selectedProvider.defaultModelPlaceholder)）",
                            text: $customModel
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                } header: {
                    Text("AI 军师引擎（BYOK）")
                } footer: {
                    Text("默认零配置即用云端军师。若需识图，填入你自己的 Gemini / OpenAI / Claude Key 即可，Key 仅保存在本机 Keychain。")
                }

                Section {
                    HStack {
                        Circle()
                            .fill(healthOK ? MorningGold.verdictGo : MorningGold.verdictDrop)
                            .frame(width: 8, height: 8)
                        Text(healthStatus)
                            .font(.footnote)
                            .foregroundStyle(MorningGold.mutedText)
                    }

                    Button {
                        saveSelection()
                        Task { await runConnectivityTest() }
                    } label: {
                        HStack {
                            Text(isTesting ? "正在测试连接…" : "测试当前军师连通性")
                                .foregroundStyle(MorningGold.gold)
                            Spacer()
                            if isTesting {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isTesting)

                    if let testStatus {
                        Text(testStatus)
                            .font(.footnote)
                            .foregroundStyle(MorningGold.warmWhite)
                    }
                } header: {
                    Text("云端服务状态")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        saveSelection()
                        dismiss()
                    }
                    .foregroundStyle(MorningGold.gold)
                }
            }
            .sheet(isPresented: $showProfileSheet) {
                AdvisorProfileSheet(profile: profile) {
                    onRescheduleNudges()
                }
            }
            .task {
                loadKeyFor(selectedProvider)
                await nudgeScheduler.syncPendingStatus()
                await refreshHealth()
            }
        }
    }

    private func loadKeyFor(_ provider: AdvisorProviderOption) {
        if provider == .builtin {
            customApiKey = ""
        } else {
            customApiKey = KeychainStore.load(account: provider.rawValue)
        }
    }

    private func saveSelection() {
        AppGroupStore.shared.advisorProvider = selectedProvider
        AppGroupStore.shared.advisorCustomModel = customModel
        if selectedProvider != .builtin {
            KeychainStore.save(key: customApiKey, account: selectedProvider.rawValue)
        }
    }

    private func refreshHealth() async {
        do {
            let health = try await APIClient.shared.healthCheck()
            healthOK = health.status == "ok"
            let advisor = health.advisorProvider ?? "groq"
            healthStatus = "在线 · 后端 v\(health.version) · 语音 \(health.asrProvider.uppercased()) · 默认军师 \(advisor.uppercased())"
        } catch {
            healthOK = false
            healthStatus = "连接失败：\(error.localizedDescription)"
        }
    }

    private func runConnectivityTest() async {
        isTesting = true
        testStatus = nil
        defer { isTesting = false }

        let customProvider: String? = (selectedProvider == .builtin) ? nil : selectedProvider.rawValue
        let customKey: String? = (selectedProvider == .builtin) ? nil : KeychainStore.load(account: selectedProvider.rawValue)
        let model: String? = (selectedProvider == .builtin || customModel.isEmpty) ? nil : customModel

        let payload = AdvisorChatPayload(
            mode: .coach,
            message: "连通性测试，请用一句话回复已就绪。",
            advisorName: profile.displayName,
            customProvider: customProvider,
            customApiKey: (customKey?.isEmpty == false) ? customKey : nil,
            customModel: model
        )
        do {
            let result = try await APIClient.shared.advisorChat(payload)
            testStatus = "✅ 连通成功（\(result.provider.uppercased()) / \(result.model)）"
        } catch {
            testStatus = "❌ 测试失败：\(error.localizedDescription)"
        }
    }
}
