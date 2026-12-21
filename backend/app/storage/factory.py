from __future__ import annotations

from functools import lru_cache

from app.config import get_settings
from app.storage.base import TaskSource
from app.storage.google_sheets import try_build_sheets_source
from app.storage.sqlite_store import SQLiteStore


@lru_cache
def get_sqlite_store() -> SQLiteStore:
    settings = get_settings()
    return SQLiteStore(settings.sqlite_file, seed_demo=False)


def get_task_source() -> TaskSource:
    settings = get_settings()
    sidecar = get_sqlite_store()
    sheets = try_build_sheets_source(settings, sidecar)
    return sheets or sidecar
