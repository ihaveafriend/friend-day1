from __future__ import annotations

import json
from app import advisor


def test_advisor_chat_structured_with_quick_options(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "test-groq-key")

    async def fake_invoke(**kwargs):
        return (
            json.dumps(
                {
                    "reply": "听着挺酷，但现在有点太泛了。咱先切一个小口子试试？",
                    "card_prompt": "想先切哪个方向？",
                    "quick_options": [
                        {"label": "客服多 Agent 协作", "prompt": "先聊聊客服多 Agent 协作", "kind": "angle"},
                        {"label": "学生作业辅导", "prompt": "先聊聊学生作业辅导", "kind": "angle"},
                        {"label": "我暂时还没新想法", "prompt": "我暂时还没新想法", "kind": "digest"},
                    ],
                    "suggested_first_step": "挑 1 个细分场景写 3 句卖点",
                    "suggested_mission": {
                        "title": "细分场景 AI 协作工具",
                        "first_step": "挑 1 个细分场景写 3 句卖点",
                        "summary": "先切单一付费场景做最小验证",
                    },
                },
                ensure_ascii=False,
            ),
            "openai/gpt-oss-120b",
        )

    monkeypatch.setattr(advisor, "_invoke_provider", fake_invoke)

    resp = client.post(
        "/api/advisor/chat",
        json={"mode": "evaluate", "message": "我想做一个 agent 聊天室"},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["provider"] == "groq"
    assert data["reply"]
    assert data["card_prompt"] == "想先切哪个方向？"
    assert 2 <= len(data["quick_options"]) <= 3
    assert all("暂时还没新想法" not in opt["label"] for opt in data["quick_options"])
    assert data["suggested_mission"]["title"] == "细分场景 AI 协作工具"
    assert data["suggested_first_step"] == "挑 1 个细分场景写 3 句卖点"


def test_advisor_chat_markdown_fence_and_active_mission_pullback(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "test-groq-key")

    async def fake_invoke(**kwargs):
        fenced = (
            "```json\n"
            + json.dumps(
                {
                    "reply": "新点子先记着不丢，咱先把眼前那一步干完再看新的？",
                    "card_prompt": "下一步先动哪一块？",
                    "quick_options": [
                        {"label": "先把今天这步做完", "prompt": "好，我先把今天这步干完", "kind": "step"},
                        {"label": "把这步拆成5分钟", "prompt": "帮我拆成5分钟能干完的小步", "kind": "step"},
                    ],
                    "suggested_first_step": "写出 3 句客服场景卖点",
                    "suggested_mission": {
                        "title": "AI 写小说",
                        "first_step": "随便写写",
                        "summary": "不应替换",
                    },
                },
                ensure_ascii=False,
            )
            + "\n```"
        )
        return fenced, "openai/gpt-oss-120b"

    monkeypatch.setattr(advisor, "_invoke_provider", fake_invoke)

    resp = client.post(
        "/api/advisor/chat",
        json={
            "mode": "coach",
            "message": "我想换个新坑，做个 AI 写小说的",
            "active_mission": {
                "title": "细分场景 AI 协作工具",
                "first_step": "挑 1 个细分场景写 3 句卖点",
            },
        },
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["suggested_mission"] is None
    assert 2 <= len(data["quick_options"]) <= 3
    assert "新点子" in data["reply"]


def test_advisor_chat_plain_text_fallback_and_digest(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "test-groq-key")

    async def fake_invoke(**kwargs):
        return "没事，先歇两分钟喝口水，咱不着急。", "qwen/qwen3.8-27b"

    monkeypatch.setattr(advisor, "_invoke_provider", fake_invoke)

    resp = client.post(
        "/api/advisor/chat",
        json={"mode": "evaluate", "message": "我暂时还没新想法"},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["reply"]
    assert data["card_prompt"] == ""
    assert data["quick_options"] == []


def test_advisor_nudges_structured_and_fallback(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "test-groq-key")

    async def fake_invoke(**kwargs):
        return (
            json.dumps(
                {
                    "nudges": [
                        {"title": f"整点敲门{i}", "body": f"第{i}小时轻提醒：先把卖点草稿写出来，不求完美。"}
                        for i in range(1, 11)
                    ]
                },
                ensure_ascii=False,
            ),
            "openai/gpt-oss-120b",
        )

    monkeypatch.setattr(advisor, "_invoke_provider", fake_invoke)

    resp = client.post(
        "/api/advisor/nudges",
        json={
            "mission_title": "细分场景 AI 协作工具",
            "first_step": "挑 1 个细分场景写 3 句卖点",
            "advisor_name": "老陈军师",
            "count": 10,
        },
    )
    assert resp.status_code == 200
    data = resp.json()
    assert len(data["nudges"]) == 10
    assert len({n["body"] for n in data["nudges"]}) == 10

    # Fallback when provider raises
    async def broken_invoke(**kwargs):
        raise RuntimeError("upstream timeout")

    monkeypatch.setattr(advisor, "_invoke_provider", broken_invoke)
    resp2 = client.post(
        "/api/advisor/nudges",
        json={
            "mission_title": "细分场景 AI 协作工具",
            "first_step": "挑 1 个细分场景写 3 句卖点",
            "count": 10,
        },
    )
    assert resp2.status_code == 200
    data2 = resp2.json()
    assert data2["provider"] == "local-fallback"
    assert len(data2["nudges"]) >= 8
    assert len({n["body"] for n in data2["nudges"]}) >= 8


def test_advisor_chat_empty_quick_options_stays_empty(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "test-groq-key")

    async def fake_invoke(**kwargs):
        return (
            json.dumps(
                {
                    "reply": "Agent 互联最关键的是先定协议和身份，互通比单个 Agent 聪明更难。你更关心哪一块？",
                    "card_prompt": "",
                    "quick_options": [],
                    "suggested_first_step": None,
                    "suggested_mission": None,
                },
                ensure_ascii=False,
            ),
            "openai/gpt-oss-120b",
        )

    monkeypatch.setattr(advisor, "_invoke_provider", fake_invoke)
    resp = client.post("/api/advisor/chat", json={"mode": "evaluate", "message": "帮我聊聊 Agent 互联"})
    assert resp.status_code == 200
    data = resp.json()
    assert data["card_prompt"] == ""
    assert data["quick_options"] == []
