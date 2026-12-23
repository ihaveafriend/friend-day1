from __future__ import annotations

import html
import logging
import re
import urllib.parse
import xml.etree.ElementTree as ET
from typing import Any, Iterable

import httpx

logger = logging.getLogger(__name__)

UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"

# 用户明确要求联网 / 核实 / 质疑「秒回」
EXPLICIT_SEARCH_PATTERNS = (
    "查一下", "查查", "查一查", "帮我查", "去查", "查下", "查资料", "查数据", "查证", "查了吗", "查过",
    "搜一下", "搜搜", "搜一搜", "帮我搜", "去搜", "搜下", "搜索", "检索",
    "网上", "上网", "联网", "在线查", "google", "谷歌", "百度",
    "核实", "验证一下", "确认一下", "求证", "有依据", "有出处", "来源", "证据", "有数据吗", "数据支撑",
    "不信", "秒回", "秒回答", "真的吗", "真的假的", "靠谱吗", "确定吗", "有没有根据",
)

# 话题型关键词：聊到这些方向时默认带上实时资料
TOPIC_SEARCH_KEYWORDS = (
    "最新", "最近", "现在", "今年", "数据", "行情", "价格", "多少钱", "收益", "收入", "cpm", "rpm",
    "趋势", "新闻", "热点", "政策", "新规", "怎么赚", "赚钱", "变现", "赛道", "案例", "玩法",
    "polymarket", "youtube", "油管", "tiktok", "抖音", "跨境", "x平台", "推特", "agent",
)

# 兼容旧名字
SEARCH_TRIGGER_KEYWORDS = EXPLICIT_SEARCH_PATTERNS + TOPIC_SEARCH_KEYWORDS

_FOLLOWUP_FILLER = re.compile(
    r"(你|我|他|能不能|可不可以|可以|能|先|去|帮我|给我|网上|上网|联网|查一下|查查|查一查|查下|查|"
    r"搜一下|搜搜|搜一搜|搜下|搜|搜索|一下|这个|这|秒回答|秒回|都|不信|啊|呀|吗|呢|吧|哦|哈|？|\?|，|,|。|！|!|、|\s|"
    r"得|要|应该|是不是|没有|没|再|认真|好好|看看|看一下|看|资料|数据|真的|假的|最新)"
)


def _history_pairs(history: Iterable[Any] | None) -> list[tuple[str, str]]:
    out: list[tuple[str, str]] = []
    for item in history or []:
        if isinstance(item, dict):
            role, content = item.get("role", ""), item.get("content", "")
        else:
            role, content = getattr(item, "role", ""), getattr(item, "content", "")
        out.append((str(role or ""), str(content or "")))
    return out


def is_explicit_search_request(message: str) -> bool:
    text = message.strip().lower()
    return any(p in text for p in EXPLICIT_SEARCH_PATTERNS)


def should_search_web(message: str, history: Iterable[Any] | None = None) -> bool:
    """Decide whether this turn needs a real live web search.

    Triggers when the current message asks to look up / verify / doubts a quick answer,
    when it talks about money-making topics/data, or when the user pushes back and the
    recent conversation was about such a topic.
    """
    text = message.strip().lower()
    if len(text) < 2:
        return False
    if is_explicit_search_request(text):
        return True
    if len(text) >= 4 and any(kw in text for kw in TOPIC_SEARCH_KEYWORDS):
        return True
    # 追问/质疑：当前句很短或像追问，且最近几轮对话本身在聊赚钱话题
    pairs = _history_pairs(history)
    if pairs and len(text) <= 30:
        recent = " ".join(c for _, c in pairs[-4:]).lower()
        if any(kw in recent for kw in TOPIC_SEARCH_KEYWORDS) and any(
            p in text for p in ("为什么", "凭什么", "依据", "多少", "哪些", "哪个", "有吗", "呢")
        ):
            return True
    return False


def _topic_from_history(history: Iterable[Any] | None) -> str:
    pairs = _history_pairs(history)
    # 最近的用户消息优先（排除纯指令式的「去查一下」），再看军师回复
    for role, content in reversed(pairs[-8:]):
        if role == "user":
            cleaned = _FOLLOWUP_FILLER.sub("", content)
            if len(cleaned) >= 3 and not is_explicit_search_request(content) or (len(cleaned) >= 6):
                return _compact_topic(content)
    for role, content in reversed(pairs[-8:]):
        if role != "user" and content.strip():
            return _compact_topic(content)
    return ""


def _compact_topic(text: str) -> str:
    t = re.sub(r"\s+", " ", text).strip()
    # 只取前两句，避免把整段长回复塞进搜索词
    parts = re.split(r"[。！？!?\n]", t)
    picked = " ".join(p.strip() for p in parts[:2] if p.strip())
    return (picked or t)[:60]


def build_search_query(message: str, history: Iterable[Any] | None = None, mission_title: str = "") -> str:
    """Build a smart query from the current message + recent conversation topic."""
    msg = message.strip()
    core = _FOLLOWUP_FILLER.sub("", msg)
    explicit = is_explicit_search_request(msg)
    topic = ""
    if explicit and len(core) < 4:
        # 纯「去网上查一下」式追问 → 用最近对话的话题
        topic = _topic_from_history(history) or mission_title.strip()
        base = topic
    elif explicit:
        base = core if len(core) >= 4 else msg
        # 追问里带了一点话题但太短，也补上历史话题
        if len(core) < 8:
            topic = _topic_from_history(history)
            if topic and topic not in base:
                base = f"{topic} {base}"
    else:
        base = msg
        if mission_title.strip() and mission_title.strip() not in base and len(base) < 12:
            base = f"{base} {mission_title.strip()}"
    base = re.sub(r"\s+", " ", base).strip()
    base = _strip_conversational(base)
    # 口语归一：油管 → YouTube（中文搜索引擎两者都能识别，但加上 YouTube 更稳）
    if "油管" in base and "youtube" not in base.lower():
        base = base.replace("油管", "YouTube 油管")
    if base and "2026" not in base and any(k in base.lower() for k in ("最新", "赛道", "赚钱", "变现", "趋势", "玩法", "案例")):
        base = f"{base} 2026"
    return base[:80] or msg[:80]


_CONVO_PREFIX = re.compile(
    r"^(我想做|我想|我要做|我想知道|军师给我推荐的|军师推荐的|你给我推荐的|你推荐的|给我推荐的|推荐的|请问|想问问|聊聊|说说)"
)
_CONVO_TAIL = re.compile(
    r"(，|,)?\s*(不知道选哪个方向|不知道选什么方向|不知道怎么选|不知道选哪个|不知道做什么|不知道干什么|有哪几个方向|有哪些方向|怎么样|怎么做|怎么办|是什么|哪个好)[\s?？]*$"
)


def _strip_conversational(text: str) -> str:
    t = text.strip()
    for _ in range(3):
        t2 = _CONVO_PREFIX.sub("", t).strip()
        t2 = _CONVO_TAIL.sub("", t2).strip(" ，,")
        if t2 == t:
            break
        t = t2
    if "方向" in text and "赚钱" not in t and "变现" not in t:
        t = f"{t} 赚钱 方向"
    return t or text


def _simplify_query(query: str) -> str:
    q = re.sub(r"[，。？！、,.?!：:；;「」『』“”\"'（）()]", " ", query)
    q = re.sub(r"\s+", " ", q).strip()
    return q


async def search_web_snippets(query: str, limit: int = 4, timeout: float = 6.0) -> list[dict[str, str]]:
    """Zero-key live web search with multiple fallbacks.

    Order: 360 搜索 (general web, good Chinese relevance) → Google News RSS →
    Bing RSS → DuckDuckGo HTML/Lite. Results are de-duplicated by URL.
    """
    q = _simplify_query(query)
    if not q:
        return []
    merged: list[dict[str, str]] = []
    seen: set[str] = set()
    terms = _relevance_terms(q)

    def add(items: list[dict[str, str]]) -> None:
        for it in items:
            url = (it.get("url") or "").strip()
            if not _is_relevant(it, terms):
                continue
            key = url.rstrip("/").lower()
            if not url or key in seen:
                continue
            seen.add(key)
            merged.append(_clean_result(it))

    for backend in (_search_so360, _search_google_news_rss, _search_bing_rss, _search_ddg_html):
        try:
            add(await backend(q, limit=limit + 2, timeout=timeout))
        except Exception as exc:  # noqa: BLE001
            logger.info("search backend %s failed: %s", backend.__name__, exc)
        if len(merged) >= limit:
            break
    return merged[:limit]


_GENERIC_PAGES = ("www.youtube.com", "youtube.com", "about.youtube", "studio.youtube.com", "music.youtube.com")
_GENERIC_HOSTS = ("https://www.youtube.com", "https://youtube.com", "https://www.google.com", "https://www.bing.com")


def _relevance_terms(query: str) -> list[str]:
    """Latin words + Chinese bigrams used to drop unrelated homepage-style results."""
    terms: list[str] = []
    for w in re.findall(r"[A-Za-z][A-Za-z0-9]+", query):
        if len(w) >= 2 and w.lower() not in {"the", "and", "for"}:
            terms.append(w.lower())
    for seg in re.findall(r"[\u4e00-\u9fff]+", query):
        if len(seg) == 1:
            continue
        for i in range(len(seg) - 1):
            terms.append(seg[i : i + 2])
    return terms


def _is_relevant(item: dict[str, str], terms: list[str]) -> bool:
    url = (item.get("url") or "").rstrip("/").lower()
    if url in _GENERIC_HOSTS:
        return False
    host_path = re.sub(r"^https?://", "", url)
    if host_path in _GENERIC_PAGES or host_path.split("/")[0] in ("www.facebook.com", "facebook.com", "accounts.google.com"):
        return False
    title = (item.get("title") or "").strip()
    if len(title) <= 3:
        return False
    if not terms:
        return True
    hay = f"{title} {item.get('snippet', '')}".lower()
    return any(term in hay for term in terms)


def _clean_text(text: str, limit: int) -> str:
    t = re.sub(r"TIME\.rfTime\s*=\s*\+new Date;?", " ", text or "")
    # drop broken surrogate / replacement glyphs and pictographs
    t = "".join(ch for ch in t if not (0xD800 <= ord(ch) <= 0xDFFF) and ch != "\ufffd" and not (0x1F000 <= ord(ch) <= 0x1FAFF) and ord(ch) not in (0x2705, 0x274C))
    t = re.sub(r"\s+", " ", t).strip()
    if len(t) > limit:
        cut = t[:limit]
        m = re.search(r"^(.{20,}?[?？!！。])", cut)
        t = (m.group(1) if m else cut.rstrip() + "…")
    return t


def _clean_result(item: dict[str, str]) -> dict[str, str]:
    return {
        "title": _clean_text(item.get("title", ""), 70),
        "snippet": _clean_text(item.get("snippet", ""), 200),
        "url": (item.get("url") or "").strip(),
    }


async def _search_so360(query: str, limit: int, timeout: float) -> list[dict[str, str]]:
    url = "https://www.so.com/s?q=" + urllib.parse.quote_plus(query)
    async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
        resp = await client.get(url, headers={"User-Agent": UA, "Accept-Language": "zh-CN,zh;q=0.9"})
    if resp.status_code != 200 or "res-list" not in resp.text:
        return []
    out: list[dict[str, str]] = []
    for li in re.findall(r'<li class="res-list[^"]*"[^>]*>(.*?)</li>', resp.text, flags=re.S):
        h = re.search(r"<h3[^>]*>(.*?)</h3>", li, flags=re.S)
        if not h:
            continue
        title = _strip_tags(h.group(1))
        md = re.search(r'data-mdurl="([^"]+)"', li)
        href = html.unescape(md.group(1)).strip() if md else ""
        if not href.startswith("http") or "so.com/" in href or "360kan.com/s?" in href:
            continue
        # 摘要：取 h3 之后的正文片段
        tail = li[h.end():]
        snippet = _strip_tags(re.sub(r"<style.*?</style>", " ", tail, flags=re.S))
        snippet = re.sub(r"\s*(反馈|举报)\s*", " ", snippet).strip()
        if title:
            out.append({"title": title[:120], "snippet": snippet[:220], "url": href})
        if len(out) >= limit:
            break
    return out


async def _search_bing_rss(query: str, limit: int, timeout: float) -> list[dict[str, str]]:
    url = "https://www.bing.com/search?format=rss&q=" + urllib.parse.quote_plus(query)
    async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
        resp = await client.get(url, headers={"User-Agent": UA})
    if resp.status_code != 200:
        return []
    try:
        root = ET.fromstring(resp.text)
    except ET.ParseError:
        return []
    out: list[dict[str, str]] = []
    for item in root.findall(".//item")[:limit]:
        title = (item.findtext("title") or "").strip()
        link = (item.findtext("link") or "").strip()
        desc = _strip_tags(item.findtext("description") or "")
        if title and link:
            out.append({"title": title[:120], "snippet": desc[:220], "url": link})
    return out


async def _search_ddg_html(query: str, limit: int, timeout: float) -> list[dict[str, str]]:
    url = "https://html.duckduckgo.com/html/"
    headers = {"User-Agent": UA, "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"}
    async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
        resp = await client.post(url, data={"q": query}, headers=headers)
    if resp.status_code != 200:
        return []
    body = resp.text
    links = re.findall(
        r'<a[^>]+class="result__a"[^>]+href="([^"]+)"[^>]*>(.*?)</a>',
        body,
        flags=re.S,
    )
    snippets = re.findall(
        r'<a[^>]+class="result__snippet"[^>]*>(.*?)</a>|<div[^>]+class="result__snippet"[^>]*>(.*?)</div>',
        body,
        flags=re.S,
    )
    out: list[dict[str, str]] = []
    for idx, (raw_href, raw_title) in enumerate(links[:limit]):
        title = _strip_tags(raw_title)
        snippet = ""
        if idx < len(snippets):
            snippet = _strip_tags(snippets[idx][0] or snippets[idx][1])
        clean_url = _unwrap_ddg_url(raw_href)
        if title and clean_url:
            out.append({"title": title[:120], "snippet": snippet[:220], "url": clean_url})
    return out


async def _search_google_news_rss(query: str, limit: int, timeout: float) -> list[dict[str, str]]:
    encoded = urllib.parse.quote_plus(query)
    url = f"https://news.google.com/rss/search?q={encoded}&hl=zh-CN&gl=CN&ceid=CN:zh-Hans"
    async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
        resp = await client.get(url, headers={"User-Agent": "Mozilla/5.0"})
    if resp.status_code != 200:
        return []
    root = ET.fromstring(resp.text)
    out: list[dict[str, str]] = []
    for item in root.findall(".//item")[:limit]:
        title = (item.findtext("title") or "").strip()
        link = (item.findtext("link") or "").strip()
        desc = _strip_tags(item.findtext("description") or "")
        if title and link:
            out.append({"title": title[:120], "snippet": desc[:220], "url": link})
    return out


def _strip_tags(text: str) -> str:
    cleaned = re.sub(r"<style.*?</style>", " ", text, flags=re.S)
    cleaned = re.sub(r"<[^>]+>", " ", cleaned)
    cleaned = html.unescape(cleaned)
    return re.sub(r"\s+", " ", cleaned).strip()


def _unwrap_ddg_url(href: str) -> str:
    if "uddg=" in href:
        parsed = urllib.parse.urlparse(href)
        qs = urllib.parse.parse_qs(parsed.query)
        if "uddg" in qs and qs["uddg"]:
            return qs["uddg"][0]
    if href.startswith("//"):
        return "https:" + href
    return href
