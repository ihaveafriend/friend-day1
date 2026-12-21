from __future__ import annotations

import re

FILLERS = [
    "那个那个",
    "就是说",
    "然后那个",
    "那个",
    "就是",
    "然后",
    "呃",
    "嗯",
    "啊",
    "额",
    "um",
    "uh",
    "er",
]


def cleanup_transcript(text: str) -> str:
    cleaned = text.strip()
    if not cleaned:
        return cleaned
    for filler in FILLERS:
        cleaned = re.sub(rf"(^|[，。！？,\s]){re.escape(filler)}", r"\1", cleaned, flags=re.IGNORECASE)
        cleaned = cleaned.replace(filler, "")
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    cleaned = re.sub(r"[，,]{2,}", "，", cleaned)
    if cleaned and cleaned[-1] not in "。！？.!?":
        cleaned += "。"
    if cleaned:
        cleaned = cleaned[0].upper() + cleaned[1:] if cleaned[0].isascii() else cleaned
    return cleaned
