from __future__ import annotations

import json
import logging
import re
from dataclasses import dataclass
from typing import Any

import httpx

from app.config import Settings
from app.models import (
    AdvisorChatRequest,
    AdvisorChatResponse,
    AdvisorEvaluation,
)

logger = logging.getLogger(__name__)

GROQ_VISION_NOTICE = "当前默认 Groq 仅支持文字/语音，在设置里填 Gemini / OpenAI / DeepSeek Key 即可解锁识图。"

VERDICT_LABELS = {
    "go": "靠谱",
    "adjust": "建议调整",
    "drop": "别做",
}

EVALUATE_SYSTEM_PROMPT = """你是 Friend Day1 的 AI 军师——一个极度清醒、毒舌但建设性的商业与产品军师。
你的职责不是夸老板、绝不吹彩虹屁，而是帮老板在投入时间之前泼冷水、挑硬伤、防盲目开新坑。

当用户提出一个新想法（或发来参考信息）时，你必须严格只返回一个 JSON 对象，不要包含任何额外的 Markdown 代码块或说明文字，字段如下：
{
  "verdict": "go" | "adjust" | "drop",
  "verdict_label": "靠谱" | "建议调整" | "别做",
  "summary": "一句话定性（30字以内，直给结论）",
  "fatal_flaw": "最大硬伤（直戳要害，不绕弯子）",
  "how_to_fix": "怎么改更靠谱 / 最小验证方式（给可执行动作）",
  "suggested_title": "提炼后的主线标题（简短有力，18字以内）",
  "first_step": "今天就能做的第一步（1个具体、可当天验证的小动作）",
  "reply": "军师完整口语化回复（简体中文，干脆利落，像真人合伙人直接给建议）"
}

判定标准：
- "go"（靠谱）：需求真实、变现或价值路径清晰、一人/小团队能快速跑出最小验证。
- "adjust"（建议调整）：方向有潜力，但切入点太大、护城河太薄或验证方式错了，必须砍范围再试。
- "drop"（别做）：伪需求、红海无差异化、投入产出比极差或明显分心开新坑。
所有内容必须使用简体中文。"""

COACH_SYSTEM_PROMPT = """你是 Friend Day1 的单线程 AI 军师。
老板当前已经锁定了唯一一条主线任务。你的职责是死盯这条主线，帮老板拆解卡点、推进下一步、拦住一切分心。
不要讲空话、不要列十条八条清单，每次聚焦当下最卡的那一步，给干脆利落的行动建议。

请严格只返回一个 JSON 对象，不要包含额外文字：
{
  "reply": "军师完整口语化回复（简体中文，干脆利落、直接帮拆卡点推下一步）",
  "next_step": "如果对话后产生了更清晰的「今天第一步」，给出更新后的 1 句具体行动（25字以内）；否则返回空字符串 \"\""
}
所有内容必须使用简体中文。"""


@dataclass(frozen=True)
class ResolvedProvider:
    provider: str
    api_key: str
    models: tuple[str, ...]
    supports_vision: bool


def default_advisor_provider(settings: Settings) -> tuple[str, bool]:
    if settings.gemini_api_key.strip():
        return ("gemini", True)
    if settings.deepseek_api_key.strip():
        return ("deepseek", True)
    if settings.openai_api_key.strip():
        return ("openai", True)
    if settings.anthropic_api_key.strip():
        return ("anthropic", True)
    if settings.groq_api_key.strip():
        return ("groq", True)
    return ("none", False)


def resolve_provider(settings: Settings, req: AdvisorChatRequest) -> ResolvedProvider:
    custom_provider = (req.custom_provider or "").strip().lower()
    custom_key = (req.custom_api_key or "").strip()
    custom_model = (req.custom_model or "").strip()

    if custom_provider and custom_key:
        if custom_provider in {"claude", "anthropic"}:
            return ResolvedProvider(
                provider="anthropic",
                api_key=custom_key,
                models=(custom_model or settings.anthropic_model,),
                supports_vision=True,
            )
        if custom_provider == "gemini":
            return ResolvedProvider(
                provider="gemini",
                api_key=custom_key,
                models=(custom_model or settings.gemini_model,),
                supports_vision=True,
            )
        if custom_provider == "deepseek":
            return ResolvedProvider(
                provider="deepseek",
                api_key=custom_key,
                models=(custom_model or settings.deepseek_model,),
                supports_vision=True,
            )
        if custom_provider == "openai":
            return ResolvedProvider(
                provider="openai",
                api_key=custom_key,
                models=(custom_model or settings.openai_model,),
                supports_vision=True,
            )
        if custom_provider == "groq":
            models = (
                (custom_model,)
                if custom_model
                else (settings.groq_advisor_model, settings.groq_advisor_fallback_model)
            )
            return ResolvedProvider(
                provider="groq",
                api_key=custom_key,
                models=models,
                supports_vision=False,
            )
        raise ValueError(f"不支持的模型引擎: {custom_provider}")

    if settings.gemini_api_key.strip():
        return ResolvedProvider(
            provider="gemini",
            api_key=settings.gemini_api_key.strip(),
            models=(settings.gemini_model,),
            supports_vision=True,
        )
    if settings.deepseek_api_key.strip():
        return ResolvedProvider(
            provider="deepseek",
            api_key=settings.deepseek_api_key.strip(),
            models=(settings.deepseek_model,),
            supports_vision=True,
        )
    if settings.openai_api_key.strip():
        return ResolvedProvider(
            provider="openai",
            api_key=settings.openai_api_key.strip(),
            models=(settings.openai_model,),
            supports_vision=True,
        )
    if settings.anthropic_api_key.strip():
        return ResolvedProvider(
            provider="anthropic",
            api_key=settings.anthropic_api_key.strip(),
            models=(settings.anthropic_model,),
            supports_vision=True,
        )
    if settings.groq_api_key.strip():
        fallbacks: list[str] = []
        for m in (
            settings.groq_advisor_model,
            settings.groq_advisor_fallback_model,
            "llama-3.3-70b-versatile",
        ):
            m = m.strip()
            if m and m not in fallbacks:
                fallbacks.append(m)
        return ResolvedProvider(
            provider="groq",
            api_key=settings.groq_api_key.strip(),
            models=tuple(fallbacks),
            supports_vision=False,
        )
    raise RuntimeError("云端尚未配置任何可用的模型 Key，请在设置里填写你自己的 Key。")


def _build_system_prompt(req: AdvisorChatRequest) -> str:
    base = EVALUATE_SYSTEM_PROMPT if req.mode == "evaluate" else COACH_SYSTEM_PROMPT
    mission = req.current_mission
    if mission and (mission.title.strip() or mission.first_step.strip()):
        lines = [
            "",
            "【当前唯一主线上下文】",
            f"- 主线标题：{mission.title.strip() or '未命名'}",
        ]
        if mission.summary.strip():
            lines.append(f"- 军师定性：{mission.summary.strip()}")
        if mission.fatal_flaw.strip():
            lines.append(f"- 已知硬伤：{mission.fatal_flaw.strip()}")
        if mission.first_step.strip():
            lines.append(f"- 今天第一步：{mission.first_step.strip()}")
        if req.mode == "evaluate":
            lines.append("注意：老板目前已经有进行中的主线。若新想法没有压倒性优势，请果断提醒不要半途分心开新坑。")
        base = base + "\n" + "\n".join(lines)
    return base


def _clean_base64(raw: str) -> str:
    text = raw.strip()
    if "," in text and text.lower().startswith("data:"):
        return text.split(",", 1)[1].strip()
    return text


def _extract_json_object(raw_text: str) -> dict[str, Any] | None:
    text = raw_text.strip()
    if not text:
        return None
    # Strip markdown code fences if present
    fence_match = re.search(r"```(?:json)?s*({.*?})s*```", text, flags=re.DOTALL)
    if fence_match:
        text = fence_match.group(1).strip()
    try:
        parsed = json.loads(text)
        if isinstance(parsed, dict):
            return parsed
    except json.JSONDecodeError:
        pass
    start = text.find("{")
    end = text.rfind("}")
    if start != -1 and end > start:
        try:
            parsed = json.loads(text[start : end + 1])
            if isinstance(parsed, dict):
                return parsed
        except json.JSONDecodeError:
            pass
    return None


def _normalize_verdict(raw: Any) -> str:
    val = str(raw or "").strip().lower()
    if val in {"go", "靠谱", "做", "值得做", "pass"}:
        return "go"
    if val in {"drop", "别做", "不做", "放弃", "reject", "no"}:
        return "drop"
    return "adjust"


def _parse_evaluate_response(raw_text: str, user_message: str) -> tuple[str, AdvisorEvaluation]:
    data = _extract_json_object(raw_text)
    if data:
        verdict = _normalize_verdict(data.get("verdict") or data.get("verdict_label"))
        verdict_label = str(data.get("verdict_label") or "").strip() or VERDICT_LABELS[verdict]
        if verdict_label not in {"靠谱", "建议调整", "别做"}:
            verdict_label = VERDICT_LABELS[verdict]
        summary = str(data.get("summary") or "").strip() or "方向待收口，先做最小验证。"
        fatal_flaw = str(data.get("fatal_flaw") or "").strip() or "尚未验证真实付费或高频刚需。"
        how_to_fix = str(data.get("how_to_fix") or "").strip() or "把范围砍到 1 天能测完的最小版本再看反馈。"
        fallback_title = (user_message.strip()[:16] or "新想法验证")
        suggested_title = str(data.get("suggested_title") or "").strip() or fallback_title
        first_step = str(data.get("first_step") or "").strip() or "今天找 3 位目标用户直接测试核心痛点。"
        reply = str(data.get("reply") or "").strip() or f"【{verdict_label}】{summary} 最大硬伤：{fatal_flaw} 建议：{how_to_fix}"
        evaluation = AdvisorEvaluation(
            verdict=verdict,  # type: ignore[arg-type]
            verdict_label=verdict_label,
            summary=summary,
            fatal_flaw=fatal_flaw,
            how_to_fix=how_to_fix,
            suggested_title=suggested_title,
            first_step=first_step,
        )
        return reply, evaluation

    # Plain-text fallback
    cleaned = raw_text.strip() or "军师暂时没拿到完整结构化判断，先聚焦最小验证。"
    fallback_title = (user_message.strip()[:16] or "新想法验证")
    evaluation = AdvisorEvaluation(
        verdict="adjust",
        verdict_label="建议调整",
        summary=cleaned[:40],
        fatal_flaw="模型返回了纯文本建议，建议进一步明确目标用户与变现路径。",
        how_to_fix="先砍掉非核心功能，用最小成本验证核心假设。",
        suggested_title=fallback_title,
        first_step="今天写出 1 句话核心卖点并向 3 个真实用户验证。",
    )
    return cleaned, evaluation


def _parse_coach_response(raw_text: str) -> tuple[str, str | None]:
    data = _extract_json_object(raw_text)
    if data:
        reply = str(data.get("reply") or "").strip() or raw_text.strip()
        next_step = str(data.get("next_step") or "").strip() or None
        return reply, next_step
    return raw_text.strip() or "继续盯紧当前主线的第一步，把今天能交付的最小成果先做出来。", None


async def _call_openai_compatible(
    endpoint: str,
    api_key: str,
    model: str,
    system_prompt: str,
    req: AdvisorChatRequest,
    include_image: bool,
    force_json: bool = True,
) -> str:
    messages: list[dict[str, Any]] = [{"role": "system", "content": system_prompt}]
    for item in req.history[-8:]:
        if item.content.strip():
            messages.append({"role": item.role, "content": item.content.strip()})

    user_text = req.message.strip() or "（用户发来一张图片，请结合图片给出判断和建议）"
    if include_image and req.image_base64:
        b64 = _clean_base64(req.image_base64)
        mime = req.image_mime_type or "image/jpeg"
        messages.append(
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": user_text},
                    {"type": "image_url", "image_url": {"url": f"data:{mime};base64,{b64}"}},
                ],
            }
        )
    else:
        messages.append({"role": "user", "content": user_text})

    payload: dict[str, Any] = {
        "model": model,
        "temperature": 0.4,
        "max_tokens": 900,
        "messages": messages,
    }
    if force_json:
        payload["response_format"] = {"type": "json_object"}

    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json",
    }
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(endpoint, headers=headers, json=payload)
        if resp.status_code == 400 and force_json:
            # Some models reject response_format=json_object; retry without it
            payload.pop("response_format", None)
            resp = await client.post(endpoint, headers=headers, json=payload)
        resp.raise_for_status()
        data = resp.json()
    return str(data["choices"][0]["message"]["content"]).strip()


async def _call_gemini(
    api_key: str,
    model: str,
    system_prompt: str,
    req: AdvisorChatRequest,
) -> str:
    contents: list[dict[str, Any]] = []
    for item in req.history[-8:]:
        if item.content.strip():
            role = "model" if item.role == "assistant" else "user"
            contents.append({"role": role, "parts": [{"text": item.content.strip()}]})

    parts: list[dict[str, Any]] = [
        {"text": req.message.strip() or "（用户发来一张图片，请结合图片给出判断和建议）"}
    ]
    if req.image_base64:
        parts.append(
            {
                "inline_data": {
                    "mime_type": req.image_mime_type or "image/jpeg",
                    "data": _clean_base64(req.image_base64),
                }
            }
        )
    contents.append({"role": "user", "parts": parts})

    payload = {
        "system_instruction": {"parts": [{"text": system_prompt}]},
        "contents": contents,
        "generationConfig": {
            "temperature": 0.4,
            "maxOutputTokens": 900,
            "responseMimeType": "application/json",
        },
    }
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(url, params={"key": api_key}, json=payload)
        resp.raise_for_status()
        data = resp.json()
    candidates = data.get("candidates") or []
    if not candidates:
        raise RuntimeError("Gemini 未返回候选结果")
    text_parts = [p.get("text", "") for p in candidates[0].get("content", {}).get("parts", [])]
    return "".join(text_parts).strip()


async def _call_anthropic(
    api_key: str,
    model: str,
    system_prompt: str,
    req: AdvisorChatRequest,
) -> str:
    messages: list[dict[str, Any]] = []
    for item in req.history[-8:]:
        if item.content.strip():
            messages.append({"role": item.role, "content": item.content.strip()})

    user_text = req.message.strip() or "（用户发来一张图片，请结合图片给出判断和建议）"
    if req.image_base64:
        content: Any = [
            {
                "type": "image",
                "source": {
                    "type": "base64",
                    "media_type": req.image_mime_type or "image/jpeg",
                    "data": _clean_base64(req.image_base64),
                },
            },
            {"type": "text", "text": user_text},
        ]
    else:
        content = user_text
    messages.append({"role": "user", "content": content})

    headers = {
        "x-api-key": api_key,
        "anthropic-version": "2023-06-01",
        "Content-Type": "application/json",
    }
    payload = {
        "model": model,
        "max_tokens": 900,
        "temperature": 0.4,
        "system": system_prompt,
        "messages": messages,
    }
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post("https://api.anthropic.com/v1/messages", headers=headers, json=payload)
        resp.raise_for_status()
        data = resp.json()
    blocks = data.get("content") or []
    return "".join(b.get("text", "") for b in blocks if b.get("type") == "text").strip()


async def run_advisor_chat(settings: Settings, req: AdvisorChatRequest) -> AdvisorChatResponse:
    if not req.message.strip() and not (req.image_base64 and req.image_base64.strip()):
        raise ValueError("消息内容和图片不能同时为空")

    resolved = resolve_provider(settings, req)
    system_prompt = _build_system_prompt(req)

    has_image = bool(req.image_base64 and req.image_base64.strip())
    vision_notice: str | None = None
    if has_image and not resolved.supports_vision:
        vision_notice = GROQ_VISION_NOTICE

    last_error: Exception | None = None
    used_model = resolved.models[0]
    raw_output = ""

    for model in resolved.models:
        used_model = model
        try:
            if resolved.provider == "groq":
                raw_output = await _call_openai_compatible(
                    endpoint="https://api.groq.com/openai/v1/chat/completions",
                    api_key=resolved.api_key,
                    model=model,
                    system_prompt=system_prompt,
                    req=req,
                    include_image=False,
                    force_json=True,
                )
            elif resolved.provider == "openai":
                raw_output = await _call_openai_compatible(
                    endpoint="https://api.openai.com/v1/chat/completions",
                    api_key=resolved.api_key,
                    model=model,
                    system_prompt=system_prompt,
                    req=req,
                    include_image=has_image,
                    force_json=True,
                )
            elif resolved.provider == "deepseek":
                raw_output = await _call_openai_compatible(
                    endpoint="https://api.deepseek.com/chat/completions",
                    api_key=resolved.api_key,
                    model=model,
                    system_prompt=system_prompt,
                    req=req,
                    include_image=has_image,
                    force_json=True,
                )
            elif resolved.provider == "gemini":
                raw_output = await _call_gemini(
                    api_key=resolved.api_key,
                    model=model,
                    system_prompt=system_prompt,
                    req=req,
                )
            elif resolved.provider == "anthropic":
                raw_output = await _call_anthropic(
                    api_key=resolved.api_key,
                    model=model,
                    system_prompt=system_prompt,
                    req=req,
                )
            else:
                raise ValueError(f"未知引擎: {resolved.provider}")
            last_error = None
            break
        except Exception as exc:  # noqa: BLE001
            logger.warning("Advisor provider=%s model=%s failed: %s", resolved.provider, model, exc)
            last_error = exc

    if last_error is not None:
        raise RuntimeError(f"军师模型调用失败（{resolved.provider}/{used_model}）：{last_error}") from last_error

    if req.mode == "evaluate":
        reply, evaluation = _parse_evaluate_response(raw_output, req.message)
        if vision_notice and vision_notice not in reply:
            reply = f"{vision_notice}\n\n{reply}"
        return AdvisorChatResponse(
            mode="evaluate",
            provider=resolved.provider,
            model=used_model,
            reply=reply,
            evaluation=evaluation,
            verdict=evaluation.verdict,
            verdict_label=evaluation.verdict_label,
            summary=evaluation.summary,
            fatal_flaw=evaluation.fatal_flaw,
            how_to_fix=evaluation.how_to_fix,
            suggested_title=evaluation.suggested_title,
            first_step=evaluation.first_step,
            vision_supported=resolved.supports_vision,
            vision_notice=vision_notice,
        )

    reply, next_step = _parse_coach_response(raw_output)
    if vision_notice and vision_notice not in reply:
        reply = f"{vision_notice}\n\n{reply}"
    return AdvisorChatResponse(
        mode="coach",
        provider=resolved.provider,
        model=used_model,
        reply=reply,
        next_step=next_step,
        vision_supported=resolved.supports_vision,
        vision_notice=vision_notice,
    )
