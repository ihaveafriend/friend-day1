import Foundation
import FriendDay1Shared
import UserNotifications

@MainActor
final class HourlyNudgeScheduler: ObservableObject {
    static let shared = HourlyNudgeScheduler()

    private static let enabledKey = "day1_hourly_nudges_enabled"
    private static let idPrefix = "day1.hourly.nudge."
    private static let testID = "day1.hourly.nudge.test"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
        }
    }
    @Published private(set) var scheduledCount: Int = 0
    @Published private(set) var nextFireDate: Date?
    @Published private(set) var lastStatusNote: String = ""

    var onNudgeTapped: ((String, String) -> Void)? {
        didSet {
            if let pending = pendingTappedNudge, let handler = onNudgeTapped {
                pendingTappedNudge = nil
                handler(pending.body, pending.missionId)
            }
        }
    }
    private var pendingTappedNudge: (body: String, missionId: String)?

    // Client-side throttle: avoid calling /api/advisor/nudges after every chat message.
    private static let refreshInterval: TimeInterval = 30 * 60
    private var lastRefreshKey: String?
    private var lastRefreshAt: Date?

    private init() {
        if UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
            self.isEnabled = true
            UserDefaults.standard.set(true, forKey: Self.enabledKey)
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        Task { await syncPendingStatus() }
    }

    func handleNotificationTap(body: String, missionId: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let handler = onNudgeTapped {
            handler(trimmed, missionId)
        } else {
            pendingTappedNudge = (trimmed, missionId)
        }
    }

    func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    func clearAllScheduled() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix(Self.idPrefix) }
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
        scheduledCount = 0
        nextFireDate = nil
    }

    func syncPendingStatus() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(Self.idPrefix) && $0.identifier != Self.testID }
        scheduledCount = pending.count
        let dates = pending.compactMap { req -> Date? in
            if let cal = req.trigger as? UNCalendarNotificationTrigger {
                return cal.nextTriggerDate()
            }
            return nil
        }.sorted()
        nextFireDate = dates.first
    }

    func refreshAndSchedule(
        for mission: FocusMission?,
        advisorName: String,
        recentContext: String = ""
    ) async {
        guard isEnabled, let mission else {
            await clearAllScheduled()
            lastRefreshKey = nil
            lastRefreshAt = nil
            lastStatusNote = mission == nil ? "暂无进行中主线" : "已关闭整点提醒"
            return
        }

        // Refresh only when mission / first step / advisor changed, or >30 min since last refresh.
        let refreshKey = "\(mission.id)|\(mission.firstStep)|\(advisorName)"
        if refreshKey == lastRefreshKey,
           let last = lastRefreshAt,
           Date().timeIntervalSince(last) < Self.refreshInterval {
            return
        }

        let granted = await requestAuthorizationIfNeeded()
        guard granted else {
            await clearAllScheduled()
            lastStatusNote = "未获通知权限，请在系统设置中开启"
            return
        }

        let slots = Self.nextDaytimeTopOfHours(count: 10)
        guard !slots.isEmpty else { return }

        // Fetch AI-differentiated nudges from backend (with offline fallback)
        let nudges = await fetchOrFallbackNudges(
            mission: mission,
            advisorName: advisorName,
            recentContext: recentContext,
            count: slots.count
        )

        await clearAllScheduled()

        let center = UNUserNotificationCenter.current()
        let calendar = Calendar.current
        let hourFormatter = DateFormatter()
        hourFormatter.dateFormat = "HH:00"

        for (index, slotDate) in slots.enumerated() {
            let item = nudges[index % nudges.count]
            let content = UNMutableNotificationContent()
            let hourLabel = hourFormatter.string(from: slotDate)
            content.title = "\(advisorName) · \(hourLabel)"
            content.body = item.body
            content.sound = .default
            content.userInfo = [
                "nudgeBody": item.body,
                "nudgeTitle": item.title,
                "missionId": mission.id,
            ]

            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: slotDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let request = UNNotificationRequest(
                identifier: "\(Self.idPrefix)\(index)",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }

        await syncPendingStatus()
        lastRefreshKey = refreshKey
        lastRefreshAt = Date()
        lastStatusNote = "已排程 \(scheduledCount) 条本地整点提醒"
    }

    func scheduleTestNudgeIn10Seconds(mission: FocusMission?, advisorName: String) async -> String {
        let granted = await requestAuthorizationIfNeeded()
        guard granted else {
            return "未获得系统通知权限，请到 iPhone 设置 → 通知 → Friend Day1 开启。"
        }

        let step = mission?.firstStep.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = mission?.shortTitle ?? "当前主线"
        let body: String
        if !step.isEmpty {
            body = "整点敲个门～「\(step)」动手了吗？卡在哪儿点进来回我一句。"
        } else {
            body = "整点敲个门～「\(title)」今天准备先动哪一小步？点进来聊聊。"
        }

        let content = UNMutableNotificationContent()
        let nowStr = Self.timeFormatter.string(from: Date().addingTimeInterval(10))
        content.title = "\(advisorName) · \(nowStr)"
        content.body = body
        content.sound = .default
        content.userInfo = [
            "nudgeBody": body,
            "missionId": mission?.id ?? "",
        ]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false)
        let req = UNNotificationRequest(identifier: Self.testID, content: content, trigger: trigger)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.testID])
        do {
            try await center.add(req)
            return "✅ 已安排 10 秒后弹出测试提醒（点通知可直接进入对话）。"
        } catch {
            return "❌ 排程失败：\(error.localizedDescription)"
        }
    }

    var formattedNextFire: String {
        guard let nextFireDate else { return "暂无排程" }
        let cal = Calendar.current
        let timeStr = Self.timeFormatter.string(from: nextFireDate)
        if cal.isDateInToday(nextFireDate) {
            return "今天 \(timeStr)"
        } else if cal.isDateInTomorrow(nextFireDate) {
            return "明天 \(timeStr)"
        }
        return timeStr
    }

    private func fetchOrFallbackNudges(
        mission: FocusMission,
        advisorName: String,
        recentContext: String,
        count: Int
    ) async -> [AdvisorNudgeItem] {
        let providerOption = AppGroupStore.shared.advisorProvider
        let customProvider: String? = (providerOption == .builtin) ? nil : providerOption.rawValue
        let customKey: String? = {
            guard providerOption != .builtin else { return nil }
            let val = KeychainStore.load(account: providerOption.rawValue)
            return val.isEmpty ? nil : val
        }()
        let customModel: String? = {
            guard providerOption != .builtin else { return nil }
            let val = AppGroupStore.shared.advisorCustomModel
            return val.isEmpty ? nil : val
        }()

        let payload = AdvisorNudgesPayload(
            missionTitle: mission.title,
            firstStep: mission.firstStep,
            recentContext: recentContext,
            advisorName: advisorName,
            count: count,
            customProvider: customProvider,
            customApiKey: customKey,
            customModel: customModel
        )

        if let result = try? await APIClient.shared.advisorNudges(payload), !result.nudges.isEmpty {
            return result.nudges
        }
        return Self.localFallbackNudges(mission: mission)
    }

    static func nextDaytimeTopOfHours(from now: Date = Date(), count: Int = 10) -> [Date] {
        let calendar = Calendar.current
        var results: [Date] = []
        // Start from the next full hour after now
        guard var cursor = calendar.date(
            bySettingHour: calendar.component(.hour, from: now),
            minute: 0,
            second: 0,
            of: now
        ) else {
            return []
        }
        cursor = calendar.date(byAdding: .hour, value: 1, to: cursor) ?? cursor

        var guardCount = 0
        while results.count < count && guardCount < 72 {
            guardCount += 1
            let hour = calendar.component(.hour, from: cursor)
            if (8...22).contains(hour) {
                results.append(cursor)
            }
            guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor) else { break }
            cursor = next
        }
        return results
    }

    private static func localFallbackNudges(mission: FocusMission) -> [AdvisorNudgeItem] {
        let title = mission.shortTitle
        let step = mission.firstStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "今天第一步"
            : String(mission.firstStep.prefix(24))
        return [
            AdvisorNudgeItem(title: "过来聊两句", body: "嘿，整点过来看看你～「\(title)」这会儿怎么样？有空就跟我聊两句。"),
            AdvisorNudgeItem(title: "最近咋样", body: "忙了一阵了吧？「\(step)」有什么新进展或新想法，随时跟我说说。"),
            AdvisorNudgeItem(title: "喝口水歇会儿", body: "路过敲个门：记得喝口水、伸个懒腰。想聊「\(title)」的话我都在。"),
            AdvisorNudgeItem(title: "有新想法吗", body: "这会儿脑子里有没有冒出什么关于「\(title)」的新点子？说出来咱一起琢磨。"),
            AdvisorNudgeItem(title: "随便聊聊", body: "不用急着汇报什么，想吐槽、想分享都行，进来跟我随便聊两句「\(title)」。"),
            AdvisorNudgeItem(title: "顺路问一句", body: "顺路问一句：「\(title)」做到现在感觉如何？顺利还是有点绕？"),
            AdvisorNudgeItem(title: "我在这儿", body: "如果你正卡在「\(step)」也没关系，跟我说说卡在哪儿，咱一起看看。"),
            AdvisorNudgeItem(title: "陪你一会儿", body: "又一个整点啦。不管「\(title)」走到哪一步，都想听听你现在的想法。"),
            AdvisorNudgeItem(title: "想到你了", body: "刚想到你，过来打个招呼～「\(title)」那边有什么想跟我聊的吗？"),
            AdvisorNudgeItem(title: "随时找我", body: "有空的时候回来坐坐，咱们接着聊「\(title)」，不急，慢慢来。"),
        ]
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
