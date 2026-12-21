from __future__ import annotations

import sqlite3
import uuid
from datetime import datetime, timezone, timedelta
from pathlib import Path

from app.models import (
    Memory,
    MemoryCreate,
    Task,
    TaskCreate,
    TaskStatus,
    TaskSyncItem,
    normalize_priority,
)
from app.sorting import next_skip_rank
from app.storage.base import TaskSource

SGT = timezone(timedelta(hours=8))

DEMO_TASKS = [
    ("t_demo_001", "把 Google 表格链接发给开发侧启动对接", "P0", 1, "键盘"),
    ("t_demo_002", "确认 TestFlight 测试名单与开发者账号进度", "P1", 2, "主App"),
    ("t_demo_003", "核对 VPS 健康检查与表格同步是否可用", "P0", 3, "主App"),
    ("t_demo_004", "用三十秒语音复盘今日内容方向", "P2", 4, "手表"),
    ("t_demo_005", "验证手表表盘只显示当前一条任务", "P1", 5, "手表"),
    ("t_demo_006", "配置 08:00 到 24:00 整点提醒", "P0", 6, "主App"),
    ("t_demo_007", "检查键盘顶部只保留任务打勾和更多菜单", "P1", 7, "键盘"),
    ("t_demo_008", "整理个人记忆库可查可删流程", "P2", 8, "主App"),
]


def now_sgt() -> str:
    return datetime.now(SGT).strftime("%Y-%m-%d %H:%M:%S")


class SQLiteStore(TaskSource):
    name = "sqlite"

    def __init__(self, path: Path, seed_demo: bool = False) -> None:
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()
        if seed_demo:
            self._seed_if_empty()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS tasks (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    status TEXT NOT NULL DEFAULT '未完成',
                    priority TEXT NOT NULL DEFAULT 'P1',
                    row_index INTEGER NOT NULL DEFAULT 0,
                    skip_rank INTEGER NOT NULL DEFAULT 0,
                    note TEXT NOT NULL DEFAULT '',
                    source TEXT NOT NULL DEFAULT '',
                    created_at TEXT,
                    completed_at TEXT
                );
                CREATE TABLE IF NOT EXISTS memories (
                    id TEXT PRIMARY KEY,
                    text TEXT NOT NULL,
                    source TEXT NOT NULL DEFAULT '主App',
                    kind TEXT NOT NULL DEFAULT 'voice_memory',
                    created_at TEXT NOT NULL
                );
                """
            )

    def _seed_if_empty(self) -> None:
        with self._connect() as conn:
            count = conn.execute("SELECT COUNT(*) AS n FROM tasks").fetchone()["n"]
            if count:
                return
            created = now_sgt()
            conn.executemany(
                """
                INSERT INTO tasks (id, title, status, priority, row_index, skip_rank, note, source, created_at)
                VALUES (?, ?, '未完成', ?, ?, 0, '', ?, ?)
                """,
                [(tid, title, priority, row, source, created) for tid, title, priority, row, source in DEMO_TASKS],
            )

    def _row_to_task(self, row: sqlite3.Row) -> Task:
        return Task(
            id=row["id"],
            title=row["title"],
            status=row["status"],
            priority=normalize_priority(row["priority"]),
            row_index=row["row_index"],
            skip_rank=row["skip_rank"],
            note=row["note"] or "",
            source=row["source"] or "",
            created_at=row["created_at"],
            completed_at=row["completed_at"],
        )

    def list_tasks(self) -> list[Task]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM tasks ORDER BY row_index ASC, id ASC").fetchall()
        return [self._row_to_task(row) for row in rows]

    def get_task(self, task_id: str) -> Task | None:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM tasks WHERE id = ?", (task_id,)).fetchone()
        return self._row_to_task(row) if row else None

    def create_task(self, payload: TaskCreate) -> Task:
        task_id = payload.id or f"t_{datetime.now(SGT).strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}"
        existing = self.get_task(task_id)
        if existing:
            return existing
        with self._connect() as conn:
            max_row = conn.execute("SELECT COALESCE(MAX(row_index), 0) AS n FROM tasks").fetchone()["n"]
            conn.execute(
                """
                INSERT INTO tasks (id, title, status, priority, row_index, skip_rank, note, source, created_at)
                VALUES (?, ?, '未完成', ?, ?, 0, ?, ?, ?)
                """,
                (
                    task_id,
                    payload.title.strip(),
                    normalize_priority(payload.priority).value,
                    int(max_row) + 1,
                    payload.note,
                    payload.source,
                    now_sgt(),
                ),
            )
        task = self.get_task(task_id)
        assert task is not None
        return task

    def complete_task(self, task_id: str) -> Task:
        task = self.get_task(task_id)
        if task is None:
            raise KeyError(task_id)
        with self._connect() as conn:
            conn.execute(
                "UPDATE tasks SET status = ?, completed_at = ? WHERE id = ?",
                (TaskStatus.done.value, now_sgt(), task_id),
            )
        updated = self.get_task(task_id)
        assert updated is not None
        return updated

    def skip_task(self, task_id: str) -> Task:
        task = self.get_task(task_id)
        if task is None:
            raise KeyError(task_id)
        rank = next_skip_rank(self.list_tasks(), task)
        with self._connect() as conn:
            conn.execute(
                "UPDATE tasks SET skip_rank = ?, status = ? WHERE id = ?",
                (rank, TaskStatus.pending.value, task_id),
            )
        updated = self.get_task(task_id)
        assert updated is not None
        return updated

    def sync_tasks(self, items: list[TaskSyncItem]) -> list[Task]:
        for item in items:
            existing = self.get_task(item.id)
            if existing is None:
                self.create_task(
                    TaskCreate(
                        id=item.id,
                        title=item.title or item.id,
                        priority=item.priority,
                        note=item.note or "",
                        source=item.source or "sync",
                    )
                )
                existing = self.get_task(item.id)
            if existing is None:
                continue
            fields: dict[str, object] = {}
            if item.title is not None:
                fields["title"] = item.title
            if item.status is not None:
                fields["status"] = item.status
            if item.priority is not None:
                fields["priority"] = normalize_priority(item.priority).value
            if item.note is not None:
                fields["note"] = item.note
            if item.source is not None:
                fields["source"] = item.source
            if item.completed_at is not None:
                fields["completed_at"] = item.completed_at
            if item.created_at is not None:
                fields["created_at"] = item.created_at
            if item.row_index is not None:
                fields["row_index"] = item.row_index
            if item.skip_rank is not None:
                fields["skip_rank"] = item.skip_rank
            if not fields:
                continue
            assignments = ", ".join(f"{key} = ?" for key in fields)
            values = list(fields.values()) + [item.id]
            with self._connect() as conn:
                conn.execute(f"UPDATE tasks SET {assignments} WHERE id = ?", values)
        return self.list_tasks()

    def list_memories(self) -> list[Memory]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM memories ORDER BY created_at DESC, id DESC").fetchall()
        return [
            Memory(
                id=row["id"],
                text=row["text"],
                source=row["source"],
                kind=row["kind"],
                created_at=row["created_at"],
            )
            for row in rows
        ]

    def create_memory(self, payload: MemoryCreate) -> Memory:
        memory = Memory(
            id=f"m_{uuid.uuid4().hex[:12]}",
            text=payload.text.strip(),
            source=payload.source,
            kind=payload.kind,
            created_at=now_sgt(),
        )
        with self._connect() as conn:
            conn.execute(
                "INSERT INTO memories (id, text, source, kind, created_at) VALUES (?, ?, ?, ?, ?)",
                (memory.id, memory.text, memory.source, memory.kind, memory.created_at),
            )
        return memory

    def delete_memory(self, memory_id: str) -> bool:
        with self._connect() as conn:
            cursor = conn.execute("DELETE FROM memories WHERE id = ?", (memory_id,))
            return cursor.rowcount > 0
