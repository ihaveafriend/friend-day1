import SwiftUI
import WidgetKit

struct MissionEntry: TimelineEntry {
    let date: Date
    let title: String
    let firstStep: String
}

struct MissionProvider: TimelineProvider {
    func placeholder(in context: Context) -> MissionEntry {
        MissionEntry(date: Date(), title: "Friend Day1 主线", firstStep: "完成今天第一步")
    }

    func getSnapshot(in context: Context, completion: @escaping (MissionEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MissionEntry>) -> Void) {
        let entry = currentEntry()
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    private func currentEntry() -> MissionEntry {
        let snap = AppGroupStore.shared.watchSnapshot
        return MissionEntry(
            date: Date(),
            title: snap.shortTitle,
            firstStep: snap.firstStep
        )
    }
}

struct FriendDay1WatchWidgetView: View {
    var entry: MissionEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            if !entry.firstStep.isEmpty {
                Text(entry.firstStep)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .minimumScaleFactor(0.75)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct FriendDay1WatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FriendDay1WatchWidget", provider: MissionProvider()) { entry in
            FriendDay1WatchWidgetView(entry: entry)
        }
        .configurationDisplayName("当前唯一主线")
        .description("表盘只显示当前主线与今天第一步。")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
            .accessoryCorner
        ])
    }
}
