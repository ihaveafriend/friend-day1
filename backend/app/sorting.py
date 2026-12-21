"""Locked-in Friend Day1 task ordering.

1. Incomplete tasks only.
2. Priority ascending: P0 before P1 before P2.
3. Same priority: original sheet row order.
4. Skip moves a task to the end of its same-priority group.
"""

from __future__ import annotations

from app.models import PRIORITY_RANK, Task, normalize_priority


def sort_open_tasks(tasks: list[Task]) -> list[Task]:
    open_tasks = [task for task in tasks if task.is_open]
    return sorted(
        open_tasks,
        key=lambda task: (
            PRIORITY_RANK[normalize_priority(task.priority)],
            task.skip_rank,
            task.row_index,
            task.id,
        ),
    )


def current_task(tasks: list[Task]) -> Task | None:
    ordered = sort_open_tasks(tasks)
    return ordered[0] if ordered else None


def next_skip_rank(tasks: list[Task], target: Task) -> int:
    same_priority = [
        task
        for task in tasks
        if task.is_open and normalize_priority(task.priority) == normalize_priority(target.priority)
    ]
    if not same_priority:
        return target.skip_rank + 1
    return max(task.skip_rank for task in same_priority) + 1
