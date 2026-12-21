from app.asr.cleanup import cleanup_transcript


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


def test_asr_rejects_empty_audio(client):
    response = client.post(
        "/api/asr/transcribe",
        files={"file": ("clip.m4a", b"", "audio/mp4")},
    )
    assert response.status_code == 400
