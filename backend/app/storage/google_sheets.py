"""Google Sheets task source with flexible column mapping.

The owner keeps using the existing spreadsheet `老板任务总表` (`Sheet1`).
Future users can remap columns through env vars. Skip order is stored in a
local SQLite sidecar so the original sheet does not need a skip_rank column.
"""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Protocol

from app.config import Settings
from app.models import (
    Memory,
    MemoryCreate,
    Task,
    TaskCreate,
    TaskSyncItem,
    is_done_status,
    normalize_priority,
)
from app.sorting import next_skip_rank
from app.storage.base import TaskSource
from app.storage.sheet_parser import (
    OWNER_SHEET_HEADERS,
    build_append_row,
    cell,
    header_map,
    parse_sheet_values,
)
from app.storage.sqlite_store import SQLiteStore, now_sgt

logger = logging.getLogger(__name__)


class SheetsAPI(Protocol):
    def read_values(self) -> list[list[str]]:
        ...

    def update_cell(self, row_number: int, column_index: int, value: str) -> None:
        ...

    def append_row(self, row: list[str]) -> None:
        ...


class LiveSheetsAPI:
    def __init__(self, settings: Settings) -> None:
        self.settings = settings
        self._service = None

    def _credentials(self):
        from google.oauth2.service_account import Credentials

        scopes = ["https://www.googleapis.com/auth/spreadsheets"]
        return Credentials.from_service_account_file(
            self.settings.google_service_account_file,
            scopes=scopes,
        )

    def _sheets(self):
        if self._service is None:
            from googleapiclient.discovery import build

            self._service = build("sheets", "v4", credentials=self._credentials(), cache_discovery=False)
        return self._service.spreadsheets()

    def _range(self, cells: str = "A:Z") -> str:
        name = self.settings.google_sheet_name.replace("'", "''")
        return f"'{name}'!{cells}"

    def read_values(self) -> list[list[str]]:
        result = (
            self._sheets()
            .values()
            .get(spreadsheetId=self.settings.google_sheet_id, range=self._range())
            .execute()
        )
        return result.get("values", [])

    def _col_letter(self, index: int) -> str:
        result = ""
        n = index + 1
        while n:
            n, rem = divmod(n - 1, 26)
            result = chr(65 + rem) + result
        return result

    def update_cell(self, row_number: int, column_index: int, value: str) -> None:
        letter = self._col_letter(column_index)
        sheet = self.settings.google_sheet_name.replace("'", "''")
        range_name = f"'{sheet}'!{letter}{row_number}"
        self._sheets().values().update(
            spreadsheetId=self.settings.google_sheet_id,
            range=range_name,
            valueInputOption="USER_ENTERED",
            body={"values": [[value]]},
        ).execute()

    def append_row(self, row: list[str]) -> None:
        self._sheets().values().append(
            spreadsheetId=self.settings.google_sheet_id,
            range=self._range(),
            valueInputOption="USER_ENTERED",
            insertDataOption="INSERT_ROWS",
            body={"values": [row]},
        ).execute()


class InMemorySheetsAPI:
    """Test double that stores rows in process memory."""

    def __init__(self, values: list[list[str]]) -> None:
        self.values = [list(row) for row in values]

    def read_values(self) -> list[list[str]]:
        return [list(row) for row in self.values]

    def update_cell(self, row_number: int, column_index: int, value: str) -> None:
        while len(self.values) < row_number:
            self.values.append([])
        row = self.values[row_number - 1]
        while len(row) <= column_index:
            row.append("")
        row[column_index] = value

    def append_row(self, row: list[str]) -> None:
        self.values.append(list(row))


class GoogleSheetsTaskSource(TaskSource):
    name = "google_sheets"

    def __init__(self, settings: Settings, sidecar: SQLiteStore, api: SheetsAPI | None = None) -> None:
        self.settings = settings
        self.sidecar = sidecar
        self.api = api or LiveSheetsAPI(settings)

    def _read_values(self) -> list[list[str]]:
        return self.api.read_values()

    def _header_map(self, headers: list[str]) -> dict[str, int]:
        return header_map(headers, self.settings)

    def _cell(self, row: list[str], mapping: dict[str, int], field: str) -> str:
        return cell(row, mapping, field)

    def _skip_ranks(self) -> dict[str, int]:
        return {task.id: task.skip_rank for task in self.sidecar.list_tasks()}

    def list_tasks(self) -> list[Task]:
        tasks = parse_sheet_values(self._read_values(), self.settings, self._skip_ranks())
        self._mirror_sidecar(tasks)
        return tasks

    def _mirror_sidecar(self, tasks: list[Task]) -> None:
        existing_ids = {task.id for task in self.sidecar.list_tasks()}
        for task in tasks:
            if task.id not in existing_ids:
                self.sidecar.create_task(
                    TaskCreate(id=task.id, title=task.title, priority=task.priority.value, source=task.source)
                )
            self.sidecar.sync_tasks(
                [
                    TaskSyncItem(
                        id=task.id,
                        title=task.title,
                        status=task.status,
                        priority=task.priority.value,
                        note=task.note,
                        source=task.source,
                        completed_at=task.completed_at,
                        created_at=task.created_at,
                        row_index=task.row_index,
                    )
                ]
            )

    def get_task(self, task_id: str) -> Task | None:
        for task in self.list_tasks():
            if task.id == task_id:
                return task
        return None

    def _find_row_number(self, task_id: str) -> tuple[int, dict[str, int], list[str]]:
        values = self._read_values()
        if not values:
            raise KeyError(task_id)
        headers = values[0]
        mapping = self._header_map(headers)
        for offset, row in enumerate(values[1:], start=2):
            current_id = self._cell(row, mapping, "id") or f"sheet_row_{offset}"
            if current_id == task_id:
                return offset, mapping, headers
        raise KeyError(task_id)

    def _write_cell(self, row_number: int, mapping: dict[str, int], field: str, value: str) -> None:
        if field not in mapping:
            logger.warning("Sheet is missing column for %s; skip write", field)
            return
        self.api.update_cell(row_number, mapping[field], value)

    def create_task(self, payload: TaskCreate) -> Task:
        created = self.sidecar.create_task(payload)
        values = self._read_values()
        headers = values[0] if values else list(OWNER_SHEET_HEADERS)
        stamp = created.created_at or now_sgt()
        row = build_append_row(
            headers,
            self.settings,
            task_id=created.id,
            title=created.title,
            status=self.settings.google_sheet_new_status,
            priority=created.priority.value,
            note=created.note,
            source=created.source,
            stamp=stamp,
        )
        self.api.append_row(row)
        found = self.get_task(created.id)
        return found or created

    def complete_task(self, task_id: str) -> Task:
        row_number, mapping, _headers = self._find_row_number(task_id)
        stamp = now_sgt()
        self._write_cell(row_number, mapping, "status", self.settings.google_sheet_done_status)
        self._write_cell(row_number, mapping, "completed_at", stamp)
        try:
            self.sidecar.complete_task(task_id)
        except KeyError:
            pass
        task = self.get_task(task_id)
        if task is None:
            raise KeyError(task_id)
        return task

    def skip_task(self, task_id: str) -> Task:
        tasks = self.list_tasks()
        target = next((task for task in tasks if task.id == task_id), None)
        if target is None:
            raise KeyError(task_id)
        rank = next_skip_rank(tasks, target)
        try:
            self.sidecar.skip_task(task_id)
        except KeyError:
            self.sidecar.create_task(TaskCreate(id=target.id, title=target.title, priority=target.priority.value))
            self.sidecar.skip_task(task_id)
        self.sidecar.sync_tasks([TaskSyncItem(id=task_id, skip_rank=rank)])
        updated = self.get_task(task_id)
        if updated is None:
            raise KeyError(task_id)
        return updated

    def sync_tasks(self, items: list[TaskSyncItem]) -> list[Task]:
        for item in items:
            existing = self.get_task(item.id)
            if existing is None and item.title:
                self.create_task(
                    TaskCreate(
                        id=item.id,
                        title=item.title,
                        priority=item.priority,
                        note=item.note or "",
                        source=item.source or "sync",
                    )
                )
                continue
            if existing is None:
                continue
            if item.status and is_done_status(item.status, self.settings.google_sheet_inactive_statuses) and existing.is_open:
                self.complete_task(item.id)
            elif item.skip_rank is not None:
                self.sidecar.sync_tasks([item])
        return self.list_tasks()

    def list_memories(self) -> list[Memory]:
        return self.sidecar.list_memories()

    def create_memory(self, payload: MemoryCreate) -> Memory:
        return self.sidecar.create_memory(payload)

    def delete_memory(self, memory_id: str) -> bool:
        return self.sidecar.delete_memory(memory_id)


def try_build_sheets_source(settings: Settings, sidecar: SQLiteStore) -> GoogleSheetsTaskSource | None:
    if not settings.sheets_enabled:
        return None
    path = Path(settings.google_service_account_file)
    if not path.exists():
        logger.warning("Google service account file is missing; falling back to SQLite")
        return None
    try:
        source = GoogleSheetsTaskSource(settings, sidecar)
        source.list_tasks()
        return source
    except Exception as exc:  # noqa: BLE001 — adapter must degrade cleanly
        logger.warning("Google Sheets adapter unavailable (%s); falling back to SQLite", exc)
        return None
