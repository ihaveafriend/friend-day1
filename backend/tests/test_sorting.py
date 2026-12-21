from app.models import Priority, Task
from app.sorting import current_task, next_skip_rank, sort_open_tasks


def _task(task_id: str, priority: str, row: int, skip: int = 0, status: str = "未完成") -> Task:
    return Task(
        id=task_id,
        title=task_id,
        status=status,
        priority=Priority(priority),
        row_index=row,
        skip_rank=skip,
    )


def test_priority_then_row_order():
    tasks = [
        _task("a", "P1", 1),
        _task("b", "P0", 3),
        _task("c", "P0", 2),
        _task("d", "P2", 4),
        _task("e", "P1", 5),
    ]
    ordered = [task.id for task in sort_open_tasks(tasks)]
    assert ordered == ["c", "b", "a", "e", "d"]
    assert current_task(tasks).id == "c"


def test_completed_tasks_are_excluded():
    tasks = [
        _task("done", "P0", 1, status="已完成"),
        _task("open", "P2", 2),
    ]
    assert [task.id for task in sort_open_tasks(tasks)] == ["open"]


def test_skip_moves_to_end_of_same_priority():
    tasks = [
        _task("p0a", "P0", 1),
        _task("p0b", "P0", 2),
        _task("p1a", "P1", 3),
        _task("p0c", "P0", 4),
    ]
    first = current_task(tasks)
    assert first.id == "p0a"
    first.skip_rank = next_skip_rank(tasks, first)
    ordered = [task.id for task in sort_open_tasks(tasks)]
    assert ordered == ["p0b", "p0c", "p0a", "p1a"]
    assert current_task(tasks).id == "p0b"


def test_second_skip_goes_after_previous_skip_in_same_priority():
    tasks = [
        _task("p0a", "P0", 1, skip=1),
        _task("p0b", "P0", 2),
        _task("p0c", "P0", 3),
    ]
    current = current_task(tasks)
    assert current.id == "p0b"
    current.skip_rank = next_skip_rank(tasks, current)
    ordered = [task.id for task in sort_open_tasks(tasks)]
    assert ordered == ["p0c", "p0a", "p0b"]
