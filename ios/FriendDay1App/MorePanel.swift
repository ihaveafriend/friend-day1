import FriendDay1Shared
import SwiftUI

struct MorePanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("视图")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.fdSecondaryText)
                Spacer()
                Picker("视图", selection: Binding(
                    get: { model.layout },
                    set: { model.setLayout($0) }
                )) {
                    Text("块状").tag(MainLayout.blocks)
                    Text("列表").tag(MainLayout.list)
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }

            HStack {
                Text("语音引擎")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.fdSecondaryText)
                Spacer()
                Picker("语音引擎", selection: Binding(
                    get: { model.voiceTier },
                    set: { model.setVoiceTier($0) }
                )) {
                    Text("仅离线").tag(VoiceTier.free)
                    Text("云端").tag(VoiceTier.pro)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }

            Button("跳过当前项") {
                model.skipCurrent()
            }
            .font(.system(size: 14, weight: .medium))

            Button("个人记忆库") {
                model.showMemories = true
            }
            .font(.system(size: 14, weight: .medium))

            Button("后端与同步设置") {
                model.showSettings = true
            }
            .font(.system(size: 14, weight: .medium))

            Toggle("00:00–08:00 夜间静音", isOn: $model.quietHoursEnabled)
                .font(.system(size: 13))
                .onChange(of: model.quietHoursEnabled) { _, _ in
                    model.saveSettings()
                }
        }
        .padding(14)
        .background(Color.fdSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
