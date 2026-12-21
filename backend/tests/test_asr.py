from app.asr.cleanup import cleanup_transcript
from app.asr.intent import IntentResult


def test_cleanup_removes_fillers_and_adds_punctuation():
    raw = "那个呃明天上午十点把测试包发一下"
    cleaned = cleanup_transcript(raw)
    assert "呃" not in cleaned
    assert "那个" not in cleaned
    assert cleaned.endswith("。")


def test_asr_mock_fallback_without_api_key(client):
    response = client.post(
        "/api/asr/transcribe",
        files={"file": ("clip.m4a", b"fake-audio-bytes", "audio/mp4")},
    )
    assert response.status_code == 200
    payload = response.json()
    assert payload["mock"] is True
    assert payload["provider"] == "groq"
    assert payload["text"]
    assert payload["cleaned"] is True
    assert payload["intent"] == "dictate"
    assert payload["action_summary"] == ""


def test_asr_rejects_empty_audio(client):
    response = client.post(
        "/api/asr/transcribe",
        files={"file": ("clip.m4a", b"", "audio/mp4")},
    )
    assert response.status_code == 400


def test_asr_add_task_intent_inserts_task(client, monkeypatch):
    async def fake_groq(settings, audio_bytes, filename, content_type):
        return "明天下午三点提醒我回老王，加入任务"

    async def fake_analyze(settings, raw_text, fallback_cleaned):
        return IntentResult(
            cleaned_text="明天下午三点提醒我回老王，加入任务。",
            intent="add_task",
            task_title="明天下午三点回老王",
        )

    monkeypatch.setenv("GROQ_API_KEY", "test-key")
    from app.config import get_settings

    get_settings.cache_clear()
    monkeypatch.setattr("app.asr.router._groq", fake_groq)
    monkeypatch.setattr("app.asr.router.analyze_transcript", fake_analyze)

    response = client.post(
        "/api/asr/transcribe",
        files={"file": ("clip.m4a", b"real-audio-bytes", "audio/mp4")},
        data={"detect_intent": "true"},
    )
    assert response.status_code == 200
    payload = response.json()
    assert payload["intent"] == "add_task"
    assert payload["created_task_id"]
    assert "明天下午三点回老王" in payload["action_summary"]

    tasks = client.get("/api/tasks").json()
    assert any(t["id"] == payload["created_task_id"] and t["title"] == "明天下午三点回老王" for t in tasks)


def test_asr_add_memory_intent_inserts_memory(client, monkeypatch):
    async def fake_groq(settings, audio_bytes, filename, content_type):
        return "帮我记一下老王报价是八千块"

    async def fake_analyze(settings, raw_text, fallback_cleaned):
        return IntentResult(
            cleaned_text="帮我记一下老王报价是八千块。",
            intent="add_memory",
            memory_text="老王报价是八千块",
        )

    monkeypatch.setenv("GROQ_API_KEY", "test-key")
    from app.config import get_settings

    get_settings.cache_clear()
    monkeypatch.setattr("app.asr.router._groq", fake_groq)
    monkeypatch.setattr("app.asr.router.analyze_transcript", fake_analyze)

    response = client.post(
        "/api/asr/transcribe",
        files={"file": ("clip.m4a", b"real-audio-bytes", "audio/mp4")},
        data={"detect_intent": "true"},
    )
    assert response.status_code == 200
    payload = response.json()
    assert payload["intent"] == "add_memory"
    assert payload["created_memory_id"]
    assert "老王报价是八千块" in payload["action_summary"]

    memories = client.get("/api/memories").json()
    assert any(m["id"] == payload["created_memory_id"] for m in memories)
