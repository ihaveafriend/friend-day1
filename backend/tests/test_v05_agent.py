from __future__ import annotations

import json


def test_health_reports_v050(client):
    resp = client.get("/health")
    assert resp.status_code == 200
    assert resp.json()["version"] == "0.5.1"


def test_v05_memories_crud_slim_and_batch_delete(client):
    # Create with v0.5 {category, fact}
    r1 = client.post("/api/memories", json={"category": "profile", "fact": "虚构用户喜欢周末在花园种花"})
    assert r1.status_code == 200
    m1 = r1.json()
    assert m1["category"] == "profile"
    assert m1["fact"] == "虚构用户喜欢周末在花园种花"

    # Create duplicate for slim test
    r2 = client.post("/api/memories", json={"category": "profile", "fact": "虚构用户喜欢周末在花园种花"})
    assert r2.status_code == 200
    m2 = r2.json()

    # Patch update
    upd = client.patch(f"/api/memories/{m1['id']}", json={"fact": "虚构用户喜欢周末在花园种花并制作花草茶", "category": "profile"})
    assert upd.status_code == 200
    assert "花草茶" in upd.json()["fact"]

    # Slim should flag m2 (substring/overlap) and NEVER delete on its own
    slim = client.post("/api/memories/slim")
    assert slim.status_code == 200
    data = slim.json()
    assert data["total_checked"] == 2
    assert any(c["id"] == m2["id"] for c in data["candidates"])
    assert len(client.get("/api/memories").json()) == 2

    # User-confirmed batch delete
    bd = client.post("/api/memories/batch-delete", json={"ids": [m2["id"]]})
    assert bd.status_code == 200
    assert bd.json()["deleted_count"] == 1
    assert len(client.get("/api/memories").json()) == 1


def test_small_tasks_lifecycle(client):
    assert client.get("/api/small-tasks").json() == []
    c1 = client.post("/api/small-tasks", json={"title": "下午给物业交水电费"})
    assert c1.status_code == 200
    t1 = c1.json()
    assert t1["done"] is False

    c2 = client.post("/api/small-tasks", json={"title": "回老王微信"})
    assert c2.status_code == 200

    p1 = client.patch(f"/api/small-tasks/{t1['id']}", json={"done": True})
    assert p1.status_code == 200
    assert p1.json()["done"] is True
    assert p1.json()["done_at"] is not None

    cleared = client.post("/api/small-tasks/clear-done")
    assert cleared.status_code == 200
    assert cleared.json()["cleared_count"] == 1

    remaining = client.get("/api/small-tasks").json()
    assert len(remaining) == 1
    assert remaining[0]["title"] == "回老王微信"


def test_knowledge_and_intel_endpoints(client, monkeypatch):
    k = client.post(
        "/api/knowledge",
        json={
            "category": "money_directions",
            "sub_topic": "YouTube",
            "tier": "L0",
            "title": "YouTube 收益怎么算",
            "full_text": "欧美科技赛道 RPM 高达 $15。",
            "images": ["https://day1.richlife.top/media/x/demo_0.jpg"],
            "source_url": "https://x.com/Ihaveafriend0/status/1",
        },
    )
    assert k.status_code == 200
    listed = client.get("/api/knowledge?category=money_directions&q=RPM").json()
    assert len(listed) == 1
    assert listed[0]["images"] == ["https://day1.richlife.top/media/x/demo_0.jpg"]

    async def fake_search(query: str, limit: int = 4, timeout: float = 6.0):
        return [{"title": "YouTube RPM 2026 实测", "snippet": "AI 工具评测频道 RPM 达 $18", "url": "https://example.com/yt"}]

    monkeypatch.setattr("app.advisor.search_web_snippets", fake_search)
    scout = client.post("/api/intel/scout", json={"topic": "YouTube 变现"})
    assert scout.status_code == 200
    assert scout.json()["topic"] == "YouTube 变现"
    assert len(client.get("/api/intel").json()) == 1


def test_coach_auto_captures_memory_and_small_task(client, monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    from app.config import get_settings
    get_settings.cache_clear()

    async def fake_invoke(**kwargs):
        payload = {
            "reply": "听起来你已经在跨境上有实操经验了，小事我也顺手帮你记进清空箱了。",
            "card_prompt": "",
            "quick_options": [],
            "suggested_first_step": None,
            "suggested_mission": None,
            "new_memories": [{"category": "profile", "fact": "有跨境电商实操经验"}],
            "new_small_task": "晚上给供应商发对账单",
        }
        return json.dumps(payload, ensure_ascii=False), "gemini-3.5-flash-lite"

    async def fake_search(query: str, limit: int = 3, timeout: float = 5.0):
        return []

    monkeypatch.setattr("app.advisor._invoke_provider", fake_invoke)
    monkeypatch.setattr("app.advisor.search_web_snippets", fake_search)

    resp = client.post("/api/advisor/chat", json={"message": "我之前做过跨境，顺手帮我记一下晚上给供应商发对账单"})
    assert resp.status_code == 200
    body = resp.json()
    assert body["quick_options"] == []
    assert "有跨境电商实操经验" in body["captured_memories"]
    assert body["captured_small_task"] == "晚上给供应商发对账单"
    assert len(client.get("/api/memories").json()) == 1
    assert len(client.get("/api/small-tasks").json()) == 1
