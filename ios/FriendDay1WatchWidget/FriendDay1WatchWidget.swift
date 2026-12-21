import SwiftUI
import WidgetKit

struct TaskEntry: TimelineEntry {
    let date: Date
    let title: String
}

struct TaskProvider: TimelineProvider {
    func placeholder(in context: Context) -> TaskEntry {
        TaskEntry(date: Date(), title: "当前任务")
    }

    func getSnapshot(in context: Context, completion: @escaping (TaskEntry) -> Void) {
        completion(TaskEntry(date: Date(), title: currentTitle()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TaskEntry>) -> Void) {
        let entry = TaskEntry(date: Date(), title: currentTitle())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    private func currentTitle() -> String {
        AppGroupStore.shared.currentTask?.shortTitle ?? "当前没有待办"
    }
}

struct FriendDay1WatchWidgetView: View {
    var entry: TaskEntry

    var body: some View {
        Text(entry.title)
            .font(.system(size: 12, weight: .semibold))
            .minimumScaleFactor(0.7)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct FriendDay1WatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FriendDay1WatchWidget", provider: TaskProvider()) { entry in
            FriendDay1WatchWidgetView(entry: entry)
        }
        .configurationDisplayName("当前任务")
        .description("表盘只显示当前这一条任务。")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
            .accessoryCorner
        ])
    }
}
