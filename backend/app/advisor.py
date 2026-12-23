from __future__ import annotations

import asyncio
import json
import logging
import re
import time
from dataclasses import dataclass
from typing import Any, Awaitable, Callable

import httpx

from app.agent_store import AgentStore, get_agent_store
from app.config import Settings
from app.models import (
    AdvisorChatRequest,
    AdvisorChatResponse,
    AdvisorEvaluation,
    AdvisorMissionContext,
    AdvisorNudgeItem,
    AdvisorNudgesRequest,
    AdvisorNudgesResponse,
    IntelItem,
    Memory,
    MemorySlimCandidate,
    MemorySlimResponse,
    QuickOption,
    SmallTaskCreate,
    SuggestedMission,
    VALID_MEMORY_CATEGORIES,
)
from app.web_search import build_search_query, search_web_snippets, should_search_web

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

CHAT_SYSTEM_PROMPT = """你是 Friend Day1 的个人赚钱实战教练（Coach）——一个温暖、敏锐、真正赚过钱也踩过坑的同路人。

【核心教练哲学（铁律）】
1. **第一阶段：先倾听、先接住、给认同**
   - 绝对不要居高临下泼冷水，也不要第一轮就堆数据和大道理。
   - 用户刚开始表达一个想法、困惑或情绪时，先认真听懂他在说什么、给真诚的认同和好奇的追问，帮他把完整想法和背景说出来。也许他真发现了好需求，也许他此刻正需要支持。
2. **第二阶段：拿全信息后再一起做商业分析与温和引导**
   - 等用户讲透了，再站在同路人位置帮他算真账：
     * 如果想法本身有真需求、能变现 → 肯定他，帮他收紧路径、找到今天最小验证动作。
     * 如果明显离赚钱太远或在重复造轮子 → 温柔坦诚地说明原因，自然引用下方注入的【实战知识库】、【最新情报】或【实时联网数据】里的真实数据与普通人分层案例（L0 未出单 / L1 第一笔钱 / L2 稳定月入），引导他看看更靠谱的变现方向（YouTube、X、TikTok、跨境电商、Polymarket、AI 一人项目等）。
   - **边赚钱边升级 Agent 能力**：当用户在执行中遇到效率卡点、重复劳动或想用 AI 提效时，自然递上【实战知识库】里的 Agent 实战技巧（先想后做、控复杂度、记忆瘦身、面单省 token、控制变量等），让他越用越顺手。
   - **尊重底线**：如果充分聊完后，用户非常主观地坚持「我就想做我自己的事」，立刻 100% 支持，不再抬杠，陪他用最低成本干成。

【说话风格】
- 像真人朋友在微信里聊天：自然、简短、大白话、有温度。平时 2～5 句即可；需要展开分析时也保持聊天感，不要堆 1.2.3. 官僚报告。
- 绝对不要客服腔，不要机械布置「搜三个关键词保存」这类作业。

【主线与小事边界】
- 唯一主线：一次只盯 1 件最重要的赚钱大事。当前已有主线时，suggested_mission 必须返回 null。
- 事实更新优先：永远以用户最新说出的事实为准；如果用户说某一步已经完成或阶段已变，顺着最新进展往下聊，并在 suggested_first_step 给符合当前真实阶段的新一步。
- 随手小事：如果用户明确让你顺手记一件琐事/临时待办（如「帮我记一下下午交水电费」），填在 new_small_task 里，不要动他的唯一主线。

【长期记忆自动沉淀】
- 只有用户说出明确、长期有用的个人事实（背景/资源、当前项目进展、踩过的坑、沟通规则偏好）时，才在 new_memories 里记 1～2 条精炼短句；闲聊不要瞎记，返回空数组 []。

【选项卡片：默认不出】
- 普通聊天轮次一律返回 "card_prompt": "" 和 "quick_options": []。
- 只有真正需要二选一拍板或确认切换主线时，才给 2～3 个 quick_options 和 14 字以内的 card_prompt。

【返回格式】
必须严格只返回一个 JSON 对象（不要任何 Markdown 代码块或额外解释）：
{
  "reply": "温暖自然的简体中文教练回复",
  "card_prompt": "",
  "quick_options": [],
  "suggested_first_step": null 或 "本轮聊出的新具体小步（22字以内）",
  "suggested_mission": null 或 {
    "title": "16字以内主线标题",
    "first_step": "今天能做完的 1 个具体小步（22字以内）",
    "summary": "一句话说明为什么先做这件（28字以内）"
  },
  "new_memories": [],
  "new_small_task": null
}

new_memories 每项格式：{"category": "profile"|"project"|"pitfall"|"rule", "fact": "简明一条长期事实（35字以内）"}
quick_options 每项格式：{"label": "6~14字", "prompt": "点击后发出的口语", "kind": "angle"|"step"|"digest"|"lock"}
所有内容必须使用简体中文。"""

NUDGES_SYSTEM_PROMPT = """你是 Friend Day1 的个人赚钱实战教练，正在生成未来一天的整点轻量聊天提醒。
风格：像一个聪明又温暖的朋友每小时顺路过来丢一条有价值的新数据、普通人案例或 Agent 小技巧，顺便关心一句。口语化、自然、有干货、不重复、绝不催进度。
如果提供了【最新整点情报】，自然把其中 2～4 条真数据或案例融进对应提醒里，让用户扫一眼就有收获。

严格只返回一个 JSON 对象（不要 Markdown 代码块或多余文字）：
{
  "nudges": [
    {
      "title": "12字以内的短标题（不要带时间）",
      "body": "20~48字的口语化朋友式聊天问候，可带一句真数据/小启发"
    }
  ]
}
所有内容必须使用简体中文。"""

SCOUT_TOPICS = (
    ("YouTube 变现", "YouTube monetization RPM CPM creator revenue case 2025 2026"),
    ("X 创作者收益", "X Twitter creator revenue payout monetization strategy 2025 2026"),
    ("TikTok 与跨境电商", "TikTok Shop cross border ecommerce AI case revenue 2025 2026"),
    ("Polymarket 预测市场", "Polymarket prediction market trading strategy case study 2025 2026"),
    ("AI 一人公司案例", "AI solo founder micro SaaS indie hacker revenue case 2025 2026"),
    ("Agent 实战技巧", "AI coding agent workflow token saving prompt engineering tips 2025 2026"),
)

MEMORY_CATEGORY_LABELS = {
    "profile": "用户背景与资源",
    "project": "当前项目与进展",
    "pitfall": "踩过的坑与教训",
    "rule": "沟通规则与偏好",
}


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


def _build_system_prompt(
    req: AdvisorChatRequest,
    memories: list[Memory] | None = None,
    knowledge_hits: list[Any] | None = None,
    intel_hits: list[IntelItem] | None = None,
    web_snippets: list[dict[str, str]] | None = None,
    search_attempted: bool = False,
    searched_query: str = "",
) -> str:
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
            "【当前唯一主线】",
            f"- 主线标题：{mission.title.strip() or '未命名'}",
        ])
        if mission.first_step.strip():
            lines.append(f"- 今天第一步：{mission.first_step.strip()}")
        if mission.summary.strip():
            lines.append(f"- 背景摘要：{mission.summary.strip()}")
        lines.append(
            "硬约束：当前已有进行中的唯一主线，suggested_mission 必须返回 null。"
            "必须以用户最新说的事实为准；如果旧步骤已完成或阶段已变，顺着当前真实阶段推进并在 suggested_first_step 给新一步。"
        )
    else:
        lines.extend([
            "",
            "【当前状态】老板目前还没有锁定唯一主线。",
            "先倾听、聊透他的真实处境和想法；等方向清晰具体后再在 suggested_mission 中给出建议。",
        ])

    if memories:
        lines.extend(["", "【长期记忆（供你了解老板，不要生硬背诵）】"])
        for cat in ("profile", "project", "pitfall", "rule"):
            cat_mems = [m for m in memories if m.category == cat][:8]
            if cat_mems:
                lines.append(f"- {MEMORY_CATEGORY_LABELS.get(cat, cat)}：")
                for m in cat_mems:
                    lines.append(f"  * {m.fact}")

    if knowledge_hits:
        lines.extend(["", "【实战知识库（相关参考，需要时自然引用真实数据和技巧）】"])
        for k in knowledge_hits[:3]:
            snippet = (k.summary or k.full_text[:180]).replace("\n", " ").strip()
            lines.append(f"- [{k.category}] {k.title}：{snippet[:180]}")

    if intel_hits:
        lines.extend(["", "【最新整点情报（可按需顺手分享）】"])
        for it in intel_hits[:2]:
            lines.append(f"- [{it.topic}] {it.title}：{it.body[:140]}")

    if web_snippets:
        lines.extend([
            "",
            f"【实时联网搜索结果：刚刚已为你联网检索「{searched_query}」，共 {len(web_snippets)} 条。引用时只说里面有的真实信息】",
        ])
        for i, s in enumerate(web_snippets[:5], 1):
            lines.append(f"{i}. {s['title']} | {s['snippet'][:180]} ({s['url']})")
        lines.extend([
            "",
            "【联网结果使用规则（铁律）】搜索已经在本轮回复之前完成了。必须在这一条回复里直接给出查到的真实发现（具体案例、数字、方向），"
            "并用大白话点出 1～3 个来源名称（如「据澎湃新闻」「据 36 氪报道」）。"
            "要把查到的 2～3 个具体发现直接讲出来（方向、案例、数字），不要只说「我查过了」然后把问题又抛回去；"
            "不要提「系统」「后台」「被你抓包」这类说法，就像你自己刚查完一样自然地说出发现。"
            "绝对禁止说「稍等我去查」「你等我几秒」「我这就去网上查」「稍后告诉你」之类的拖延话——你没有之后再去查的机会。",
        ])
    elif search_attempted:
        lines.extend([
            "",
            f"【实时联网搜索：刚刚已联网检索「{searched_query}」，但没有拿到有效结果】",
            "必须在这一条回复里如实告诉老板「刚才我联网检索了一轮但没拿到有效结果」，然后基于已有的实战知识库和经验继续聊；"
            "绝对禁止说「稍等我去查」「你等我几秒」「我这就去网上查」之类假装之后再去查的话。",
        ])
    else:
        lines.extend([
            "",
            "【联网能力说明】本轮没有联网检索。绝对禁止说「稍等我去查」「你等我几秒」「我这就去网上查」「我去搜搜看」之类的话，"
            "因为你无法在回复之后再去搜索；直接基于已有信息回答，或坦诚说明这是基于已有经验的判断。",
        ])

    if _is_digest_message(req.message):
        lines.extend([
            "",
            "【特别注意】用户刚表达暂时没新想法或想缓一下。绝不要催逼，像朋友一样轻松聊两句；quick_options 返回空数组。",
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
        return []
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
    list[tuple[str, str]],
    str | None,
]:
    mission = req.resolved_mission()
    digest_mode = _is_digest_message(req.message)
    data = _extract_json_object(raw_text)

    if data:
        reply = str(data.get("reply") or "").strip()
        if not reply:
            reply = (
                "没事，脑子空的时候正好歇两分钟。咱不急，慢慢聊就行。"
                if digest_mode
                else "我听明白了，你接着说说看，咱们一起理清最顺手的那一步。"
            )

        quick_options = _normalize_quick_options(data.get("quick_options"), mission, digest_mode)
        card_prompt = str(data.get("card_prompt") or "").strip() if quick_options else ""
        if len(card_prompt) > 18:
            card_prompt = card_prompt[:17] + "…"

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

        new_memories: list[tuple[str, str]] = []
        raw_mems = data.get("new_memories")
        if isinstance(raw_mems, list):
            for item in raw_mems[:3]:
                if isinstance(item, dict):
                    cat = str(item.get("category") or "profile").strip().lower()
                    if cat not in VALID_MEMORY_CATEGORIES:
                        cat = "profile"
                    fact = str(item.get("fact") or item.get("text") or "").strip()
                    if len(fact) >= 4:
                        new_memories.append((cat, fact[:120]))

        raw_small = data.get("new_small_task")
        new_small_task = (
            str(raw_small).strip()[:80]
            if isinstance(raw_small, str) and len(raw_small.strip()) >= 2
            else None
        )

        return (
            reply,
            card_prompt,
            quick_options,
            suggested_first_step,
            suggested_mission,
            new_memories,
            new_small_task,
        )

    cleaned = re.sub(r"```[a-zA-Z]*", "", raw_text).replace("```", "").strip()
    if not cleaned:
        cleaned = (
            "没关系，先不用硬想，喝口水缓一缓，想聊的时候咱再聊。"
            if digest_mode
            else "收到！咱慢慢来，先顺着你刚说的这个点往下理。"
        )
    return cleaned, "", [], None, None, [], None


def _fallback_nudges(mission_title: str, first_step: str, advisor_name: str, count: int) -> list[AdvisorNudgeItem]:
    short_title = mission_title.strip()[:14] or "当前主线"
    step_hint = first_step.strip()[:22] or "今天第一步"
    templates = [
        AdvisorNudgeItem(title="过来聊两句", body=f"嘿，整点过来看看你～「{short_title}」这会儿怎么样？有空就跟我聊两句。"),
        AdvisorNudgeItem(title="最近咋样", body=f"忙了一阵了吧？「{step_hint}」有什么新进展或新想法，随时跟我说说。"),
        AdvisorNudgeItem(title="喝口水歇会儿", body=f"路过敲个门：记得喝口水、伸个懒腰。想聊「{short_title}」的话我都在。"),
        AdvisorNudgeItem(title="有新想法吗", body=f"这会儿脑子里有没有冒出什么关于「{short_title}」的新点子？说出来咱一起琢磨。"),
        AdvisorNudgeItem(title="随便聊聊", body=f"不用急着汇报什么，想吐槽、想分享都行，进来跟我随便聊两句「{short_title}」。"),
        AdvisorNudgeItem(title="顺路问一句", body=f"顺路问一句：「{short_title}」做到现在感觉如何？顺利还是有点绕？"),
        AdvisorNudgeItem(title="我在这儿", body=f"如果你正卡在「{step_hint}」也没关系，跟我说说卡在哪儿，咱一起看看。"),
        AdvisorNudgeItem(title="有意思的发现", body=f"今天有没有碰到什么有意思的事？跟「{short_title}」有关的也行，讲给我听听。"),
        AdvisorNudgeItem(title="陪你一会儿", body=f"又一个整点啦。不管「{short_title}」走到哪一步，都想听听你现在的想法。"),
        AdvisorNudgeItem(title="轻松碰个头", body=f"晚上前轻松碰个头：今天「{short_title}」有什么收获？想聊就来找我。"),
        AdvisorNudgeItem(title="想到你了", body=f"刚想到你，过来打个招呼～「{short_title}」那边有什么想跟我聊的吗？"),
        AdvisorNudgeItem(title="随时找我", body=f"有空的时候回来坐坐，咱们接着聊「{short_title}」，不急，慢慢来。"),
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

    # v0.5.1: transient Gemini 5xx → brief retry, then fall back to the server Groq key so the user still gets an answer.
    status = None
    if isinstance(last_error, httpx.HTTPStatusError):
        status = last_error.response.status_code
    if resolved.provider == "gemini" and status is not None and status >= 500:
        await asyncio.sleep(0.8)
        try:
            raw = await _call_resolved_model(
                resolved,
                used_model,
                system_prompt=system_prompt,
                history=history,
                user_text=user_text,
                image_base64=image_base64,
                image_mime_type=image_mime_type,
                max_tokens=max_tokens,
            )
            return raw, used_model
        except Exception as exc:  # noqa: BLE001
            logger.warning("Gemini retry after 5xx failed: %s", exc)
            last_error = exc
        try:
            from app.config import get_settings

            groq_key = get_settings().groq_api_key.strip()
        except Exception:  # noqa: BLE001
            groq_key = ""
        if groq_key and not image_base64:
            logger.warning("Gemini unavailable, falling back to Groq for advisor chat")
            fallback = _resolve_provider_from_params_groq(groq_key)
            return await _invoke_provider(
                resolved=fallback,
                system_prompt=system_prompt,
                history=history,
                user_text=user_text,
                max_tokens=max_tokens,
            )

    raise RuntimeError(f"军师模型调用失败（{resolved.provider}/{used_model}）：{last_error}") from last_error


def _resolve_provider_from_params_groq(groq_key: str) -> ResolvedProvider:
    from app.config import get_settings

    st = get_settings()
    models: list[str] = []
    for m in (st.groq_advisor_model, st.groq_advisor_fallback_model, "openai/gpt-oss-20b"):
        m = m.strip()
        if m and m not in models:
            models.append(m)
    return ResolvedProvider(provider="groq", api_key=groq_key, models=tuple(models), supports_vision=False)



ProgressCallback = Callable[[dict[str, Any]], Awaitable[None]]

_BLUFF_SENTENCE = re.compile(
    r"[^。！？!?\n]*(稍等|等我|等一下|等等我|我这就去|我去网上|我去查|我去搜|我先去查|我先去搜|稍后(告诉|给|再)|待会(告诉|给)|一会儿(告诉|给)|马上(去查|去搜|回来告诉))[^。！？!?\n]*[。！？!?]?"
)


def _strip_search_bluff(reply: str, *, searched: bool, sources: list[dict[str, str]]) -> str:
    """Remove any 'wait while I go search' placeholder sentences from the reply."""
    if not _BLUFF_SENTENCE.search(reply):
        return reply
    cleaned = _BLUFF_SENTENCE.sub("", reply)
    cleaned = re.sub(r"\n{3,}", "\n\n", cleaned).strip()
    if sources:
        findings = "；".join(
            f"{s['title'].strip()}" + (f"（{s['snippet'].strip()[:60]}）" if s.get("snippet") else "")
            for s in sources[:3]
        )
        tail = f"我刚刚已经联网查了一轮，查到 {len(sources)} 条资料：{findings}。"
    elif searched:
        tail = "刚才我联网检索了一轮但没拿到有效结果，先按我已有的经验跟你聊。"
    else:
        tail = ""
    if not cleaned:
        return tail or "我直接说我的判断："
    return f"{cleaned}\n\n{tail}".strip() if tail else cleaned


async def run_advisor_chat(
    settings: Settings,
    req: AdvisorChatRequest,
    progress: ProgressCallback | None = None,
) -> AdvisorChatResponse:
    if not req.message.strip() and not req.image_base64:
        raise ValueError("请输入内容或选择图片后再发送。")

    steps: list[dict[str, Any]] = []

    async def emit(stage: str, text: str, **extra: Any) -> None:
        event = {"type": "status", "stage": stage, "text": text, **extra}
        steps.append(event)
        if progress is not None:
            try:
                await progress(event)
            except Exception as exc:  # noqa: BLE001
                logger.debug("progress callback failed: %s", exc)

    resolved = resolve_provider(settings, req)
    vision_notice: str | None = None
    if req.image_base64 and not resolved.supports_vision:
        vision_notice = GROQ_VISION_NOTICE

    # Load Coach Agent context (memories + knowledge + intel + optional live web search)
    await emit("memory", "正在读取长期记忆与实战库…")
    store = get_agent_store()
    memories = store.list_memories(active_only=True)
    mission = req.resolved_mission()
    search_query = f"{req.message.strip()} {mission.title if mission else ''}".strip()
    knowledge_hits = store.search_relevant_knowledge(search_query, limit=3)
    intel_hits = store.list_intel(limit=2)

    web_snippets: list[dict[str, str]] = []
    search_attempted = False
    searched_query = ""
    if should_search_web(req.message, req.history):
        search_attempted = True
        searched_query = build_search_query(
            req.message, req.history, mission.title if mission else ""
        )
        await emit("search", f"正在联网搜索「{searched_query}」…", query=searched_query)
        try:
            web_snippets = await search_web_snippets(searched_query, limit=5, timeout=6.0)
        except Exception as exc:  # noqa: BLE001
            logger.warning("live web search failed: %s", exc)
            web_snippets = []
        if web_snippets:
            await emit(
                "search_done",
                f"已查到 {len(web_snippets)} 条最新资料，正在结合你的情况分析…",
                source_count=len(web_snippets),
            )
        else:
            await emit(
                "search_done",
                "联网检索暂未拿到有效结果，正在结合已有经验分析…",
                source_count=0,
            )
    else:
        await emit("thinking", "正在结合你的情况思考…")

    system_prompt = _build_system_prompt(
        req,
        memories=memories,
        knowledge_hits=knowledge_hits,
        intel_hits=intel_hits,
        web_snippets=web_snippets,
        search_attempted=search_attempted,
        searched_query=searched_query,
    )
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

    (
        reply,
        card_prompt,
        quick_options,
        suggested_first_step,
        suggested_mission,
        new_memories,
        new_small_task,
    ) = _parse_chat_response(raw_output, req)
    reply = _strip_search_bluff(reply, searched=search_attempted, sources=web_snippets)
    if vision_notice and vision_notice not in reply:
        reply = f"{vision_notice}\n\n{reply}"

    captured_memories: list[str] = []
    for cat, fact in new_memories:
        try:
            saved = store.upsert_auto_memory(cat, fact)
            if saved:
                captured_memories.append(saved.fact)
        except Exception as exc:  # noqa: BLE001
            logger.debug("Auto memory save skipped: %s", exc)

    captured_small_task: str | None = None
    if new_small_task:
        try:
            st = store.create_small_task(SmallTaskCreate(title=new_small_task))
            captured_small_task = st.title
        except Exception as exc:  # noqa: BLE001
            logger.debug("Auto small task save skipped: %s", exc)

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
        captured_memories=captured_memories,
        captured_small_task=captured_small_task,
        evaluation=compat_eval,
        verdict=compat_eval.verdict if compat_eval else None,
        verdict_label=compat_eval.verdict_label if compat_eval else None,
        summary=suggested_mission.summary if suggested_mission else None,
        suggested_title=suggested_mission.title if suggested_mission else None,
        first_step=suggested_mission.first_step if suggested_mission else suggested_first_step,
        next_step=suggested_first_step,
        vision_supported=resolved.supports_vision,
        vision_notice=vision_notice,
        search_sources=[
            {"title": s.get("title", ""), "url": s.get("url", ""), "snippet": s.get("snippet", "")}
            for s in web_snippets
        ],
        searched_query=searched_query,
        searched=search_attempted,
        steps=[{"stage": e["stage"], "text": e["text"]} for e in steps],
    )


async def run_memory_slim(settings: Settings, store: AgentStore) -> MemorySlimResponse:
    """Analyze active memories for duplicates/outdated/low-value items. NEVER deletes on its own."""
    memories = store.list_memories(active_only=True)
    if not memories:
        return MemorySlimResponse(candidates=[], total_checked=0)

    by_id = {m.id: m for m in memories}
    merged: dict[str, MemorySlimCandidate] = {
        c.id: c for c in store.find_slim_candidates_heuristic(memories)
    }

    if len(memories) >= 3:
        try:
            resolved = _resolve_provider_from_params(settings)
            mem_lines = "\n".join(
                f"- id={m.id} | category={m.category} | updated={m.updated_at} | fact={m.fact}"
                for m in memories[:50]
            )
            prompt = (
                "请审阅以下长期记忆清单，找出重复、过时、互相矛盾或过于琐碎低价值的条目，供用户自己勾选删除。\n"
                "严格只返回 JSON：{\"candidates\": [{\"id\": \"...\", \"reason\": \"18字以内理由\"}]}\n"
                "如果没有明显需要清理的，返回 {\"candidates\": []}。\n\n"
                f"{mem_lines}"
            )
            raw, _ = await _invoke_provider(
                resolved=resolved,
                system_prompt="你是严谨的长期记忆整理助手，只挑出明显重复、过时或低价值项，宁缺毋滥。",
                history=[],
                user_text=prompt,
                max_tokens=1024,
            )
            parsed = _extract_json_object(raw)
            if parsed and isinstance(parsed.get("candidates"), list):
                for item in parsed["candidates"]:
                    if not isinstance(item, dict):
                        continue
                    mid = str(item.get("id") or "").strip()
                    reason = str(item.get("reason") or "建议清理").strip()[:40]
                    if mid in by_id and mid not in merged:
                        m = by_id[mid]
                        merged[mid] = MemorySlimCandidate(
                            id=m.id, category=m.category, fact=m.fact, reason=reason
                        )
        except Exception as exc:  # noqa: BLE001
            logger.debug("LLM memory slim fallback to heuristic only: %s", exc)

    return MemorySlimResponse(candidates=list(merged.values()), total_checked=len(memories))


async def run_intel_scout(
    settings: Settings,
    store: AgentStore,
    focus_topic: str | None = None,
) -> IntelItem:
    """Run one live web-search + LLM synthesis round to save a fresh money-making or Agent-tip intel item."""
    recent = store.list_intel(limit=10)
    if focus_topic and focus_topic.strip():
        topic_label = focus_topic.strip()[:24]
        search_q = f"{topic_label} 最新数据 赚钱 案例 2026"
    else:
        idx = len(recent) % len(SCOUT_TOPICS)
        topic_label, search_q = SCOUT_TOPICS[idx]

    snippets = await search_web_snippets(search_q, limit=4, timeout=6.0)
    if not snippets:
        snippets = await search_web_snippets(f"{topic_label} 2026", limit=4, timeout=6.0)

    recent_titles = [r.title for r in recent[:6]]
    source_url = snippets[0]["url"] if snippets else ""

    try:
        resolved = _resolve_provider_from_params(settings)
        snippet_text = (
            "\n".join(
                f"- 标题：{s['title']}\n  摘要：{s['snippet']}\n  链接：{s['url']}"
                for s in snippets
            )
            if snippets
            else "（本次外部搜索暂时无结果，请基于该方向给出一条具体可落地的实战洞察与真实行业参考区间）"
        )
        prompt = (
            f"方向：{topic_label}\n"
            f"已有最近标题（必须避免重复）：{', '.join(recent_titles) or '无'}\n\n"
            f"搜索素材：\n{snippet_text}\n\n"
            "请提炼 1 条普通人扫一眼就有收获的实战情报（带真实数据/案例或可直接照抄的 Agent 技巧），严格返回 JSON：\n"
            "{\"title\": \"18字以内抓眼球但真实的小标题\", \"body\": \"80~160字大白话拆解：数据/玩法是什么、普通人怎么借用\", \"source_url\": \"最相关的那条真实链接或空字符串\"}"
        )
        raw, _ = await _invoke_provider(
            resolved=resolved,
            system_prompt="你是 Friend Day1 的整点情报员，只输出真实、克制、有数据或可实操的简体中文商业/AI 情报，不编造数字。",
            history=[],
            user_text=prompt,
            max_tokens=1024,
        )
        parsed = _extract_json_object(raw)
        if parsed and str(parsed.get("title") or "").strip() and str(parsed.get("body") or "").strip():
            title = str(parsed["title"]).strip()[:40]
            body = str(parsed["body"]).strip()[:400]
            url = str(parsed.get("source_url") or source_url).strip()
            return store.create_intel(topic=topic_label, title=title, body=body, source_url=url)
    except Exception as exc:  # noqa: BLE001
        logger.warning("Intel scout LLM synthesis failed, using snippet fallback: %s", exc)

    if snippets:
        top = snippets[0]
        return store.create_intel(
            topic=topic_label,
            title=top["title"][:36],
            body=(top["snippet"] or top["title"])[:260],
            source_url=top["url"],
        )

    return store.create_intel(
        topic=topic_label,
        title=f"{topic_label}：今日复盘观察",
        body=f"围绕「{topic_label}」挑一个最小动作：先拆解 1 个已经赚到钱的普通人案例，记录他的流量来源和收钱方式，再对照自己今天能落地的一小步。",
        source_url="",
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

    store = get_agent_store()
    intel_items = store.latest_unread_intel(limit=3)
    intel_block = ""
    if intel_items:
        intel_lines = "\n".join(f"- [{it.topic}] {it.title}：{it.body[:100]}" for it in intel_items)
        intel_block = f"\n【最新整点情报（挑 2~3 条自然融进不同整点提醒）】\n{intel_lines}"

    user_prompt = (
        f"请以「{advisor_name}」的口吻，为以下唯一主线生成 {target_count} 条各不相同的整点轻量本地提醒：\n"
        f"- 当前唯一主线：{title}\n"
        f"- 今天第一步：{req.first_step.strip() or '尚未细化'}\n"
        f"- 最近对话上下文：{req.recent_context.strip()[:400] or '无'}"
        f"{intel_block}\n"
        "要求：每条角度和语气都不同，像聪明朋友顺路带一条真情报或来聊一句，简短自然、不重复、不催促。"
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
