from __future__ import annotations

import logging
from dataclasses import dataclass

import httpx

from app.asr.cleanup import cleanup_transcript
from app.asr.intent import analyze_transcript
from app.config import Settings
from app.models import ASRResponse

logger = logging.getLogger(__name__)

MOCK_TEXT = "这是一段本地开发用的模拟转写结果，请配置云端语音密钥后获得真实识别。"


@dataclass
class TranscriptionOutput:
    response: ASRResponse
    task_title: str = ""
    memory_text: str = ""


def provider_ready(settings: Settings) -> bool:
    provider = settings.asr_provider.lower().strip()
    if provider == "groq":
        return bool(settings.groq_api_key)
    if provider == "deepgram":
        return bool(settings.deepgram_api_key)
    if provider == "bailian":
        return bool(settings.bailian_api_key)
    return False


async def transcribe_audio(
    settings: Settings,
    audio_bytes: bytes,
    filename: str = "audio.m4a",
    content_type: str = "audio/mp4",
    cleanup: bool | None = None,
    detect_intent: bool = True,
) -> TranscriptionOutput:
    provider = settings.asr_provider.lower().strip() or "groq"
    do_cleanup = settings.asr_cleanup if cleanup is None else cleanup
    mock = False
    raw = ""

    try:
        if provider == "groq" and settings.groq_api_key:
            raw = await _groq(settings, audio_bytes, filename, content_type)
        elif provider == "deepgram" and settings.deepgram_api_key:
            raw = await _deepgram(settings, audio_bytes, content_type)
        elif provider == "bailian" and settings.bailian_api_key:
            raw = await _bailian(settings, audio_bytes, filename, content_type)
        else:
            mock = True
            raw = MOCK_TEXT
    except Exception as exc:  # noqa: BLE001 — degrade to mock for local/dev
        logger.warning("ASR provider %s failed (%s); using mock transcript", provider, exc)
        mock = True
        raw = MOCK_TEXT

    fallback_text = cleanup_transcript(raw) if do_cleanup else raw.strip()
    intent = "dictate"
    task_title = ""
    memory_text = ""
    final_text = fallback_text

    if detect_intent and not mock and raw.strip():
        analyzed = await analyze_transcript(settings, raw, fallback_text)
        final_text = analyzed.cleaned_text if do_cleanup else raw.strip()
        intent = analyzed.intent
        task_title = analyzed.task_title
        memory_text = analyzed.memory_text

    resp = ASRResponse(
        text=final_text,
        raw_text=raw,
        provider=provider,
        cleaned=do_cleanup,
        mock=mock,
        intent=intent,
    )
    return TranscriptionOutput(response=resp, task_title=task_title, memory_text=memory_text)


async def _groq(settings: Settings, audio_bytes: bytes, filename: str, content_type: str) -> str:
    headers = {"Authorization": f"Bearer {settings.groq_api_key}"}
    files = {"file": (filename, audio_bytes, content_type)}
    data = {"model": settings.groq_asr_model, "language": "zh"}
    async with httpx.AsyncClient(timeout=60) as client:
        response = await client.post(
            "https://api.groq.com/openai/v1/audio/transcriptions",
            headers=headers,
            files=files,
            data=data,
        )
        response.raise_for_status()
        payload = response.json()
    return str(payload.get("text") or "").strip()


async def _deepgram(settings: Settings, audio_bytes: bytes, content_type: str) -> str:
    headers = {
        "Authorization": f"Token {settings.deepgram_api_key}",
        "Content-Type": content_type or "audio/mp4",
    }
    params = {"model": settings.deepgram_asr_model, "language": "zh", "punctuate": "true"}
    async with httpx.AsyncClient(timeout=60) as client:
        response = await client.post(
            "https://api.deepgram.com/v1/listen",
            headers=headers,
            params=params,
            content=audio_bytes,
        )
        response.raise_for_status()
        payload = response.json()
    try:
        return str(payload["results"]["channels"][0]["alternatives"][0]["transcript"]).strip()
    except (KeyError, IndexError, TypeError):
        return ""


async def _bailian(settings: Settings, audio_bytes: bytes, filename: str, content_type: str) -> str:
    headers = {"Authorization": f"Bearer {settings.bailian_api_key}"}
    files = {"file": (filename, audio_bytes, content_type)}
    data = {"model": settings.bailian_asr_model}
    async with httpx.AsyncClient(timeout=60) as client:
        response = await client.post(
            "https://dashscope.aliyuncs.com/api/v1/services/audio/asr/transcription",
            headers=headers,
            files=files,
            data=data,
        )
        response.raise_for_status()
        payload = response.json()
    output = payload.get("output") or {}
    if isinstance(output, dict):
        text = output.get("text") or output.get("transcription") or ""
        if text:
            return str(text).strip()
    return str(payload.get("text") or "").strip()
