from pathlib import Path

from fastapi.testclient import TestClient

from app.config import Settings
from app.sorting import sort_open_tasks
from app.models import TaskCreate
from app.storage.google_sheets import GoogleSheetsTaskSource, InMemorySheetsAPI
from app.storage.sheet_parser import OWNER_SHEET_HEADERS, parse_sheet_values
from app.storage.sqlite_store import SQLiteStore

OWNER_ROWS = [
    OWNER_SHEET_HEADERS,
    ["T-001", "先核对表格同步", "进行中", "老板", "CTO", "", "", "", "2026-12-21 09:00", "第一行"],
    ["T-002", "已经做完的旧任务", "已完成", "老板", "CTO", "CTO", "完成", "", "2026-12-20 18:00", ""],
    ["T-003", "等老板确认测试名单", "等老板确认", "CTO", "老板", "", "", "", "2026-12-21 10:00", ""],
    ["T-004", "休眠中的长期事项", "已接好休眠", "老板", "CTO", "", "", "", "2026-12-19 12:00", ""],
    ["T-005", "继续推进手表同步", "进行中", "手表", "CTO", "", "", "", "2026-12-21 11:00", ""],
    ["T-006", "英文待办也应出现", "todo", "主App", "CTO", "", "", "", "2026-12-21 11:30", ""],
]


def owner_settings() -> Settings:
    return Settings(
        google_sheet_id="sheet-demo",
        google_sheet_name="Sheet1",
        google_service_account_file="",
        google_sheet_col_id="任务编号",
        google_sheet_col_title="任务",
        google_sheet_col_status="状态",
        google_sheet_col_priority="优先级",
        google_sheet_col_note="交接说明",
        google_sheet_col_completed_at="更新时间",
        google_sheet_col_created_at="更新时间",
        google_sheet_col_source="发起方",
        google_sheet_active_statuses="进行中,等老板确认,todo,in_progress,pending,未完成",
        google_sheet_inactive_statuses="已完成,已接好休眠,完成,done,completed,closed",
        google_sheet_new_status="进行中",
        google_sheet_done_status="已完成",
    )


def test_owner_sheet_parses_without_priority_and_keeps_row_order():
    tasks = parse_sheet_values(OWNER_ROWS, owner_settings())
    assert [task.id for task in tasks] == ["T-001", "T-002", "T-003", "T-004", "T-005", "T-006"]
    assert all(task.priority.value == "P1" for task in tasks)
    open_ids = [task.id for task in sort_open_tasks(tasks)]
    assert open_ids == ["T-001", "T-003", "T-005", "T-006"]


def test_owner_sheet_filters_active_and_skips_inactive_statuses():
    tasks = parse_sheet_values(OWNER_ROWS, owner_settings())
    by_id = {task.id: task for task in tasks}
    assert by_id["T-001"].is_open
    assert by_id["T-003"].is_open
    assert not by_id["T-002"].is_open
    assert not by_id["T-004"].is_open
    assert by_id["T-002"].status == "已完成"
    assert by_id["T-004"].status == "已接好休眠"


def test_priority_column_still_honors_p0_p1_p2_then_row_order():
    values = [
        ["id", "title", "status", "priority"],
        ["a", "中优先级先出现", "pending", "P1"],
        ["b", "高优先级后出现", "in_progress", "P0"],
        ["c", "另一个高优先级", "todo", "P0"],
    ]
    settings = owner_settings()
    settings.google_sheet_col_id = "id"
    settings.google_sheet_col_title = "title"
    settings.google_sheet_col_status = "status"
    settings.google_sheet_col_priority = "priority"
    tasks = parse_sheet_values(values, settings)
    assert [task.id for task in sort_open_tasks(tasks)] == ["b", "c", "a"]


def test_complete_writes_done_status_back_to_owner_sheet(tmp_path: Path):
    api = InMemorySheetsAPI(OWNER_ROWS)
    sidecar = SQLiteStore(tmp_path / "sidecar.db", seed_demo=False)
    source = GoogleSheetsTaskSource(owner_settings(), sidecar, api=api)
    completed = source.complete_task("T-001")
    assert completed.status == "已完成"
    status_col = OWNER_SHEET_HEADERS.index("状态")
    assert api.values[1][status_col] == "已完成"
    open_ids = [task.id for task in sort_open_tasks(source.list_tasks())]
    assert "T-001" not in open_ids
    assert open_ids[0] == "T-003"


def test_create_task_appends_owner_sheet_row(tmp_path: Path):
    api = InMemorySheetsAPI(OWNER_ROWS)
    sidecar = SQLiteStore(tmp_path / "sidecar.db", seed_demo=False)
    source = GoogleSheetsTaskSource(owner_settings(), sidecar, api=api)
    created = source.create_task(
        TaskCreate(
            id="T-007",
            title="语音新增一条任务",
            source="键盘",
            note="来自快捷添加",
        )
    )
    assert created.id == "T-007"
    appended = api.values[-1]
    assert appended[OWNER_SHEET_HEADERS.index("任务编号")] == "T-007"
    assert appended[OWNER_SHEET_HEADERS.index("任务")] == "语音新增一条任务"
    assert appended[OWNER_SHEET_HEADERS.index("状态")] == "进行中"
    assert appended[OWNER_SHEET_HEADERS.index("发起方")] == "键盘"
    open_ids = [task.id for task in sort_open_tasks(source.list_tasks())]
    assert open_ids[-1] == "T-007"


def test_post_api_tasks_creates_sqlite_task(client: TestClient):
    response = client.post("/api/tasks", json={"title": "键盘语音快速记一条", "source": "键盘"})
    assert response.status_code == 200
    payload = response.json()
    assert payload["title"] == "键盘语音快速记一条"
    listed = client.get("/api/tasks").json()
    assert any(item["id"] == payload["id"] for item in listed)


def test_post_api_tasks_creates_sheet_task(tmp_path: Path, monkeypatch):
    api = InMemorySheetsAPI(OWNER_ROWS)
    sidecar = SQLiteStore(tmp_path / "sheet-api.db", seed_demo=False)
    source = GoogleSheetsTaskSource(owner_settings(), sidecar, api=api)
    monkeypatch.setattr("app.main.get_task_source", lambda: source)
    from app.main import app

    client = TestClient(app)
    response = client.post("/api/tasks", json={"id": "T-100", "title": "从接口写入老板表", "source": "主App"})
    assert response.status_code == 200
    assert response.json()["title"] == "从接口写入老板表"
    assert api.values[-1][OWNER_SHEET_HEADERS.index("任务")] == "从接口写入老板表"
    current = client.get("/api/tasks/current").json()
    assert current["task"]["id"] == "T-001"
