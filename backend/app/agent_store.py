from __future__ import annotations

import json
import re
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

from app.config import get_settings
from app.models import (
    IntelItem,
    KnowledgeItem,
    KnowledgeItemCreate,
    Memory,
    MemoryCreate,
    MemorySlimCandidate,
    MemoryUpdate,
    SmallTask,
    SmallTaskCreate,
    SmallTaskUpdate,
    VALID_MEMORY_CATEGORIES,
)

SGT = timezone(timedelta(hours=8))

CATEGORY_ORDER = {"profile": 0, "project": 1, "pitfall": 2, "rule": 3}


def _now_str() -> str:
    return datetime.now(SGT).strftime("%Y-%m-%d %H:%M:%S")


class AgentStore:
    """Lightweight SQLite store for v0.5 Coach Agent tables (memories, small_tasks, knowledge_items, intel_items)."""

    def __init__(self, db_path: Path):
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS memories (
                    id TEXT PRIMARY KEY,
                    text TEXT NOT NULL DEFAULT '',
                    source TEXT NOT NULL DEFAULT '主App',
                    kind TEXT NOT NULL DEFAULT 'voice_memory',
                    created_at TEXT NOT NULL,
                    category TEXT NOT NULL DEFAULT 'profile',
                    fact TEXT NOT NULL DEFAULT '',
                    status TEXT NOT NULL DEFAULT 'active',
                    updated_at TEXT NOT NULL DEFAULT ''
                )
                """
            )
            # Safe idempotent migration for pre-v0.5 databases
            existing_cols = {
                row["name"] for row in conn.execute("PRAGMA table_info(memories)").fetchall()
            }
            if "category" not in existing_cols:
                conn.execute("ALTER TABLE memories ADD COLUMN category TEXT NOT NULL DEFAULT 'profile'")
            if "fact" not in existing_cols:
                conn.execute("ALTER TABLE memories ADD COLUMN fact TEXT NOT NULL DEFAULT ''")
            if "status" not in existing_cols:
                conn.execute("ALTER TABLE memories ADD COLUMN status TEXT NOT NULL DEFAULT 'active'")
            if "updated_at" not in existing_cols:
                conn.execute("ALTER TABLE memories ADD COLUMN updated_at TEXT NOT NULL DEFAULT ''")

            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS small_tasks (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    done INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL,
                    done_at TEXT
                )
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS knowledge_items (
                    id TEXT PRIMARY KEY,
                    category TEXT NOT NULL,
                    sub_topic TEXT NOT NULL DEFAULT '',
                    tier TEXT NOT NULL DEFAULT 'general',
                    title TEXT NOT NULL,
                    summary TEXT NOT NULL DEFAULT '',
                    full_text TEXT NOT NULL,
                    images_json TEXT NOT NULL DEFAULT '[]',
                    source_url TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL
                )
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS intel_items (
                    id TEXT PRIMARY KEY,
                    topic TEXT NOT NULL DEFAULT '',
                    title TEXT NOT NULL,
                    body TEXT NOT NULL,
                    source_url TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL,
                    is_read INTEGER NOT NULL DEFAULT 0
                )
                """
            )

    # ---------- Memories ----------

    @staticmethod
    def _row_to_memory(row: sqlite3.Row) -> Memory:
        fact = (row["fact"] or row["text"] or "").strip()
        text = (row["text"] or fact).strip()
        category = row["category"] if row["category"] in VALID_MEMORY_CATEGORIES else "profile"
        status = row["status"] or "active"
        created_at = row["created_at"] or ""
        updated_at = row["updated_at"] or created_at
        return Memory(
            id=row["id"],
            category=category,
            fact=fact,
            text=text,
            status=status,
            source=row["source"] or "主App",
            kind=row["kind"] or "voice_memory",
            created_at=created_at,
            updated_at=updated_at,
        )

    def list_memories(self, active_only: bool = True) -> list[Memory]:
        query = "SELECT * FROM memories WHERE status = 'active' ORDER BY updated_at DESC, created_at DESC" if active_only else "SELECT * FROM memories ORDER BY updated_at DESC, created_at DESC"
        with self._connect() as conn:
            rows = conn.execute(query).fetchall()
        items = [self._row_to_memory(r) for r in rows]
        items.sort(key=lambda m: (CATEGORY_ORDER.get(m.category, 9), m.updated_at), reverse=False)
        # Keep newest first within each category
        grouped: list[Memory] = []
        for cat in ("profile", "project", "pitfall", "rule"):
            cat_items = [m for m in items if m.category == cat]
            cat_items.sort(key=lambda m: (m.updated_at or m.created_at), reverse=True)
            grouped.extend(cat_items)
        others = [m for m in items if m.category not in CATEGORY_ORDER]
        grouped.extend(others)
        return grouped

    def create_memory(self, payload: MemoryCreate) -> Memory:
        fact = payload.resolved_fact()
        now = _now_str()
        mem_id = f"m_{datetime.now(SGT).strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}"
        category = payload.category if payload.category in VALID_MEMORY_CATEGORIES else "profile"
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO memories (id, text, source, kind, created_at, category, fact, status, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, 'active', ?)
                """,
                (mem_id, fact, payload.source, payload.kind, now, category, fact, now),
            )
            row = conn.execute("SELECT * FROM memories WHERE id = ?", (mem_id,)).fetchone()
        return self._row_to_memory(row)

    def upsert_auto_memory(self, category: str, fact: str) -> Optional[Memory]:
        clean_fact = fact.strip()
        if len(clean_fact) < 4:
            return None
        clean_cat = category if category in VALID_MEMORY_CATEGORIES else "profile"
        norm_new = re.sub(r"\s+", "", clean_fact.lower())
        for existing in self.list_memories(active_only=True):
            norm_old = re.sub(r"\s+", "", existing.fact.lower())
            if norm_new == norm_old or (len(norm_new) >= 8 and (norm_new in norm_old or norm_old in norm_new)):
                return None
        return self.create_memory(
            MemoryCreate(category=clean_cat, fact=clean_fact, source="Coach", kind="auto_memory")
        )

    def update_memory(self, memory_id: str, payload: MemoryUpdate) -> Optional[Memory]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM memories WHERE id = ?", (memory_id,)).fetchone()
            if not row:
                return None
            new_fact = payload.fact.strip() if payload.fact is not None else (row["fact"] or row["text"])
            new_cat = payload.category if payload.category is not None else (row["category"] or "profile")
            new_status = payload.status if payload.status is not None else (row["status"] or "active")
            now = _now_str()
            conn.execute(
                """
                UPDATE memories SET fact = ?, text = ?, category = ?, status = ?, updated_at = ?
                WHERE id = ?
                """,
                (new_fact, new_fact, new_cat, new_status, now, memory_id),
            )
            updated = conn.execute("SELECT * FROM memories WHERE id = ?", (memory_id,)).fetchone()
        return self._row_to_memory(updated)

    def delete_memory(self, memory_id: str) -> bool:
        with self._connect() as conn:
            cursor = conn.execute("DELETE FROM memories WHERE id = ?", (memory_id,))
        return cursor.rowcount > 0

    def batch_delete_memories(self, ids: list[str]) -> int:
        clean_ids = [i.strip() for i in ids if i and i.strip()]
        if not clean_ids:
            return 0
        placeholders = ",".join("?" for _ in clean_ids)
        with self._connect() as conn:
            cursor = conn.execute(f"DELETE FROM memories WHERE id IN ({placeholders})", clean_ids)
        return cursor.rowcount

    def find_slim_candidates_heuristic(self, memories: list[Memory]) -> list[MemorySlimCandidate]:
        candidates: dict[str, MemorySlimCandidate] = {}
        seen_norm: dict[str, Memory] = {}
        for mem in memories:
            norm = re.sub(r"[\s，。！？、,.!?;；:：]+", "", mem.fact.lower())
            if len(norm) < 5:
                candidates[mem.id] = MemorySlimCandidate(
                    id=mem.id, category=mem.category, fact=mem.fact, reason="内容过短、信息量不足"
                )
                continue
            if norm in seen_norm:
                candidates[mem.id] = MemorySlimCandidate(
                    id=mem.id, category=mem.category, fact=mem.fact, reason="与已有记忆完全重复"
                )
                continue
            # Check substring overlap with a newer/longer memory
            matched = False
            for other_norm, other_mem in seen_norm.items():
                b1 = {norm[i:i+2] for i in range(len(norm) - 1)} if len(norm) >= 2 else set()
                b2 = {other_norm[i:i+2] for i in range(len(other_norm) - 1)} if len(other_norm) >= 2 else set()
                jaccard = (len(b1 & b2) / len(b1 | b2)) if (b1 and b2) else 0.0
                if len(norm) >= 6 and (norm in other_norm or other_norm in norm or (mem.category == other_mem.category and jaccard >= 0.6)):
                    shorter = mem if len(norm) <= len(other_norm) else other_mem
                    if shorter.id not in candidates:
                        candidates[shorter.id] = MemorySlimCandidate(
                            id=shorter.id,
                            category=shorter.category,
                            fact=shorter.fact,
                            reason="与另一条更完整的记忆高度重复",
                        )
                    matched = True
                    break
            if not matched:
                seen_norm[norm] = mem
        return list(candidates.values())

    # ---------- Small Tasks ----------

    @staticmethod
    def _row_to_small_task(row: sqlite3.Row) -> SmallTask:
        return SmallTask(
            id=row["id"],
            title=row["title"],
            done=bool(row["done"]),
            created_at=row["created_at"],
            done_at=row["done_at"],
        )

    def list_small_tasks(self) -> list[SmallTask]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM small_tasks ORDER BY done ASC, created_at DESC"
            ).fetchall()
        return [self._row_to_small_task(r) for r in rows]

    def create_small_task(self, payload: SmallTaskCreate) -> SmallTask:
        title = payload.title.strip()
        now = _now_str()
        task_id = f"st_{datetime.now(SGT).strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}"
        with self._connect() as conn:
            conn.execute(
                "INSERT INTO small_tasks (id, title, done, created_at, done_at) VALUES (?, ?, 0, ?, NULL)",
                (task_id, title, now),
            )
            row = conn.execute("SELECT * FROM small_tasks WHERE id = ?", (task_id,)).fetchone()
        return self._row_to_small_task(row)

    def update_small_task(self, task_id: str, payload: SmallTaskUpdate) -> Optional[SmallTask]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM small_tasks WHERE id = ?", (task_id,)).fetchone()
            if not row:
                return None
            new_title = payload.title.strip() if payload.title is not None else row["title"]
            new_done = int(payload.done) if payload.done is not None else row["done"]
            new_done_at = row["done_at"]
            if payload.done is True and not row["done"]:
                new_done_at = _now_str()
            elif payload.done is False:
                new_done_at = None
            conn.execute(
                "UPDATE small_tasks SET title = ?, done = ?, done_at = ? WHERE id = ?",
                (new_title, new_done, new_done_at, task_id),
            )
            updated = conn.execute("SELECT * FROM small_tasks WHERE id = ?", (task_id,)).fetchone()
        return self._row_to_small_task(updated)

    def delete_small_task(self, task_id: str) -> bool:
        with self._connect() as conn:
            cursor = conn.execute("DELETE FROM small_tasks WHERE id = ?", (task_id,))
        return cursor.rowcount > 0

    def clear_done_small_tasks(self) -> int:
        with self._connect() as conn:
            cursor = conn.execute("DELETE FROM small_tasks WHERE done = 1")
        return cursor.rowcount

    # ---------- Knowledge Items ----------

    @staticmethod
    def _row_to_knowledge(row: sqlite3.Row) -> KnowledgeItem:
        try:
            images = json.loads(row["images_json"] or "[]")
            if not isinstance(images, list):
                images = []
        except Exception:
            images = []
        return KnowledgeItem(
            id=row["id"],
            category=row["category"],
            sub_topic=row["sub_topic"] or "",
            tier=row["tier"] or "general",
            title=row["title"],
            summary=row["summary"] or "",
            full_text=row["full_text"],
            images=[str(u) for u in images if u],
            source_url=row["source_url"] or "",
            created_at=row["created_at"],
        )

    def list_knowledge(
        self,
        category: Optional[str] = None,
        q: Optional[str] = None,
        limit: int = 100,
    ) -> list[KnowledgeItem]:
        clauses: list[str] = []
        params: list[object] = []
        if category and category.strip():
            clauses.append("category = ?")
            params.append(category.strip())
        if q and q.strip():
            like = f"%{q.strip()}%"
            clauses.append("(title LIKE ? OR summary LIKE ? OR full_text LIKE ? OR sub_topic LIKE ?)")
            params.extend([like, like, like, like])
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        sql = f"SELECT * FROM knowledge_items {where} ORDER BY created_at DESC LIMIT ?"
        params.append(max(1, min(limit, 200)))
        with self._connect() as conn:
            rows = conn.execute(sql, params).fetchall()
        return [self._row_to_knowledge(r) for r in rows]

    def upsert_knowledge(self, payload: KnowledgeItemCreate) -> KnowledgeItem:
        item_id = (payload.id or f"k_{uuid.uuid4().hex[:12]}").strip()
        created_at = payload.created_at or _now_str()
        summary = payload.summary.strip() or payload.full_text.strip().replace("\n", " ")[:110]
        images_json = json.dumps(payload.images, ensure_ascii=False)
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO knowledge_items (id, category, sub_topic, tier, title, summary, full_text, images_json, source_url, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    category = excluded.category,
                    sub_topic = excluded.sub_topic,
                    tier = excluded.tier,
                    title = excluded.title,
                    summary = excluded.summary,
                    full_text = excluded.full_text,
                    images_json = excluded.images_json,
                    source_url = excluded.source_url,
                    created_at = excluded.created_at
                """,
                (
                    item_id,
                    payload.category,
                    payload.sub_topic.strip(),
                    payload.tier,
                    payload.title.strip(),
                    summary,
                    payload.full_text.strip(),
                    images_json,
                    payload.source_url.strip(),
                    created_at,
                ),
            )
            row = conn.execute("SELECT * FROM knowledge_items WHERE id = ?", (item_id,)).fetchone()
        return self._row_to_knowledge(row)

    def search_relevant_knowledge(self, query: str, limit: int = 3) -> list[KnowledgeItem]:
        all_items = self.list_knowledge(limit=150)
        if not all_items:
            return []
        q_lower = query.lower()
        # Extract keywords (English words + 2-char Chinese chunks + known platform names)
        tokens = set(re.findall(r"[a-z0-9]{2,}|[\u4e00-\u9fff]{2,4}", q_lower))
        if not tokens:
            return all_items[:limit]
        scored: list[tuple[int, KnowledgeItem]] = []
        for item in all_items:
            hay_title = f"{item.title} {item.sub_topic}".lower()
            hay_body = f"{item.summary} {item.full_text[:400]}".lower()
            score = 0
            for tok in tokens:
                if tok in hay_title:
                    score += 4
                elif tok in hay_body:
                    score += 1
            if score > 0:
                scored.append((score, item))
        scored.sort(key=lambda pair: pair[0], reverse=True)
        return [item for _, item in scored[:limit]]

    # ---------- Intel Items ----------

    @staticmethod
    def _row_to_intel(row: sqlite3.Row) -> IntelItem:
        return IntelItem(
            id=row["id"],
            topic=row["topic"] or "",
            title=row["title"],
            body=row["body"],
            source_url=row["source_url"] or "",
            created_at=row["created_at"],
            is_read=bool(row["is_read"]),
        )

    def list_intel(self, limit: int = 30) -> list[IntelItem]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM intel_items ORDER BY created_at DESC LIMIT ?",
                (max(1, min(limit, 100)),),
            ).fetchall()
        return [self._row_to_intel(r) for r in rows]

    def latest_unread_intel(self, limit: int = 3) -> list[IntelItem]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM intel_items WHERE is_read = 0 ORDER BY created_at DESC LIMIT ?",
                (max(1, min(limit, 10)),),
            ).fetchall()
        if not rows:
            return self.list_intel(limit=limit)
        return [self._row_to_intel(r) for r in rows]

    def create_intel(self, topic: str, title: str, body: str, source_url: str = "") -> IntelItem:
        clean_title = title.strip()
        recent = self.list_intel(limit=15)
        norm_title = re.sub(r"\s+", "", clean_title.lower())
        for item in recent:
            if re.sub(r"\s+", "", item.title.lower()) == norm_title:
                return item
        now = _now_str()
        intel_id = f"in_{datetime.now(SGT).strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}"
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO intel_items (id, topic, title, body, source_url, created_at, is_read)
                VALUES (?, ?, ?, ?, ?, ?, 0)
                """,
                (intel_id, topic.strip(), clean_title, body.strip(), source_url.strip(), now),
            )
            row = conn.execute("SELECT * FROM intel_items WHERE id = ?", (intel_id,)).fetchone()
        return self._row_to_intel(row)


_stores: dict[str, AgentStore] = {}


def get_agent_store() -> AgentStore:
    db_file = get_settings().sqlite_file
    key = str(db_file.resolve())
    store = _stores.get(key)
    if store is None:
        store = AgentStore(db_file)
        _stores[key] = store
    return store
