from __future__ import annotations

import html
import logging
import re
import urllib.parse
import xml.etree.ElementTree as ET

import httpx

logger = logging.getLogger(__name__)

SEARCH_TRIGGER_KEYWORDS = (
    "最新", "最近", "现在", "今年", "数据", "行情", "价格", "收益", "cpm", "rpm",
    "趋势", "新闻", "热点", "政策", "新规", "怎么赚", "polymarket", "youtube",
    "tiktok", "跨境", "ai", "agent", "搜一下", "查一下", "帮我查", "帮我搜",
)


def should_search_web(message: str) -> bool:
    text = message.strip().lower()
    if len(text) < 4:
        return False
    return any(kw in text for kw in SEARCH_TRIGGER_KEYWORDS)


async def search_web_snippets(query: str, limit: int = 4, timeout: float = 6.0) -> list[dict[str, str]]:
    """Lightweight, zero-key live web search via DuckDuckGo HTML with Google News RSS fallback."""
    q = query.strip()
    if not q:
        return []

    results = await _search_ddg_html(q, limit=limit, timeout=timeout)
    if results:
        return results
    return await _search_google_news_rss(q, limit=limit, timeout=timeout)


async def _search_ddg_html(query: str, limit: int, timeout: float) -> list[dict[str, str]]:
    url = "https://html.duckduckgo.com/html/"
    headers = {
        "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36",
        "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
    }
    try:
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
    except Exception as exc:  # noqa: BLE001
        logger.debug("DDG HTML search failed: %s", exc)
        return []


async def _search_google_news_rss(query: str, limit: int, timeout: float) -> list[dict[str, str]]:
    encoded = urllib.parse.quote_plus(query)
    url = f"https://news.google.com/rss/search?q={encoded}&hl=zh-CN&gl=CN&ceid=CN:zh-Hans"
    try:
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
    except Exception as exc:  # noqa: BLE001
        logger.debug("Google News RSS search failed: %s", exc)
        return []


def _strip_tags(text: str) -> str:
    cleaned = re.sub(r"<[^>]+>", " ", text)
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
