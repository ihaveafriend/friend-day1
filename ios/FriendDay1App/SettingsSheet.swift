import FriendDay1Shared
import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("语音") {
                    Picker("语音引擎", selection: Binding(
                        get: { model.voiceTier },
                        set: { model.setVoiceTier($0) }
                    )) {
                        Text("云端 Groq").tag(VoiceTier.pro)
                        Text("仅离线苹果语音").tag(VoiceTier.free)
                    }
                    Text("默认使用云端 Groq Whisper。网络失败时自动回退到 Apple Speech。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("后端") {
                    TextField("Backend URL", text: $model.backendURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("访问令牌（可覆盖内置令牌）", text: $model.apiToken)
                }
                Section("提醒") {
                    Toggle("00:00–08:00 夜间静音", isOn: $model.quietHoursEnabled)
                    Text("08:00 至 23:00 每个整点发送一条时效性横幅，可在通知上直接完成。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
    }
}

struct MemoryVaultView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.memories.isEmpty {
                    Text("还没有主动存下的记忆")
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
    }
}
