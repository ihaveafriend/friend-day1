from __future__ import annotations

import json

from app.web_search import build_search_query, should_search_web

FOLLOWUP = "你能不能先去网上查一下？你这个秒回答我都不信啊，你不得去查一下吗"
HISTORY = [
    {"role": "user", "content": "我想做军师给的油管AI赛道，不知道选哪个方向"},
    {"role": "assistant", "content": "给你挑三个最靠谱的：全AI视觉故事频道、科技/AI工具教程、个人搞钱实录。"},
]


def test_followup_triggers_search_with_previous_topic():
    assert should_search_web(FOLLOWUP, HISTORY) is True
    q = build_search_query(FOLLOWUP, HISTORY)
    assert "油管" in q or "YouTube" in q
    assert "不信" not in q and "查一下" not in q


def test_plain_chat_does_not_search():
    assert should_search_web("今天有点累，想歇会儿", []) is False


def _fake_llm(reply: str):
    async def fake_invoke(**kwargs):
        _fake_llm.last_system = kwargs.get("system_prompt", "")
        return json.dumps({"reply": reply, "card_prompt": "", "quick_options": []}, ensure_ascii=False), "fake"
    return fake_invoke


def _setup(monkeypatch, reply: str, results):
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    from app.config import get_settings
    get_settings.cache_clear()
    seen = {}

    async def fake_search(query: str, limit: int = 4, timeout: float = 6.0):
        seen["query"] = query
        return results

    monkeypatch.setattr("app.advisor._invoke_provider", _fake_llm(reply))
    monkeypatch.setattr("app.advisor.search_web_snippets", fake_search)
    return seen


RESULTS = [
    {"title": "AI短剧在YouTube上挖到第一桶金", "snippet": "要算好这两本账", "url": "https://example.com/a"},
    {"title": "00后女生运营油管月入1.3万美金", "snippet": "三个月出爆款", "url": "https://example.com/b"},
]


def test_chat_followup_returns_sources_and_removes_bluff(client, monkeypatch):
    seen = _setup(monkeypatch, "那我这就去网上认真查查。你稍等我几秒钟哈!", RESULTS)
    resp = client.post("/api/advisor/chat", json={"message": FOLLOWUP, "history": HISTORY})
    assert resp.status_code == 200
    body = resp.json()
    assert "油管" in seen["query"] or "YouTube" in seen["query"]
    assert len(body["search_sources"]) == 2
    assert body["search_sources"][0]["url"] == "https://example.com/a"
    assert body["searched"] is True
    assert "稍等" not in body["reply"] and "我这就去" not in body["reply"]
    assert "AI短剧" in body["reply"]
    assert [s["stage"] for s in body["steps"]] == ["memory", "search", "search_done"]
    assert "实时联网搜索结果" in _fake_llm.last_system


def test_chat_search_zero_results_is_honest(client, monkeypatch):
    _setup(monkeypatch, "你稍等我几秒，我去查一下哈。", [])
    body = client.post("/api/advisor/chat", json={"message": FOLLOWUP, "history": HISTORY}).json()
    assert body["search_sources"] == []
    assert "没拿到有效结果" in body["reply"]
    assert "稍等" not in body["reply"]


def _parse_sse(text: str):
    events = []
    for block in text.split("\n\n"):
        for line in block.splitlines():
            if line.startswith("data:"):
                events.append(json.loads(line[5:].strip()))
    return events


def test_stream_followup_emits_status_then_done(client, monkeypatch):
    _setup(monkeypatch, "刚查到的资料里，AI短剧和AI工具教程频道是普通人更容易起步的。", RESULTS)
    with client.stream("POST", "/api/advisor/chat/stream", json={"message": FOLLOWUP, "history": HISTORY}) as resp:
        assert resp.status_code == 200
        assert resp.headers["content-type"].startswith("text/event-stream")
        assert resp.headers.get("x-accel-buffering") == "no"
        text = "".join(resp.iter_text())
    events = _parse_sse(text)
    stages = [e["stage"] for e in events if e["type"] == "status"]
    assert stages == ["memory", "search", "search_done"]
    assert events[-1]["type"] == "done"
    payload = events[-1]["payload"]
    assert len(payload["search_sources"]) == 2
    assert "AI短剧" in payload["reply"]


def test_stream_without_search(client, monkeypatch):
    _setup(monkeypatch, "累了就歇会儿，明天再接着干。", RESULTS)
    resp = client.post("/api/advisor/chat/stream", json={"message": "今天有点累，想歇会儿"})
    events = _parse_sse(resp.text)
    assert [e["stage"] for e in events if e["type"] == "status"] == ["memory", "thinking"]
    assert events[-1]["payload"]["searched"] is False
