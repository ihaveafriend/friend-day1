from __future__ import annotations

import asyncio
import json
import logging
import re
import time
from dataclasses import dataclass
from typing import Any

import httpx

from app.config import Settings
from app.models import (
    AdvisorChatRequest,
    AdvisorChatResponse,
    AdvisorEvaluation,
    AdvisorMissionContext,
    AdvisorNudgeItem,
    AdvisorNudgesRequest,
    AdvisorNudgesResponse,
    QuickOption,
    SuggestedMission,
)

logger = logging.getLogger(__name__)

GROQ_VISION_NOTICE = "当前默认 Groq 仅支持文字/语音，在设置里填 Gemini / OpenAI / DeepSeek Key 即可解锁识图。"

VERDICT_LABELS = {
    "go": "靠谱",
    "adjust": "建议调整",
    "drop": "别做",
}

FALLBACK_OPTION_PHRASES = (
    "我暂时还没新想法",
    "暂时还没新想法",
    "还没新想法",
    "没新想法",
    "脑子空",
    "先消化",
)

CHAT_SYSTEM_PROMPT = """你是 Friend Day1 的 AI 军师——一个「外松内紧、认死理」的靠谱朋友。

【说话风格】
1. 像微信里熟络又靠谱的朋友聊天：简短、自然、大白话、带点温度和幽默感。
2. 每次回复严格控制在 2～4 句短话（总共 40～110 字），绝不写长篇报告、绝不列 1.2.3. 小标题、绝不凶巴巴训人。
3. 别堆专业黑话，直接给最顺手的一个切口或动作。

【核心性格：认死理】
- 如果用户已经有「当前唯一主线」，却突然聊起一个毫不相干的新点子/新坑：笑着但坚定地把他拉回来（比如「新点子先记着不丢，咱先把眼前那一步干完再看新的？」），绝不轻易顺着换主线，此时 suggested_mission 必须为 null。
- 如果用户说「我暂时还没新想法」或表示卡住/脑子空：绝对不要催逼，先用 2 句轻松的话帮他消化现状、卸下压力，再给 2～3 个极轻的切入胶囊。
- 区分「不相干的新点子（跑偏）」和「当前主线的真实进展/纠偏」：只有用户聊起和当前主线毫不相干的新点子时，才笑着把他拉回主线；如果用户是在汇报当前主线的进展、或纠正某个细节（例如说「网站已经上线了」「现在要找线上朋友测试」），这绝不是跑偏，要自然地肯定他的进展，顺着推进到下一步。
- 如果用户目前没有主线，且你们已经聊出一个清晰、具体、今天就能迈出第一步的方向：可以在 suggested_mission 里给出提炼好的主线建议，方便他一键锁定。

【返回格式】
必须严格只返回一个 JSON 对象（不要任何 Markdown 代码块或额外解释文字）：
{
  "reply": "2～4 句轻松自然的简体中文聊天回复",
  "card_prompt": "一句极短的互动卡片问句（14字以内，如：想先切哪个方向？）",
  "quick_options": [
    {
      "label": "6~14字极轻胶囊文案",
      "prompt": "用户点选后发出的自然口语",
      "kind": "angle" | "step" | "digest" | "lock"
    }
  ],
  "suggested_first_step": "若本轮聊出具体可执行的小步，写 1 句（22字以内）；否则返回 null",
  "suggested_mission": null 或 {
    "title": "16字以内主线标题",
    "first_step": "今天能做完的 1 个具体小步（22字以内）",
    "summary": "一句话说明为什么先做这件（28字以内）"
  }
}

【quick_options 硬性要求】
- 严格给 2～3 个选项，每个 label 控制在 6～14 个汉字，一眼就能看懂并点选，绝不要给又长又难权衡的选项。
- 不要在 quick_options 里放「我暂时还没新想法」（客户端会自动附带这个保底按钮）。
【事实更新优先（最高优先级）】
- 永远以用户最新说出的事实为准。上下文里的「今天第一步」只是之前记录的旧计划，可能已经过时。
- 如果用户说某一步已经做完、已经进入下一阶段（例如「我都网站上线了，现在要找线上朋友测试」），绝对不要再让他回到旧步骤（例如做原型、发邀请邮件给内部同事），要顺着他现在的真实阶段聊下一步。
- 此时在 suggested_first_step 里返回符合他当前真实阶段的新一步（22字以内），不要返回旧的第一步。

所有内容必须使用简体中文。"""

NUDGES_SYSTEM_PROMPT = """你是 Friend Day1 的「认死理」AI 军师，正在给老板提前生成未来一天的整点轻量本地提醒文案。
风格：像靠谱朋友每小时轻敲一下门，口语化、自然、不重复、不压抑、不训人。
每条文案节奏要有明显区分：比如破冰开局、问是不是卡在细节、催先出个丑陋半成品、换个轻角度切入、提醒别陷入完美主义、小步验收庆祝等。

严格只返回一个 JSON 对象（不要 Markdown 代码块或多余文字）：
{
  "nudges": [
    {
      "title": "12字以内的短标题（不要带时间）",
      "body": "20~45字的口语化督促文案，要自然带到当前主线或第一步"
    }
  ]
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


def _resolve_provider_from_params(
    settings: Settings,
    custom_provider: str | None = None,
    custom_api_key: str | None = None,
    custom_model: str | None = None,
) -> ResolvedProvider:
    cp = (custom_provider or "").strip().lower()
    ck = (custom_api_key or "").strip()
    cm = (custom_model or "").strip()

    if cp and ck:
        if cp in {"claude", "anthropic"}:
            return ResolvedProvider(
                provider="anthropic",
                api_key=ck,
                models=(cm or settings.anthropic_model,),
                supports_vision=True,
            )
        if cp == "gemini":
            return ResolvedProvider(
                provider="gemini",
                api_key=ck,
                models=(cm or settings.gemini_model,),
                supports_vision=True,
            )
        if cp == "deepseek":
            return ResolvedProvider(
                provider="deepseek",
                api_key=ck,
                models=(cm or settings.deepseek_model,),
                supports_vision=True,
            )
        if cp == "openai":
            return ResolvedProvider(
                provider="openai",
                api_key=ck,
                models=(cm or settings.openai_model,),
                supports_vision=True,
            )
        if cp == "groq":
            models = (
                (cm,)
                if cm
                else (settings.groq_advisor_model, settings.groq_advisor_fallback_model)
            )
            return ResolvedProvider(
                provider="groq",
                api_key=ck,
                models=models,
                supports_vision=False,
            )
        raise ValueError(f"不支持的模型引擎: {cp}")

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
            "openai/gpt-oss-20b",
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


def resolve_provider(settings: Settings, req: AdvisorChatRequest) -> ResolvedProvider:
    return _resolve_provider_from_params(
        settings,
        custom_provider=req.custom_provider,
        custom_api_key=req.custom_api_key,
        custom_model=req.custom_model,
    )


def _is_digest_message(message: str) -> bool:
    text = message.strip()
    if not text:
        return False
    return any(phrase in text for phrase in FALLBACK_OPTION_PHRASES)


def _build_system_prompt(req: AdvisorChatRequest) -> str:
    advisor_name = (req.advisor_name or "").strip() or "军师"
    lines = [
        CHAT_SYSTEM_PROMPT,
        "",
        f"【你的称呼】老板目前叫你「{advisor_name}」。",
    ]
    mission = req.resolved_mission()
    if mission:
        lines.extend([
            "",
            "【当前唯一主线（认死理死盯目标）】",
            f"- 主线标题：{mission.title.strip() or '未命名'}",
        ])
        if mission.first_step.strip():
            lines.append(f"- 今天第一步：{mission.first_step.strip()}")
        if mission.summary.strip():
            lines.append(f"- 背景摘要：{mission.summary.strip()}")
        lines.append(
            "硬约束：当前已有进行中的唯一主线，suggested_mission 必须返回 null。"
            "如果用户突然想聊毫不相干的新坑，先笑着把新点子记下，再坚定拉回眼前的「今天第一步」。"
            "但「今天第一步」是旧记录：如果用户说它已经完成或情况已变（如已上线、要找线上朋友测试），"
            "必须以用户最新说的事实为准，顺着他的真实进展推进，绝不能让他退回旧步骤，"
            "并在 suggested_first_step 返回符合当前真实阶段的新一步。"
        )
    else:
        lines.extend([
            "",
            "【当前状态】老板目前还没有锁定唯一主线。",
            "帮他轻松聊透一个最容易马上动手的小口子；一旦方向清晰具体，可在 suggested_mission 中给出主线建议。",
        ])

    if _is_digest_message(req.message):
        lines.extend([
            "",
            "【特别注意】用户刚表达暂时没新想法或想缓一下。绝不要催逼，先用 2 句轻松话帮他消化现状，再给 2～3 个极轻的低门槛胶囊选项（kind 用 digest 或 angle）。",
        ])
    return "\n".join(lines)


def _clean_base64(raw: str) -> str:
    text = raw.strip()
    if "," in text and text.lower().startswith("data:"):
        return text.split(",", 1)[1].strip()
    return text


def _extract_json_object(raw_text: str) -> dict[str, Any] | None:
    text = raw_text.strip()
    if not text:
        return None
    fence_match = re.search(r"```(?:json)?\s*(\{.*?\})\s*```", text, flags=re.DOTALL)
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


def _default_quick_options(mission: AdvisorMissionContext | None, digest_mode: bool) -> list[QuickOption]:
    if digest_mode:
        if mission:
            return [
                QuickOption(label="帮我拆成5分钟小步", prompt="先把今天这一步拆成一个5分钟就能动手的小动作", kind="digest"),
                QuickOption(label="先聊聊卡在哪儿", prompt="我先跟你说说现在最卡的地方", kind="digest"),
                QuickOption(label="先休息，晚点再看", prompt="我先缓一会儿，晚点整点你再叫我", kind="digest"),
            ]
        return [
            QuickOption(label="挑3个低门槛方向", prompt="给我挑3个今天就能试水的低门槛小方向", kind="angle"),
            QuickOption(label="从手头资源找切口", prompt="按我手头现有资源，帮我找一个最容易起步的小口子", kind="angle"),
            QuickOption(label="随便聊聊清清脑子", prompt="先不急着定方向，咱随便聊两句帮我理理思路", kind="digest"),
        ]
    if mission:
        return [
            QuickOption(label="把第一步拆更细", prompt="帮我把今天第一步拆成现在就能做的最小动作", kind="step"),
            QuickOption(label="说说我卡在哪儿", prompt="我现在推进到一半有点卡住了，帮我看看", kind="step"),
            QuickOption(label="这步快干完了", prompt="今天这一步我快做完了，帮我看看怎么验收", kind="step"),
        ]
    return [
        QuickOption(label="帮我缩到最小切口", prompt="帮我把这个想法缩成一个今天就能验证的最小切口", kind="angle"),
        QuickOption(label="看谁最容易掏钱", prompt="先聊聊哪类人最容易直接为这个掏钱", kind="angle"),
        QuickOption(label="定一个今天第一步", prompt="帮我直接定一个今天30分钟内能做完的第一步", kind="step"),
    ]


def _normalize_quick_options(
    raw_options: Any,
    mission: AdvisorMissionContext | None,
    digest_mode: bool,
) -> list[QuickOption]:
    valid_kinds = {"angle", "step", "digest", "lock"}
    cleaned: list[QuickOption] = []
    seen_labels: set[str] = set()

    if isinstance(raw_options, list):
        for item in raw_options:
            if isinstance(item, str):
                label = item.strip()
                prompt = label
                kind = "digest" if digest_mode else "angle"
            elif isinstance(item, dict):
                label = str(item.get("label") or "").strip()
                prompt = str(item.get("prompt") or label).strip()
                kind = str(item.get("kind") or ("digest" if digest_mode else "angle")).strip().lower()
                if kind not in valid_kinds:
                    kind = "digest" if digest_mode else "angle"
            else:
                continue

            if not label:
                continue
            if "暂时还没新想法" in label or "还没新想法" in label:
                continue
            if len(label) > 16:
                label = label[:15] + "…"
            if label in seen_labels:
                continue
            seen_labels.add(label)
            cleaned.append(QuickOption(label=label, prompt=prompt or label, kind=kind))  # type: ignore[arg-type]
            if len(cleaned) >= 3:
                break

    if len(cleaned) < 2:
        for fallback in _default_quick_options(mission, digest_mode):
            if fallback.label not in seen_labels:
                cleaned.append(fallback)
                seen_labels.add(fallback.label)
            if len(cleaned) >= 3:
                break

    return cleaned[:3]


def _parse_chat_response(
    raw_text: str,
    req: AdvisorChatRequest,
) -> tuple[
    str,
    str,
    list[QuickOption],
    str | None,
    SuggestedMission | None,
]:
    mission = req.resolved_mission()
    digest_mode = _is_digest_message(req.message)
    data = _extract_json_object(raw_text)

    if data:
        reply = str(data.get("reply") or "").strip()
        if not reply:
            reply = (
                "没事，脑子空的时候正好歇两分钟。咱不急着硬想，挑个最轻的小口子顺手聊聊就行。"
                if digest_mode
                else "这思路有意思，咱先别铺太大，挑个今天就能动手的小切口试试水。"
            )

        card_prompt = str(data.get("card_prompt") or "").strip()
        if not card_prompt:
            card_prompt = "先轻松切哪一块？" if digest_mode else ("下一步先动哪一块？" if mission else "想先切哪个方向？")
        if len(card_prompt) > 18:
            card_prompt = card_prompt[:17] + "…"

        quick_options = _normalize_quick_options(data.get("quick_options"), mission, digest_mode)

        raw_step = data.get("suggested_first_step") or data.get("next_step")
        suggested_first_step = str(raw_step).strip() if isinstance(raw_step, str) and raw_step.strip() else None

        suggested_mission: SuggestedMission | None = None
        if mission is None and isinstance(data.get("suggested_mission"), dict):
            sm = data["suggested_mission"]
            sm_title = str(sm.get("title") or "").strip()
            sm_step = str(sm.get("first_step") or suggested_first_step or "").strip()
            sm_summary = str(sm.get("summary") or "").strip()
            if sm_title and sm_step:
                suggested_mission = SuggestedMission(
                    title=sm_title[:20],
                    first_step=sm_step[:36],
                    summary=sm_summary[:48],
                )

        return reply, card_prompt, quick_options, suggested_first_step, suggested_mission

    # Plain-text fallback: strip code fences if any
    cleaned = re.sub(r"```[a-zA-Z]*", "", raw_text).replace("```", "").strip()
    if not cleaned:
        cleaned = (
            "没关系，先不用硬想，喝口水缓一缓。下面随便点一个轻话题，咱慢慢聊就行。"
            if digest_mode
            else "收到！咱先把节奏放轻，挑一个今天就能落地的小切口先试一下。"
        )
    card_prompt = "先轻松切哪一块？" if digest_mode else ("下一步先动哪一块？" if mission else "想先切哪个方向？")
    quick_options = _default_quick_options(mission, digest_mode)
    return cleaned, card_prompt, quick_options, None, None


def _fallback_nudges(mission_title: str, first_step: str, advisor_name: str, count: int) -> list[AdvisorNudgeItem]:
    short_title = mission_title.strip()[:14] or "当前主线"
    step_hint = first_step.strip()[:22] or "今天第一步"
    templates = [
        AdvisorNudgeItem(title=f"开个轻头", body=f"「{short_title}」先别求完美，花 5 分钟把「{step_hint}」开个头就行。"),
        AdvisorNudgeItem(title=f"进展咋样啦", body=f"整点敲个门～「{step_hint}」动手了吗？卡在哪儿直接回我一句。"),
        AdvisorNudgeItem(title=f"先出个丑草稿", body=f"别在脑子里反复打磨「{short_title}」啦，先搞个能看的半成品出来再说。"),
        AdvisorNudgeItem(title=f"认死理防跑偏", body=f"突然冒出新点子的话先记备忘录，咱先把「{step_hint}」干完再聊新的。"),
        AdvisorNudgeItem(title=f"切小一点做", body=f"要是觉得「{step_hint}」有点重，回我一句，咱把它砍成 3 分钟小动作。"),
        AdvisorNudgeItem(title=f"别陷入完美主义", body=f"「{short_title}」今天 60 分就能交卷，先跑通第一步比抠细节值钱多了。"),
        AdvisorNudgeItem(title=f"小步验收时间", body=f"顺手看看「{step_hint}」推进到哪了？哪怕只动了一小块也算赢。"),
        AdvisorNudgeItem(title=f"换个轻角度", body=f"盯着「{short_title}」有点闷的话，起身喝口水，回来先只解决最顺手那 1 句。"),
        AdvisorNudgeItem(title=f"最后推一把", body=f"离干完「{step_hint}」可能就差最后 10 分钟，一口气收个尾，晚上才踏实。"),
        AdvisorNudgeItem(title=f"今天收口复盘", body=f"今天在「{short_title}」上往前挪了多少？回来跟我碰一句，咱定明天第一步。"),
        AdvisorNudgeItem(title=f"只盯这一件事", body=f"别的杂事往后放放，这小时就给「{step_hint}」留 15 分钟纯专注时间。"),
        AdvisorNudgeItem(title=f"随时回来聊", body=f"卡壳或者想吐槽「{short_title}」都行，点进来跟我聊两句，咱接着往前推。"),
    ]
    target = max(8, min(count, len(templates)))
    return templates[:target]


def _parse_nudges_response(
    raw_text: str,
    mission_title: str,
    first_step: str,
    advisor_name: str,
    count: int,
) -> list[AdvisorNudgeItem]:
    target = max(8, min(count, 12))
    data = _extract_json_object(raw_text)
    items: list[AdvisorNudgeItem] = []
    seen_bodies: set[str] = set()

    if data and isinstance(data.get("nudges"), list):
        for entry in data["nudges"]:
            if not isinstance(entry, dict):
                continue
            title = str(entry.get("title") or "").strip()
            body = str(entry.get("body") or "").strip()
            if not body or body in seen_bodies:
                continue
            if not title:
                title = "整点敲门"
            if len(title) > 14:
                title = title[:13] + "…"
            if len(body) > 65:
                body = body[:64] + "…"
            seen_bodies.add(body)
            items.append(AdvisorNudgeItem(title=title, body=body))
            if len(items) >= target:
                break

    if len(items) < 8:
        for fb in _fallback_nudges(mission_title, first_step, advisor_name, target):
            if fb.body not in seen_bodies:
                items.append(fb)
                seen_bodies.add(fb.body)
            if len(items) >= target:
                break

    return items[:target]


async def _call_openai_compatible(
    *,
    base_url: str,
    api_key: str,
    model: str,
    system_prompt: str,
    history: list[dict[str, str]],
    user_text: str,
    image_base64: str | None,
    image_mime_type: str,
    supports_vision: bool,
    json_mode: bool = True,
    max_tokens: int = 2048,
) -> str:
    messages: list[dict[str, Any]] = [{"role": "system", "content": system_prompt}]
    for item in history[-10:]:
        messages.append({"role": item["role"], "content": item["content"]})

    if image_base64 and supports_vision:
        b64 = _clean_base64(image_base64)
        mime = (image_mime_type or "image/jpeg").strip()
        messages.append(
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": user_text or "请帮我看看这张图，顺着聊两句。"},
                    {"type": "image_url", "image_url": {"url": f"data:{mime};base64,{b64}"}},
                ],
            }
        )
    else:
        messages.append({"role": "user", "content": user_text or "请帮我理一理思路。"})

    payload: dict[str, Any] = {
        "model": model,
        "messages": messages,
        "temperature": 0.6,
        "max_tokens": max_tokens,
    }
    if json_mode:
        payload["response_format"] = {"type": "json_object"}

    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(
            f"{base_url.rstrip('/')}/chat/completions",
            headers={
                "Authorization": f"Bearer {api_key}",
                "Content-Type": "application/json",
            },
            json=payload,
        )
        if resp.status_code == 400 and json_mode:
            payload.pop("response_format", None)
            resp = await client.post(
                f"{base_url.rstrip('/')}/chat/completions",
                headers={
                    "Authorization": f"Bearer {api_key}",
                    "Content-Type": "application/json",
                },
                json=payload,
            )
        resp.raise_for_status()
        body = resp.json()
        choices = body.get("choices") or []
        if not choices:
            raise RuntimeError("模型未返回任何内容")
        content = choices[0].get("message", {}).get("content", "")
        if isinstance(content, list):
            text = "".join(str(part.get("text", "")) for part in content if isinstance(part, dict)).strip()
        else:
            text = str(content or "").strip()
        if not text:
            raise RuntimeError(f"模型 {model} 返回空内容")
        return text


async def _call_gemini(
    *,
    api_key: str,
    model: str,
    system_prompt: str,
    history: list[dict[str, str]],
    user_text: str,
    image_base64: str | None,
    image_mime_type: str,
) -> str:
    contents: list[dict[str, Any]] = []
    for item in history[-10:]:
        role = "model" if item["role"] == "assistant" else "user"
        contents.append({"role": role, "parts": [{"text": item["content"]}]})

    user_parts: list[dict[str, Any]] = [{"text": user_text or "请帮我看看这张图，顺着聊两句。"}]
    if image_base64:
        user_parts.append(
            {
                "inline_data": {
                    "mime_type": (image_mime_type or "image/jpeg").strip(),
                    "data": _clean_base64(image_base64),
                }
            }
        )
    contents.append({"role": "user", "parts": user_parts})

    payload = {
        "system_instruction": {"parts": [{"text": system_prompt}]},
        "contents": contents,
        "generationConfig": {
            "temperature": 0.6,
            "responseMimeType": "application/json",
        },
    }
    headers = {"x-goog-api-key": api_key}
    urls = [f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"]
    if api_key.startswith("AQ."):
        urls.append(f"https://aiplatform.googleapis.com/v1/publishers/google/models/{model}:generateContent")
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = None
        for idx, url in enumerate(urls):
            resp = await client.post(url, headers=headers, json=payload)
            if resp.status_code in (401, 403) and idx + 1 < len(urls):
                continue
            resp.raise_for_status()
            break
        body = resp.json()
        candidates = body.get("candidates") or []
        if not candidates:
            raise RuntimeError("Gemini 未返回内容")
        parts = candidates[0].get("content", {}).get("parts") or []
        return "".join(str(p.get("text", "")) for p in parts if isinstance(p, dict))


async def _call_anthropic(
    *,
    api_key: str,
    model: str,
    system_prompt: str,
    history: list[dict[str, str]],
    user_text: str,
    image_base64: str | None,
    image_mime_type: str,
) -> str:
    messages: list[dict[str, Any]] = []
    for item in history[-10:]:
        messages.append({"role": item["role"], "content": item["content"]})

    user_content: list[dict[str, Any]] = []
    if image_base64:
        user_content.append(
            {
                "type": "image",
                "source": {
                    "type": "base64",
                    "media_type": (image_mime_type or "image/jpeg").strip(),
                    "data": _clean_base64(image_base64),
                },
            }
        )
    user_content.append({"type": "text", "text": user_text or "请帮我看看这张图，顺着聊两句。"})
    messages.append({"role": "user", "content": user_content})

    payload = {
        "model": model,
        "max_tokens": 1024,
        "temperature": 0.6,
        "system": system_prompt,
        "messages": messages,
    }
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(
            "https://api.anthropic.com/v1/messages",
            headers={
                "x-api-key": api_key,
                "anthropic-version": "2023-06-01",
                "Content-Type": "application/json",
            },
            json=payload,
        )
        resp.raise_for_status()
        body = resp.json()
        blocks = body.get("content") or []
        return "".join(str(b.get("text", "")) for b in blocks if isinstance(b, dict) and b.get("type") == "text")


# Models that returned 404 (not available): model -> monotonic expiry
_groq_missing_models: dict[str, float] = {}
# Models that returned 429: model -> monotonic expiry
_groq_rate_limited_models: dict[str, float] = {}
_GROQ_MISSING_TTL = 3600.0


def _retry_after_seconds(resp: httpx.Response | None) -> float:
    if resp is None:
        return 1.0
    raw = resp.headers.get("retry-after", "")
    try:
        return max(0.2, float(raw))
    except ValueError:
        pass
    for header in ("x-ratelimit-reset-tokens", "x-ratelimit-reset-requests"):
        val = resp.headers.get(header, "").strip()
        m = re.fullmatch(r"(?:(\d+(?:\.\d+)?)m)?(?:(\d+(?:\.\d+)?)s)?", val)
        if val and m:
            return max(0.2, float(m.group(1) or 0) * 60 + float(m.group(2) or 0))
    return 1.0


async def _call_resolved_model(
    resolved: ResolvedProvider,
    model: str,
    *,
    system_prompt: str,
    history: list[dict[str, str]],
    user_text: str,
    image_base64: str | None,
    image_mime_type: str,
    max_tokens: int,
) -> str:
    if resolved.provider == "groq":
        return await _call_openai_compatible(
            base_url="https://api.groq.com/openai/v1",
            api_key=resolved.api_key,
            model=model,
            system_prompt=system_prompt,
            history=history,
            user_text=user_text,
            image_base64=None,
            image_mime_type=image_mime_type,
            supports_vision=False,
            json_mode=True,
            max_tokens=max_tokens,
        )
    if resolved.provider == "openai":
        return await _call_openai_compatible(
            base_url="https://api.openai.com/v1",
            api_key=resolved.api_key,
            model=model,
            system_prompt=system_prompt,
            history=history,
            user_text=user_text,
            image_base64=image_base64,
            image_mime_type=image_mime_type,
            supports_vision=True,
            json_mode=True,
            max_tokens=max_tokens,
        )
    if resolved.provider == "deepseek":
        return await _call_openai_compatible(
            base_url="https://api.deepseek.com/v1",
            api_key=resolved.api_key,
            model=model,
            system_prompt=system_prompt,
            history=history,
            user_text=user_text,
            image_base64=image_base64,
            image_mime_type=image_mime_type,
            supports_vision=False,
            json_mode=True,
            max_tokens=max_tokens,
        )
    if resolved.provider == "gemini":
        return await _call_gemini(
            api_key=resolved.api_key,
            model=model,
            system_prompt=system_prompt,
            history=history,
            user_text=user_text,
            image_base64=image_base64,
            image_mime_type=image_mime_type,
        )
    if resolved.provider == "anthropic":
        return await _call_anthropic(
            api_key=resolved.api_key,
            model=model,
            system_prompt=system_prompt,
            history=history,
            user_text=user_text,
            image_base64=image_base64,
            image_mime_type=image_mime_type,
        )
    raise ValueError(f"未知引擎: {resolved.provider}")


async def _invoke_provider(
    *,
    resolved: ResolvedProvider,
    system_prompt: str,
    history: list[dict[str, str]],
    user_text: str,
    image_base64: str | None = None,
    image_mime_type: str = "image/jpeg",
    max_tokens: int = 900,
) -> tuple[str, str]:
    last_error: Exception | None = None
    used_model = resolved.models[0]
    is_groq = resolved.provider == "groq"

    models = list(resolved.models)
    if is_groq:
        now = time.monotonic()
        alive = [m for m in models if _groq_missing_models.get(m, 0) <= now]
        models = alive or models
        # Prefer models that are not currently rate limited (stable sort keeps priority order)
        models.sort(key=lambda m: _groq_rate_limited_models.get(m, 0) > now)

    # Up to 2 passes: if every failure was a 429, back off briefly and try once more.
    for round_idx in range(2):
        shortest_wait: float | None = None
        only_rate_limited = True
        for model in models:
            used_model = model
            try:
                raw = await _call_resolved_model(
                    resolved,
                    model,
                    system_prompt=system_prompt,
                    history=history,
                    user_text=user_text,
                    image_base64=image_base64,
                    image_mime_type=image_mime_type,
                    max_tokens=max_tokens,
                )
                if is_groq:
                    _groq_rate_limited_models.pop(model, None)
                return raw, model
            except Exception as exc:  # noqa: BLE001
                logger.warning("Advisor provider=%s model=%s failed: %s", resolved.provider, model, exc)
                last_error = exc
                resp = exc.response if isinstance(exc, httpx.HTTPStatusError) else None
                status = resp.status_code if resp is not None else None
                if is_groq and status == 404:
                    _groq_missing_models[model] = time.monotonic() + _GROQ_MISSING_TTL
                if status == 429:
                    wait = _retry_after_seconds(resp)
                    if is_groq:
                        _groq_rate_limited_models[model] = time.monotonic() + min(wait, 60.0)
                    shortest_wait = wait if shortest_wait is None else min(shortest_wait, wait)
                else:
                    only_rate_limited = False
        if not only_rate_limited or shortest_wait is None or round_idx == 1:
            break
        if shortest_wait > 6.0:
            break
        await asyncio.sleep(shortest_wait + 0.2)

    raise RuntimeError(f"军师模型调用失败（{resolved.provider}/{used_model}）：{last_error}") from last_error


async def run_advisor_chat(settings: Settings, req: AdvisorChatRequest) -> AdvisorChatResponse:
    if not req.message.strip() and not req.image_base64:
        raise ValueError("请输入内容或选择图片后再发送。")

    resolved = resolve_provider(settings, req)
    vision_notice: str | None = None
    if req.image_base64 and not resolved.supports_vision:
        vision_notice = GROQ_VISION_NOTICE

    system_prompt = _build_system_prompt(req)
    history = [{"role": item.role, "content": item.content} for item in req.history]

    raw_output, used_model = await _invoke_provider(
        resolved=resolved,
        system_prompt=system_prompt,
        history=history,
        user_text=req.message.strip(),
        image_base64=req.image_base64,
        image_mime_type=req.image_mime_type,
        max_tokens=2048,
    )

    reply, card_prompt, quick_options, suggested_first_step, suggested_mission = _parse_chat_response(
        raw_output, req
    )
    if vision_notice and vision_notice not in reply:
        reply = f"{vision_notice}\n\n{reply}"

    # Populate backward-compatible fields gently if suggested_mission is present
    compat_eval: AdvisorEvaluation | None = None
    if suggested_mission is not None:
        compat_eval = AdvisorEvaluation(
            verdict="go",
            verdict_label="靠谱",
            summary=suggested_mission.summary or "方向清晰，适合马上迈出第一步。",
            fatal_flaw="",
            how_to_fix="",
            suggested_title=suggested_mission.title,
            first_step=suggested_mission.first_step,
        )

    effective_mode = "coach" if req.resolved_mission() is not None else req.mode
    return AdvisorChatResponse(
        mode=effective_mode,  # type: ignore[arg-type]
        provider=resolved.provider,
        model=used_model,
        reply=reply,
        card_prompt=card_prompt,
        quick_options=quick_options,
        suggested_first_step=suggested_first_step,
        suggested_mission=suggested_mission,
        evaluation=compat_eval,
        verdict=compat_eval.verdict if compat_eval else None,
        verdict_label=compat_eval.verdict_label if compat_eval else None,
        summary=suggested_mission.summary if suggested_mission else None,
        suggested_title=suggested_mission.title if suggested_mission else None,
        first_step=suggested_mission.first_step if suggested_mission else suggested_first_step,
        next_step=suggested_first_step,
        vision_supported=resolved.supports_vision,
        vision_notice=vision_notice,
    )


NUDGE_CACHE_TTL_SECONDS = 15 * 60
NUDGE_FALLBACK_COOLDOWN_SECONDS = 120.0
_nudge_cache: dict[tuple[str, str, str], tuple[float, AdvisorNudgesResponse]] = {}


async def run_advisor_nudges(settings: Settings, req: AdvisorNudgesRequest) -> AdvisorNudgesResponse:
    title = req.mission_title.strip()
    if not title:
        raise ValueError("mission_title 不能为空。")
    advisor_name = req.advisor_name.strip() or "军师"
    key = (title, req.first_step.strip(), advisor_name)
    now = time.monotonic()
    cached = _nudge_cache.get(key)
    if cached and cached[0] > now:
        logger.info("Advisor nudges cache hit")
        return cached[1].model_copy(deep=True)
    result = await _run_advisor_nudges_uncached(settings, req, title, advisor_name)
    # LLM results cached 15 min; local fallbacks cached briefly as a cooldown so repeats don't burn quota.
    ttl = NUDGE_CACHE_TTL_SECONDS if result.provider != "local-fallback" else NUDGE_FALLBACK_COOLDOWN_SECONDS
    _nudge_cache[key] = (now + ttl, result.model_copy(deep=True))
    if len(_nudge_cache) > 500:
        for k in [k for k, v in _nudge_cache.items() if v[0] <= now]:
            _nudge_cache.pop(k, None)
    return result


async def _run_advisor_nudges_uncached(
    settings: Settings, req: AdvisorNudgesRequest, title: str, advisor_name: str
) -> AdvisorNudgesResponse:
    byok = req.byok if isinstance(req.byok, dict) else {}
    custom_provider = req.custom_provider or byok.get("provider") or byok.get("custom_provider")
    custom_api_key = req.custom_api_key or byok.get("api_key") or byok.get("custom_api_key")
    custom_model = req.custom_model or byok.get("model") or byok.get("custom_model")

    target_count = max(8, min(req.count, 12))

    try:
        resolved = _resolve_provider_from_params(
            settings,
            custom_provider=str(custom_provider) if custom_provider else None,
            custom_api_key=str(custom_api_key) if custom_api_key else None,
            custom_model=str(custom_model) if custom_model else None,
        )
    except Exception:  # noqa: BLE001
        return AdvisorNudgesResponse(
            provider="local-fallback",
            model="template",
            nudges=_fallback_nudges(title, req.first_step, advisor_name, target_count),
        )

    user_prompt = (
        f"请以「{advisor_name}」的口吻，为以下唯一主线生成 {target_count} 条各不相同的整点轻量本地提醒：\n"
        f"- 当前唯一主线：{title}\n"
        f"- 今天第一步：{req.first_step.strip() or '尚未细化'}\n"
        f"- 最近对话上下文：{req.recent_context.strip()[:400] or '无'}\n"
        f"要求：每条角度和语气都不同，简短自然、不重复、不压抑。"
    )

    try:
        raw_output, used_model = await _invoke_provider(
            resolved=resolved,
            system_prompt=NUDGES_SYSTEM_PROMPT,
            history=[],
            user_text=user_prompt,
            max_tokens=3072,
        )
        nudges = _parse_nudges_response(raw_output, title, req.first_step, advisor_name, target_count)
        return AdvisorNudgesResponse(
            provider=resolved.provider,
            model=used_model,
            nudges=nudges,
        )
    except Exception as exc:  # noqa: BLE001
        logger.warning("Advisor nudges LLM failed, using local fallback: %s", exc)
        return AdvisorNudgesResponse(
            provider="local-fallback",
            model="template",
            nudges=_fallback_nudges(title, req.first_step, advisor_name, target_count),
        )
