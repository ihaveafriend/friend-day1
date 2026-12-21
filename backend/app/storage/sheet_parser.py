"""Parse Google Sheet rows for Friend Day1.

Works with the owner's `老板任务总表` layout and with future users' sheets
through configurable headers plus common aliases. Missing priority columns
default every row to P1 so the original top-to-bottom order is preserved.
"""

from __future__ import annotations

from app.config import Settings
from app.models import (
    Priority,
    Task,
    TaskStatus,
    is_active_status,
    is_done_status,
    normalize_priority,
)

HEADER_ALIASES = {
    "id": ["任务编号", "id", "编号", "任务id", "task_id"],
    "title": ["任务", "title", "任务内容", "内容", "标题", "事项"],
    "status": ["状态", "status"],
    "priority": ["优先级", "priority", "优先"],
    "note": ["交接说明", "note", "备注", "说明", "面单结论"],
    "completed_at": ["更新时间", "completed_at", "完成时间", "完成于"],
    "created_at": ["更新时间", "created_at", "创建时间", "创建于"],
    "source": ["发起方", "source", "来源", "记录来源"],
}

OWNER_SHEET_HEADERS = [
    "任务编号",
    "任务",
    "状态",
    "发起方",
    "负责人",
    "完成方",
    "面单结论",
    "文件位置",
    "更新时间",
    "交接说明",
]


def header_map(headers: list[str], settings: Settings) -> dict[str, int]:
    normalized = {str(h).strip().lower(): idx for idx, h in enumerate(headers)}
    mapping: dict[str, int] = {}
    configured = {
        "id": settings.google_sheet_col_id,
        "title": settings.google_sheet_col_title,
        "status": settings.google_sheet_col_status,
        "priority": settings.google_sheet_col_priority,
        "note": settings.google_sheet_col_note,
        "completed_at": settings.google_sheet_col_completed_at,
        "created_at": settings.google_sheet_col_created_at,
        "source": settings.google_sheet_col_source,
    }
    for field, header in configured.items():
        key = header.strip().lower()
        if key and key in normalized:
            mapping[field] = normalized[key]
            continue
        for alias in HEADER_ALIASES[field]:
            if alias.lower() in normalized:
                mapping[field] = normalized[alias.lower()]
                break
    return mapping


def cell(row: list[str], mapping: dict[str, int], field: str) -> str:
    idx = mapping.get(field)
    if idx is None or idx >= len(row):
        return ""
    return str(row[idx]).strip()


def parse_sheet_values(
    values: list[list[str]],
    settings: Settings,
    skip_ranks: dict[str, int] | None = None,
) -> list[Task]:
    if not values:
        return []
    headers = values[0]
    mapping = header_map(headers, settings)
    ranks = skip_ranks or {}
    has_priority = "priority" in mapping
    tasks: list[Task] = []
    for offset, row in enumerate(values[1:], start=2):
        title = cell(row, mapping, "title")
        if not title:
            continue
        task_id = cell(row, mapping, "id") or f"sheet_row_{offset}"
        status = cell(row, mapping, "status") or settings.google_sheet_new_status or TaskStatus.doing.value
        if has_priority:
            priority = normalize_priority(cell(row, mapping, "priority"))
        else:
            priority = Priority.p1
        active = is_active_status(
            status,
            settings.google_sheet_active_statuses,
            settings.google_sheet_inactive_statuses,
        )
        tasks.append(
            Task(
                id=task_id,
                title=title,
                status=status,
                priority=priority,
                row_index=offset,
                skip_rank=ranks.get(task_id, 0),
                note=cell(row, mapping, "note"),
                source=cell(row, mapping, "source"),
                created_at=cell(row, mapping, "created_at") or None,
                completed_at=cell(row, mapping, "completed_at") or None,
                active=active and not is_done_status(status, settings.google_sheet_inactive_statuses),
            )
        )
    return tasks


def build_append_row(
    headers: list[str],
    settings: Settings,
    *,
    task_id: str,
    title: str,
    status: str,
    priority: str,
    note: str,
    source: str,
    stamp: str,
) -> list[str]:
    mapping = header_map(headers, settings)
    width = max(len(headers), (max(mapping.values()) + 1) if mapping else 1)
    row = [""] * width

    def put(field: str, value: str) -> None:
        if field in mapping:
            row[mapping[field]] = value

    put("id", task_id)
    put("title", title)
    put("status", status)
    put("priority", priority)
    put("note", note)
    put("created_at", stamp)
    put("completed_at", stamp)
    put("source", source)
    return row
