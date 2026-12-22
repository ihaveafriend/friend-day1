import FriendDay1Shared
import SwiftUI

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var selectedProvider: AdvisorProviderOption = AppGroupStore.shared.advisorProvider
    @State private var customApiKey: String = ""
    @State private var customModel: String = AppGroupStore.shared.advisorCustomModel
    @State private var keySavedHint: String?

    @State private var healthStatus: String = "检测中..."
    @State private var healthOK = false
    @State private var testStatus: String?
    @State private var isTesting = false

    private var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.4.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "10"
        return "v\(short) (Build \(build))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MorningGold.backgroundGradient.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        backendCard
                        modelCard
                        aboutCard
                    }
                    .padding(16)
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
            .onAppear {
                loadKeyForSelectedProvider()
                Task { await refreshHealth() }
            }
            .onChange(of: selectedProvider) { _, newValue in
                AppGroupStore.shared.advisorProvider = newValue
                loadKeyForSelectedProvider()
                keySavedHint = nil
                testStatus = nil
            }
        }
        .preferredColorScheme(.dark)
    }

    private var backendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("云端军师与语音服务")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(MorningGold.gold)
                Spacer()
                Circle()
                    .fill(healthOK ? MorningGold.verdictGo : MorningGold.verdictDrop)
                    .frame(width: 8, height: 8)
            }

            Text(AppGroupStore.shared.backendURL)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(MorningGold.warmWhite)

            Text(healthStatus)
                .font(.system(size: 12))
                .foregroundStyle(MorningGold.mutedText)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.8)
        )
    }

    private var modelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("军师模型引擎")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(MorningGold.gold)

            Picker("模型引擎", selection: $selectedProvider) {
                ForEach(AdvisorProviderOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.menu)
            .tint(MorningGold.warmWhite)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MorningGold.cardElevated)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if selectedProvider == .builtin {
                Text("零配置开箱即用，默认使用内置 Groq 军师；如需发图识别或更强推理，可切到 Gemini / DeepSeek / OpenAI / Claude 填入自己的 API Key。")
                    .font(.system(size: 12))
                    .foregroundStyle(MorningGold.mutedText)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("API Key（仅保存在本机 Keychain，云端绝不落盘）")
                        .font(.system(size: 11))
                        .foregroundStyle(MorningGold.mutedText)

                    SecureField("粘贴你的 \(selectedProvider.rawValue.uppercased()) API Key", text: $customApiKey)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(MorningGold.warmWhite)
                        .padding(10)
                        .background(MorningGold.cardElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    TextField("可选模型名（留空默认 \(selectedProvider.defaultModelPlaceholder)）", text: $customModel)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(MorningGold.warmWhite)
                        .padding(10)
                        .background(MorningGold.cardElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 10) {
                        Button {
                            saveSelection()
                            keySavedHint = "已安全存入本机 Keychain"
                        } label: {
                            Text("保存 Key")
                                .font(.system(size: 13, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(MorningGold.goldButtonGradient)
                                .foregroundStyle(Color.black)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)

                        Button {
                            KeychainStore.delete(account: selectedProvider.rawValue)
                            customApiKey = ""
                            keySavedHint = "已清除本机 Key"
                        } label: {
                            Text("清除")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(MorningGold.cardElevated)
                                .foregroundStyle(MorningGold.verdictDrop)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }

                    if let hint = keySavedHint {
                        Text(hint)
                            .font(.system(size: 12))
                            .foregroundStyle(MorningGold.verdictGo)
                    }
                }
            }

            Button {
                saveSelection()
                Task { await runConnectivityTest() }
            } label: {
                HStack(spacing: 6) {
                    if isTesting {
                        ProgressView()
                            .tint(MorningGold.gold)
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: "bolt.horizontal.circle")
                    }
                    Text(isTesting ? "正在测试连通性..." : "一键测试军师连通性")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(MorningGold.gold.opacity(0.14))
                .foregroundStyle(MorningGold.gold)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(MorningGold.gold.opacity(0.32), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
            .disabled(isTesting)

            if let testStatus {
                Text(testStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(testStatus.hasPrefix("✅") ? MorningGold.verdictGo : MorningGold.verdictDrop)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.8)
        )
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("关于 Friend Day1")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(MorningGold.gold)
            Text("版本：\(versionString)")
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(MorningGold.warmWhite)
            Text("纯本地数据存储，无系统键盘扩展、无后台音频保活，仅在前台主动录音时使用麦克风。")
                .font(.system(size: 12))
                .foregroundStyle(MorningGold.mutedText)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.8)
        )
    }

    private func loadKeyForSelectedProvider() {
        if selectedProvider == .builtin {
            customApiKey = ""
        } else {
            customApiKey = KeychainStore.load(account: selectedProvider.rawValue)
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
