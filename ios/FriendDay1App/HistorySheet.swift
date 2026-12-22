import FriendDay1Shared
import SwiftUI

struct HistorySheet: View {
    let missions: [FocusMission]
    @Environment(\.dismiss) private var dismiss

    private var completedCount: Int {
        missions.filter { $0.status == .completed }.count
    }

    private var abandonedCount: Int {
        missions.filter { $0.status == .abandoned }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MorningGold.backgroundGradient.ignoresSafeArea()

                if missions.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "trophy")
                            .font(.system(size: 36))
                            .foregroundStyle(MorningGold.gold.opacity(0.75))
                        Text("还没有历史战绩")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(MorningGold.warmWhite)
                        Text("干完或复盘归档的主线都会保存在这里。")
                            .font(.system(size: 13))
                            .foregroundStyle(MorningGold.mutedText)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            HStack(spacing: 12) {
                                statCard(title: "已干完", count: completedCount, color: MorningGold.verdictGo)
                                statCard(title: "已放弃/复盘", count: abandonedCount, color: MorningGold.gold)
                            }

                            ForEach(missions) { mission in
                                missionHistoryCard(mission)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("历史战绩")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(MorningGold.gold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func statCard(title: String, count: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(MorningGold.mutedText)
            Text("\(count)")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(MorningGold.gold.opacity(0.22), lineWidth: 0.8)
        )
    }

    private func missionHistoryCard(_ mission: FocusMission) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(mission.status.label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(mission.status == .completed ? MorningGold.verdictGo : MorningGold.mutedText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((mission.status == .completed ? MorningGold.verdictGo : MorningGold.mutedText).opacity(0.16))
                    .clipShape(Capsule())

                Spacer()

                Text(Self.formatter.string(from: mission.completedAt ?? mission.createdAt))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(MorningGold.dimText)
            }

            Text(mission.title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(MorningGold.warmWhite)

            if !mission.summary.isEmpty {
                Text(mission.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(MorningGold.mutedText)
            }

            if !mission.reviewNote.isEmpty {
                Text("复盘：\(mission.reviewNote)")
                    .font(.system(size: 13))
                    .foregroundStyle(MorningGold.gold.opacity(0.9))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MorningGold.cardElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MorningGold.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(MorningGold.gold.opacity(0.2), lineWidth: 0.8)
        )
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
}
