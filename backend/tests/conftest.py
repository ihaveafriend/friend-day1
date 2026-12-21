from __future__ import annotations

from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import get_settings
from app.storage.factory import get_sqlite_store
from app.storage.sqlite_store import SQLiteStore


@pytest.fixture()
def store(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> SQLiteStore:
    db_path = tmp_path / "test.db"
    monkeypatch.setenv("SQLITE_PATH", str(db_path))
    monkeypatch.setenv("GOOGLE_SHEET_ID", "")
    monkeypatch.setenv("GOOGLE_SERVICE_ACCOUNT_FILE", "")
    monkeypatch.setenv("FRIEND_DAY1_API_TOKEN", "")
    monkeypatch.setenv("GROQ_API_KEY", "")
    monkeypatch.setenv("DEEPGRAM_API_KEY", "")
    monkeypatch.setenv("BAILIAN_API_KEY", "")
    monkeypatch.setenv("ASR_PROVIDER", "groq")
    get_settings.cache_clear()
    get_sqlite_store.cache_clear()
    sqlite = SQLiteStore(db_path, seed_demo=True)
    monkeypatch.setattr("app.storage.factory.get_sqlite_store", lambda: sqlite)
    monkeypatch.setattr("app.main.get_task_source", lambda: sqlite)
    return sqlite


@pytest.fixture()
def client(store: SQLiteStore) -> TestClient:
    from app.main import app

    return TestClient(app)
