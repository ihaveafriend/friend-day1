from __future__ import annotations

import json
import logging
from dataclasses import dataclass

import httpx

from app.config import Settings

logger = logging.getLogger(__name__)

VALID_INTENTS = {"dictate", "add_task", "add_memory"}

SYSTEM_PROMPT = """You are a fast voice-keyboard post-processor for Chinese and English speech.
Given a raw speech transcript, return ONLY a JSON object with keys:
- "cleaned_text": string. Remove spoken fillers (呃, 嗯, 那个, 就是说, um, uh) and add natural punctuation. Keep the speaker's exact meaning and tone. Do NOT invent content or translate.
- "intent": one of "dictate", "add_task", "add_memory".
  Be CONSERVATIVE:
  - Use "add_task" ONLY when the user explicitly asks to create a task or reminder (e.g., 加入任务, 加个任务, 建个任务, 添加到任务, 提醒我..., 记成任务).
  - Use "add_memory" ONLY when the user explicitly asks to save a memory/note (e.g., 存入记忆, 记进记忆库, 帮我记一下, 记一条记忆).
  - Use "dictate" for ALL normal chatting, replies, questions, or writing.
- "task_title": string. If intent == "add_task", extract the clean, concise task title with the command phrase (like 加入任务, 添加到任务, 帮我建个任务) stripped. Otherwise "".
- "memory_text": string. If intent == "add_memory", extract the clean memory content with the command phrase (like 存入记忆, 帮我记一下) stripped. Otherwise "".
"""


@dataclass
class IntentResult:
    cleaned_text: str
    intent: str = "dictate"
    task_title: str = ""
    memory_text: str = ""


async def analyze_transcript(
    settings: Settings,
    raw_text: str,
    fallback_cleaned: str,
) -> IntentResult:
    cleaned_fallback = fallback_cleaned.strip() or raw_text.strip()
    if not raw_text.strip() or not settings.groq_api_key:
        return IntentResult(cleaned_text=cleaned_fallback)

    headers = {
        "Authorization": f"Bearer {settings.groq_api_key}",
        "Content-Type": "application/json",
    }
    payload = {
        "model": settings.groq_llm_model,
        "temperature": 0,
        "max_tokens": 240,
        "reasoning_effort": "none",
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": raw_text.strip()},
        ],
    }

    try:
        async with httpx.AsyncClient(timeout=3.0) as client:
            response = await client.post(
                "https://api.groq.com/openai/v1/chat/completions",
                headers=headers,
                json=payload,
            )
            response.raise_for_status()
            data = response.json()
        content = str(data["choices"][0]["message"]["content"]).strip()
        parsed = json.loads(content)
        if not isinstance(parsed, dict):
            return IntentResult(cleaned_text=cleaned_fallback)

        cleaned = str(parsed.get("cleaned_text") or "").strip() or cleaned_fallback
        intent = str(parsed.get("intent") or "dictate").strip().lower()
        if intent not in VALID_INTENTS:
            intent = "dictate"

        task_title = str(parsed.get("task_title") or "").strip()
        memory_text = str(parsed.get("memory_text") or "").strip()

        if intent == "add_task" and not task_title:
            intent = "dictate"
        if intent == "add_memory" and not memory_text:
            intent = "dictate"

        return IntentResult(
            cleaned_text=cleaned,
            intent=intent,
            task_title=task_title if intent == "add_task" else "",
            memory_text=memory_text if intent == "add_memory" else "",
        )
    except Exception as exc:  # noqa: BLE001 — graceful fallback
        logger.warning("Groq intent analysis failed (%s); falling back to dictate", exc)
        return IntentResult(cleaned_text=cleaned_fallback)
