import Foundation

public enum TaskSorting {
    /// Locked-in order: incomplete only, P0 then P1 then P2, original row order,
    /// skipped items sit at the end of the same priority group.
    public static func sortOpenTasks(_ tasks: [FriendTask]) -> [FriendTask] {
        tasks
            .filter { !$0.isDone }
            .sorted { lhs, rhs in
                if lhs.priority.rank != rhs.priority.rank {
                    return lhs.priority.rank < rhs.priority.rank
                }
                if lhs.skipRank != rhs.skipRank {
                    return lhs.skipRank < rhs.skipRank
                }
                if lhs.rowIndex != rhs.rowIndex {
                    return lhs.rowIndex < rhs.rowIndex
                }
                return lhs.id < rhs.id
            }
    }

    public static func currentTask(in tasks: [FriendTask]) -> FriendTask? {
        sortOpenTasks(tasks).first
    }

    public static func nextSkipRank(for target: FriendTask, in tasks: [FriendTask]) -> Int {
        let same = tasks.filter { !$0.isDone && $0.priority == target.priority }
        let maxRank = same.map(\.skipRank).max() ?? target.skipRank
        return maxRank + 1
    }

    public static func skipping(_ taskID: String, in tasks: [FriendTask]) -> [FriendTask] {
        guard let target = tasks.first(where: { $0.id == taskID }) else { return tasks }
        let rank = nextSkipRank(for: target, in: tasks)
        return tasks.map { task in
            guard task.id == taskID else { return task }
            var copy = task
            copy.skipRank = rank
            copy.status = "未完成"
            return copy
        }
    }

    public static func completing(_ taskID: String, in tasks: [FriendTask], at stamp: String) -> [FriendTask] {
        tasks.map { task in
            guard task.id == taskID else { return task }
            var copy = task
            copy.status = "已完成"
            copy.completedAt = stamp
            return copy
        }
    }
}
