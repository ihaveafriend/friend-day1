import json
from unittest.mock import AsyncMock, patch

from app import advisor


def test_advisor_evaluate_structured_json(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "gsk_test_key")
    from app.config import get_settings
    get_settings.cache_clear()

    fake_json = json.dumps(
        {
            "verdict": "adjust",
            "verdict_label": "建议调整",
            "summary": "方向对但盘子太大，先砍到单一场景。",
            "fatal_flaw": "同时做五个功能，一人团队根本推不动获客。",
            "how_to_fix": "只保留核心单点功能，48小时内拉 5 个种子用户试用。",
            "suggested_title": "单点 MVP 48小时验证",
            "first_step": "今天写完 1 页落地页并私信 5 个潜在用户。",
            "reply": "想法本身有需求，但你摊子铺太大了。先砍掉四个次要功能，今天直接做单点验证。",
        },
        ensure_ascii=False,
    )

    with patch.object(advisor, "_call_openai_compatible", new=AsyncMock(return_value=fake_json)):
        resp = client.post(
            "/api/advisor/chat",
            json={
                "mode": "evaluate",
                "message": "我想做一个集笔记、日历、社交、播客于一体的超级 App",
            },
        )
    assert resp.status_code == 200
    data = resp.json()
    assert data["provider"] == "groq"
    assert data["verdict"] == "adjust"
    assert data["verdict_label"] == "建议调整"
    assert data["evaluation"]["suggested_title"] == "单点 MVP 48小时验证"
    assert data["first_step"] == "今天写完 1 页落地页并私信 5 个潜在用户。"
    assert data["vision_supported"] is False
    assert data["vision_notice"] is None


def test_advisor_evaluate_vision_notice_on_groq(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "gsk_test_key")
    from app.config import get_settings
    get_settings.cache_clear()

    fake_json = json.dumps(
        {
            "verdict": "go",
            "verdict_label": "靠谱",
            "summary": "切口够小，可以直接干。",
            "fatal_flaw": "冷启动流量需要靠自己内容带。",
            "how_to_fix": "边做边在 X 公开构建。",
            "suggested_title": "独立单线程军师 App",
            "first_step": "今天发第一版内测包给 3 个朋友试。",
            "reply": "这个切口很清晰，直接开干。",
        },
        ensure_ascii=False,
    )

    with patch.object(advisor, "_call_openai_compatible", new=AsyncMock(return_value=fake_json)):
        resp = client.post(
            "/api/advisor/chat",
            json={
                "mode": "evaluate",
                "message": "帮我看看这个界面想法",
                "image_base64": "aGVsbG8=",
            },
        )
    assert resp.status_code == 200
    data = resp.json()
    assert data["vision_supported"] is False
    assert "Groq" in (data["vision_notice"] or "")
    assert "Groq" in data["reply"]


def test_advisor_coach_with_custom_gemini_and_fallback(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "gsk_test_key")
    from app.config import get_settings
    get_settings.cache_clear()

    fake_coach = json.dumps(
        {
            "reply": "别纠结完美 UI，先把核心录音转写跑通发包。",
            "next_step": "今天 18:00 前把 v0.4 传上 TestFlight",
        },
        ensure_ascii=False,
    )

    with patch.object(advisor, "_call_gemini", new=AsyncMock(return_value=fake_coach)) as mock_gemini:
        resp = client.post(
            "/api/advisor/chat",
            json={
                "mode": "coach",
                "message": "我现在卡在配色微调",
                "image_base64": "aGVsbG8=",
                "current_mission": {
                    "title": "Friend Day1 v0.4 上线",
                    "first_step": "完成核心界面",
                },
                "custom_provider": "gemini",
                "custom_api_key": "fake_user_gemini_key",
            },
        )
    assert resp.status_code == 200
    assert mock_gemini.await_count == 1
    data = resp.json()
    assert data["provider"] == "gemini"
    assert data["vision_supported"] is True
    assert data["vision_notice"] is None
    assert data["next_step"] == "今天 18:00 前把 v0.4 传上 TestFlight"


def test_advisor_groq_model_fallback(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "gsk_test_key")
    from app.config import get_settings
    get_settings.cache_clear()

    calls = []

    async def fake_call(endpoint, api_key, model, system_prompt, req, include_image, force_json=True):
        calls.append(model)
        if len(calls) == 1:
            raise RuntimeError("primary overloaded")
        return json.dumps({"reply": "已自动降级到备用模型继续推进。", "next_step": ""}, ensure_ascii=False)

    with patch.object(advisor, "_call_openai_compatible", new=fake_call):
        resp = client.post(
            "/api/advisor/chat",
            json={"mode": "coach", "message": "继续推进"},
        )
    assert resp.status_code == 200
    assert len(calls) == 2
    assert calls[0] == "openai/gpt-oss-120b"
    assert calls[1] == "qwen/qwen3.8-27b"
    assert resp.json()["model"] == "qwen/qwen3.8-27b"


def test_advisor_empty_message_rejected(client):
    resp = client.post("/api/advisor/chat", json={"mode": "evaluate", "message": "   "})
    assert resp.status_code == 400


def test_advisor_plain_text_fallback(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "gsk_test_key")
    from app.config import get_settings
    get_settings.cache_clear()

    with patch.object(advisor, "_call_openai_compatible", new=AsyncMock(return_value="别做大而全，先验证核心付费点。")):
        resp = client.post(
            "/api/advisor/chat",
            json={"mode": "evaluate", "message": "做一个全能效率工具"},
        )
    assert resp.status_code == 200
    data = resp.json()
    assert data["verdict"] == "adjust"
    assert "验证核心付费点" in data["reply"]
