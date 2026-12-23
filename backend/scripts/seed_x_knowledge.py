#!/usr/bin/env python3
"""Idempotent seed script: downloads @Ihaveafriend0 X images to /opt/friend-day1/media/x/
and upserts ~43 practical posts + 5 built-in money-direction overviews into knowledge_items.
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.parse
from pathlib import Path

import httpx

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.agent_store import get_agent_store
from app.models import KnowledgeItemCreate

EXCLUDED_TITLE_SUBSTRINGS = (
    ".edu 邮箱",
    "一条 YouTube 视频赚 18000",
    "一条YouTube 视频赚18000",
)

BUILTIN_DIRECTIONS = [
    {
        "id": "builtin_dir_youtube",
        "category": "money_directions",
        "sub_topic": "YouTube",
        "tier": "L0",
        "title": "方向总览｜YouTube 内容变现（L0→L2 分层路线）",
        "summary": "长视频广告分成 + 赞助/带货：不同国家与赛道 RPM 差异极大（欧美财经/科技常在 $8~$25/千次，娱乐偏低）。",
        "full_text": (
            "【核心收益逻辑】\n"
            "YouTube 变现看 RPM（每千次播放净收入）和选区：中文娱乐类常见 $1~$3，英文科技/AI/财经/工具类常见 $8~$25。\n\n"
            "【普通人三层进阶】\n"
            "- L0（未出单）：挑一个高 RPM 细分赛道（AI 工具实测、效率工作流、海外产品拆解），用 AI 辅助脚本与剪辑，连发 10 条测完播率。\n"
            "- L1（赚到第一笔钱）：开通 YPP 伙伴计划，或挂联盟推广链接（SaaS/工具返佣 20%~40%），先拿到第一笔 $100~$500。\n"
            "- L2（稳定月入）：固定周更节奏 + 复用爆款结构 + 叠加商单与自有数字产品。"
        ),
    },
    {
        "id": "builtin_dir_x",
        "category": "money_directions",
        "sub_topic": "X",
        "tier": "L0",
        "title": "方向总览｜X（推特）流量与一人变现（L0→L2 分层路线）",
        "summary": "靠真实实操干货攒精准粉：平台创作者分成只是打底，真正大头是导流工具、付费社群、咨询和产品成交。",
        "full_text": (
            "【核心收益逻辑】\n"
            "X 是离高客单价用户最近的广场。别只盯着平台分成，用每日真实复盘建立信任，再承接到产品/服务/联盟佣金。\n\n"
            "【普通人三层进阶】\n"
            "- L0（未出单）：选定一个离钱近的垂直定位（AI 自动化、出海工具、投资/副业实测），坚持发有截图、有数字的实操帖。\n"
            "- L1（赚到第一笔钱）：开通蓝标拿创作者分成，同时挂 1 个小而美的付费服务或联盟产品跑通首单。\n"
            "- L2（稳定月入）：把爆款长文沉淀成固定获客漏斗，用 X 稳定给自己的 SaaS/工具/训练营导流。"
        ),
    },
    {
        "id": "builtin_dir_tiktok",
        "category": "money_directions",
        "sub_topic": "TikTok",
        "tier": "L0",
        "title": "方向总览｜TikTok 短视频与小店带货（L0→L2 分层路线）",
        "summary": "强算法分发 + 挂车带货：普通人不必囤货，可从短视频挂联盟橱窗或 AI 批量测素材切入。",
        "full_text": (
            "【核心收益逻辑】\n"
            "TikTok 本质是素材测试效率战。短视频挂 TikTok Shop 联盟商品拿 10%~30% 佣金，零囤货即可验证出单。\n\n"
            "【普通人三层进阶】\n"
            "- L0（未出单）：盯住美区/东南亚热销榜，拆解前 3 秒钩子和痛点演示，每天测 2~3 条不同开头。\n"
            "- L1（赚到第一笔钱）：跑出 1 条自然流万播以上的带货视频，立刻放大同款商品的变体素材。\n"
            "- L2（稳定月入）：用 AI 工作流规模化生产测试素材 + 投放放大赢家视频，形成稳定 ROI。"
        ),
    },
    {
        "id": "builtin_dir_ecommerce",
        "category": "money_directions",
        "sub_topic": "跨境电商",
        "tier": "L0",
        "title": "方向总览｜跨境电商与轻资产出海（L0→L2 分层路线）",
        "summary": "别一上来重资产囤货压资金：先用内容/独立站/一件代发测出真实需求，再考虑供应链放大。",
        "full_text": (
            "【核心收益逻辑】\n"
            "跨境电商赚的是信息差、内容转化差和品牌溢价，但最怕不懂选品直接重金压货。\n\n"
            "【普通人三层进阶】\n"
            "- L0（未出单）：先做选品验证——看海外社媒高赞痛点商品 + 亚马逊差评里用户真正骂街的点，绝不凭感觉进货。\n"
            "- L1（赚到第一笔钱）：用轻资产一件代发或小批量测款，算清商品成本+运费+广告费+退货率后的真实毛利。\n"
            "- L2（稳定月入）：锁定 1~2 个复购或高毛利爆品，用 AI 提效客服、详情页与广告素材投放。"
        ),
    },
    {
        "id": "builtin_dir_polymarket",
        "category": "money_directions",
        "sub_topic": "Polymarket",
        "tier": "L0",
        "title": "方向总览｜Polymarket 预测市场理性玩法（L0→L2 分层路线）",
        "summary": "绝不凭情绪重仓赌博：先用虚拟盘按固定规则跑 2~4 周、每天复盘胜率与赔率，跑正期望再小资金上车。",
        "full_text": (
            "【核心收益逻辑】\n"
            "Polymarket 本质是事件概率定价市场，赚钱靠信息速度差、情绪错杀定价或跨盘套利，而不是靠猜大小。\n\n"
            "【普通人三层进阶】\n"
            "- L0（未出单）：零真钱起步——建虚拟盘表格，定死单笔仓位上限、止盈止损和入场规则，连续复盘 14 天。\n"
            "- L1（赚到第一笔钱）：只做自己能拿到一手信息或明显概率错配的细分事件，极小仓位实盘验证纪律。\n"
            "- L2（稳定月入）：结合 AI 自动监控新闻/链上数据与价格异动，做低回撤、可重复的规则化策略。"
        ),
    },
]


def _guess_ext(url: str, content_type: str = "") -> str:
    ct = content_type.lower()
    if "png" in ct:
        return ".png"
    if "webp" in ct:
        return ".webp"
    path = urllib.parse.urlparse(url).path
    ext = Path(path).suffix.lower()
    if ext in {".jpg", ".jpeg", ".png", ".webp"}:
        return ".jpg" if ext == ".jpeg" else ext
    return ".jpg"


def _infer_sub_topic(title: str, full_text: str, category: str) -> str:
    hay = f"{title} {full_text[:200]}".lower()
    for label, kws in (
        ("Polymarket", ("polymarket",)),
        ("YouTube", ("youtube", "rpm", "cpm")),
        ("TikTok", ("tiktok", "短视频")),
        ("跨境电商", ("跨境", "电商", "卖货")),
        ("X", ("x 审核", "推特", "google 创作者", "粉丝")),
        ("Agent 技巧", ("agent", "token", "记忆瘦身", "提示词", "grok", "muse", "焚诀")),
    ):
        if any(k in hay for k in kws):
            return label
    return "实战案例" if category == "cases_and_data" else "通用"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--seed-file", default="/opt/friend-day1/seed_x_posts.json")
    parser.add_argument("--media-dir", default="/opt/friend-day1/media/x")
    parser.add_argument("--public-base", default="https://day1.richlife.top/media/x")
    parser.add_argument("--skip-download", action="store_true")
    args = parser.parse_args()

    seed_path = Path(args.seed_file)
    if not seed_path.exists():
        print(f"ERROR: seed file not found: {seed_path}", file=sys.stderr)
        sys.exit(1)

    media_dir = Path(args.media_dir)
    media_dir.mkdir(parents=True, exist_ok=True)
    public_base = args.public_base.rstrip("/")

    data = json.loads(seed_path.read_text(encoding="utf-8"))
    items = data.get("items", [])
    store = get_agent_store()

    # 1) Upsert built-in direction overviews
    for b in BUILTIN_DIRECTIONS:
        store.upsert_knowledge(
            KnowledgeItemCreate(
                id=b["id"],
                category=b["category"],  # type: ignore[arg-type]
                sub_topic=b["sub_topic"],
                tier=b["tier"],  # type: ignore[arg-type]
                title=b["title"],
                summary=b["summary"],
                full_text=b["full_text"],
                images=[],
                source_url="",
                created_at="2026-12-01 09:00:00",
            )
        )

    imported = 0
    skipped = 0
    img_ok = 0
    img_fail = 0

    with httpx.Client(timeout=15.0, follow_redirects=True) as client:
        for raw in items:
            title = str(raw.get("title") or "").strip()
            if any(ex in title for ex in EXCLUDED_TITLE_SUBSTRINGS):
                skipped += 1
                continue

            post_id = str(raw.get("id") or "").strip()
            category = str(raw.get("category") or "money_directions").strip()
            if category not in {"money_directions", "cases_and_data", "agent_tips"}:
                category = "money_directions"
            full_text = str(raw.get("full_text") or "").strip() or title
            summary = full_text.replace("\n", " ").strip()[:110]
            source_url = str(raw.get("url") or "").strip()
            created_at = str(raw.get("created_at") or "").replace("T", " ").replace("Z", "")[:19]
            sub_topic = _infer_sub_topic(title, full_text, category)

            hosted_images: list[str] = []
            for idx, img_url in enumerate(raw.get("images") or []):
                if not img_url or not isinstance(img_url, str):
                    continue
                ext = _guess_ext(img_url)
                filename = f"{post_id}_{idx}{ext}"
                target = media_dir / filename
                if target.exists() and target.stat().st_size > 100:
                    hosted_images.append(f"{public_base}/{filename}")
                    img_ok += 1
                    continue
                if args.skip_download:
                    hosted_images.append(f"{public_base}/{filename}")
                    continue
                try:
                    resp = client.get(img_url, headers={"User-Agent": "Mozilla/5.0"})
                    if resp.status_code == 200 and len(resp.content) > 100:
                        ext = _guess_ext(img_url, resp.headers.get("content-type", ""))
                        filename = f"{post_id}_{idx}{ext}"
                        target = media_dir / filename
                        target.write_bytes(resp.content)
                        hosted_images.append(f"{public_base}/{filename}")
                        img_ok += 1
                    else:
                        img_fail += 1
                except Exception:
                    img_fail += 1

            store.upsert_knowledge(
                KnowledgeItemCreate(
                    id=f"x_{post_id}",
                    category=category,  # type: ignore[arg-type]
                    sub_topic=sub_topic,
                    tier="general",
                    title=title,
                    summary=summary,
                    full_text=full_text,
                    images=hosted_images,
                    source_url=source_url,
                    created_at=created_at or "2026-12-23 00:00:00",
                )
            )
            imported += 1

    print(
        json.dumps(
            {
                "builtin_directions": len(BUILTIN_DIRECTIONS),
                "x_posts_imported": imported,
                "x_posts_skipped": skipped,
                "images_hosted": img_ok,
                "images_failed": img_fail,
            },
            ensure_ascii=False,
        )
    )


if __name__ == "__main__":
    main()
