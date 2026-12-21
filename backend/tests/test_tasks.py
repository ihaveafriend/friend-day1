def test_list_and_current_follow_locked_order(client):
    listed = client.get("/api/tasks").json()
    open_ids = [item["id"] for item in listed if item["status"] != "已完成"]
    assert open_ids[:3] == ["t_demo_001", "t_demo_003", "t_demo_006"]
    current = client.get("/api/tasks/current").json()
    assert current["task"]["id"] == "t_demo_001"


def test_complete_advances_to_next_task(client):
    done = client.post("/api/tasks/t_demo_001/complete")
    assert done.status_code == 200
    assert done.json()["status"] == "已完成"
    current = client.get("/api/tasks/current").json()
    assert current["task"]["id"] == "t_demo_003"


def test_skip_moves_to_end_of_same_priority(client):
    skipped = client.post("/api/tasks/t_demo_001/skip")
    assert skipped.status_code == 200
    current = client.get("/api/tasks/current").json()
    assert current["task"]["id"] == "t_demo_003"
    listed = client.get("/api/tasks").json()
    p0_ids = [item["id"] for item in listed if item["priority"] == "P0" and item["status"] != "已完成"]
    assert p0_ids == ["t_demo_003", "t_demo_006", "t_demo_001"]


def test_complete_missing_task_returns_404(client):
    response = client.post("/api/tasks/missing/complete")
    assert response.status_code == 404


def test_create_and_sync(client):
    created = client.post("/api/tasks", json={"id": "t_new", "title": "新增一条同步任务", "priority": "高"})
    assert created.status_code == 200
    assert created.json()["priority"] == "P0"
    synced = client.post(
        "/api/tasks/sync",
        json={"tasks": [{"id": "t_new", "title": "新增一条同步任务", "status": "未完成"}]},
    )
    assert synced.status_code == 200
    ids = [item["id"] for item in synced.json()["tasks"]]
    assert "t_new" in ids
