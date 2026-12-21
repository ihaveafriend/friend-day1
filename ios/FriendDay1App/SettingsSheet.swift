import FriendDay1Shared
import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("键盘与语音") {
                    Picker("语音引擎", selection: Binding(
                        get: { model.voiceTier },
                        set: { model.setVoiceTier($0) }
                    )) {
                        Text("云端 Groq + 智能意图").tag(VoiceTier.pro)
                        Text("仅离线苹果语音").tag(VoiceTier.free)
                    }

                    Picker("键盘专注任务节奏", selection: Binding(
                        get: { model.focusBannerIntervalHours },
                        set: { model.setFocusBannerInterval($0) }
                    )) {
                        Text("每 2 小时轻浮现一次").tag(2)
                        Text("关闭（纯语音键盘）").tag(0)
                        Text("常驻显示").tag(-1)
                    }

                    Button("重新打开键盘开启引导") {
                        dismiss()
                        model.reopenOnboarding()
                    }
                }

                Section("整点轻提醒") {
                    Toggle("每小时整点提醒", isOn: $model.hourlyReminderEnabled)
                    Toggle("00:00–08:00 夜间静音", isOn: $model.quietHoursEnabled)
                        .disabled(!model.hourlyReminderEnabled)
                    Text("有待办任务时，按整点发送一条轻提醒，可在通知上直接点完成。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("个人记忆库") {
                    Button("管理全部语音记忆（\(model.memories.count)）") {
                        dismiss()
                        model.showMemories = true
                    }
                }

                Section("后端") {
                    TextField("Backend URL", text: $model.backendURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("访问令牌（可覆盖内置令牌）", text: $model.apiToken)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        model.saveSettings()
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct MemoryVaultView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.memories.isEmpty {
                    Text("还没有存下的语音记忆")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.memories) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.text)
                        Text(item.createdAt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        model.deleteMemory(model.memories[index])
                    }
                }
            }
            .navigationTitle("个人记忆库")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
