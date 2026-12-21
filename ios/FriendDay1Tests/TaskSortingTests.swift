import XCTest
@testable import FriendDay1Shared

final class TaskSortingTests: XCTestCase {
    private func task(_ id: String, _ priority: TaskPriority, _ row: Int, skip: Int = 0, status: String = "未完成") -> FriendTask {
        FriendTask(id: id, title: id, status: status, priority: priority, rowIndex: row, skipRank: skip)
    }

    func testPriorityThenRowOrder() {
        let tasks = [
            task("a", .p1, 1),
            task("b", .p0, 3),
            task("c", .p0, 2),
            task("d", .p2, 4),
            task("e", .p1, 5)
        ]
        XCTAssertEqual(TaskSorting.sortOpenTasks(tasks).map(\.id), ["c", "b", "a", "e", "d"])
        XCTAssertEqual(TaskSorting.currentTask(in: tasks)?.id, "c")
    }

    func testSkipMovesToEndOfSamePriority() {
        let tasks = [
            task("p0a", .p0, 1),
            task("p0b", .p0, 2),
            task("p1a", .p1, 3),
            task("p0c", .p0, 4)
        ]
        let skipped = TaskSorting.skipping("p0a", in: tasks)
        XCTAssertEqual(TaskSorting.sortOpenTasks(skipped).map(\.id), ["p0b", "p0c", "p0a", "p1a"])
        XCTAssertEqual(TaskSorting.currentTask(in: skipped)?.id, "p0b")
    }

    func testCompleteRemovesTaskFromOpenList() {
        let tasks = [
            task("p0a", .p0, 1),
            task("p0b", .p0, 2)
        ]
        let done = TaskSorting.completing("p0a", in: tasks, at: "2026-12-21 10:00:00")
        XCTAssertEqual(TaskSorting.currentTask(in: done)?.id, "p0b")
    }
}
