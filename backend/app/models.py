from __future__ import annotations

from datetime import datetime
from enum import Enum
from typing import Any, Literal, Optional

from pydantic import BaseModel, Field


class Priority(str, Enum):
    p0 = "P0"
    p1 = "P1"
    p2 = "P2"


class TaskStatus(str, Enum):
    pending = "未完成"
    doing = "进行中"
    done = "已完成"
    skipped = "跳过"


PRIORITY_RANK = {
    Priority.p0: 0,
    Priority.p1: 1,
    Priority.p2: 2,
}

PRIORITY_ALIASES = {
    "p0": Priority.p0,
    "0": Priority.p0,
    "高": Priority.p0,
    "high": Priority.p0,
    "紧急": Priority.p0,
    "p1": Priority.p1,
    "1": Priority.p1,
    "中": Priority.p1,
    "medium": Priority.p1,
    "默认": Priority.p1,
    "p2": Priority.p2,
    "2": Priority.p2,
    "低": Priority.p2,
    "low": Priority.p2,
}

DONE_STATUSES = {"已完成", "完成", "已接好休眠", "done", "completed", "closed"}
OPEN_STATUSES = {
    "未完成",
    "进行中",
    "等老板确认",
    "跳过",
    "pending",
    "doing",
    "open",
    "todo",
    "in_progress",
    "",
}
DEFAULT_ACTIVE_STATUSES = ("进行中", "等老板确认", "todo", "in_progress", "pending", "未完成")
DEFAULT_INACTIVE_STATUSES = ("已完成", "已接好休眠", "完成", "done", "completed", "closed")


def normalize_priority(value: object) -> Priority:
    if value is None:
        return Priority.p1
    if isinstance(value, Priority):
        return value
    raw = str(getattr(value, "value", value)).strip()
    if not raw:
        return Priority.p1
    if raw.upper() in {p.value for p in Priority}:
        return Priority(raw.upper())
    return PRIORITY_ALIASES.get(raw.lower(), Priority.p1)


def _status_set(values: object, fallback: set[str]) -> set[str]:
    if values is None:
        return {item.lower() for item in fallback}
    if isinstance(values, str):
        items = [part.strip() for part in values.split(",") if part.strip()]
        return {item.lower() for item in items} if items else {item.lower() for item in fallback}
    return {str(item).strip().lower() for item in values if str(item).strip()}


def is_done_status(value: object, inactive_statuses: object = None) -> bool:
    if value is None:
        return False
    inactive = _status_set(inactive_statuses, DONE_STATUSES)
    return str(value).strip().lower() in inactive


def is_active_status(value: object, active_statuses: object = None, inactive_statuses: object = None) -> bool:
    raw = "" if value is None else str(value).strip()
    if is_done_status(raw, inactive_statuses):
        return False
    if not raw:
        return True
    if active_statuses is None:
        return True
    active = _status_set(active_statuses, set(DEFAULT_ACTIVE_STATUSES))
    return raw.lower() in active


class Task(BaseModel):
    id: str
    title: str
    status: str = TaskStatus.pending.value
    priority: Priority = Priority.p1
    row_index: int = 0
    skip_rank: int = 0
    note: str = ""
    source: str = ""
    created_at: Optional[str] = None
    completed_at: Optional[str] = None
    active: bool = True

    @property
    def is_done(self) -> bool:
        return is_done_status(self.status)

    @property
    def is_open(self) -> bool:
        return self.active and not self.is_done

    @property
    def short_title(self) -> str:
        text = self.title.strip()
        return text if len(text) <= 16 else text[:15] + "…"


class TaskCreate(BaseModel):
    id: Optional[str] = None
    title: str
    priority: Optional[str] = None
    note: str = ""
    source: str = "主App"


class TaskSyncItem(BaseModel):
    id: str
    title: Optional[str] = None
    status: Optional[str] = None
    priority: Optional[str] = None
    note: Optional[str] = None
    source: Optional[str] = None
    completed_at: Optional[str] = None
    created_at: Optional[str] = None
    row_index: Optional[int] = None
    skip_rank: Optional[int] = None


class TaskSyncRequest(BaseModel):
    tasks: list[TaskSyncItem] = Field(default_factory=list)
    client_updated_at: Optional[str] = None


MemoryCategory = Literal["profile", "project", "pitfall", "rule"]
VALID_MEMORY_CATEGORIES = {"profile", "project", "pitfall", "rule"}


class MemoryCreate(BaseModel):
    category: MemoryCategory = "profile"
    fact: Optional[str] = None
    text: Optional[str] = None
    source: str = "主App"
    kind: str = "voice_memory"

    def resolved_fact(self) -> str:
        return (self.fact if self.fact is not None else (self.text or "")).strip()


class MemoryUpdate(BaseModel):
    fact: Optional[str] = None
    category: Optional[MemoryCategory] = None
    status: Optional[Literal["active", "archived"]] = None


class Memory(BaseModel):
    id: str
    category: str = "profile"
    fact: str = ""
    text: str = ""
    status: str = "active"
    source: str = "主App"
    kind: str = "voice_memory"
    created_at: str
    updated_at: str = ""


class MemoryBatchDeleteRequest(BaseModel):
    ids: list[str] = Field(default_factory=list)


class MemorySlimCandidate(BaseModel):
    id: str
    category: str
    fact: str
    reason: str


class MemorySlimResponse(BaseModel):
    candidates: list[MemorySlimCandidate] = Field(default_factory=list)
    total_checked: int = 0


class SmallTaskCreate(BaseModel):
    title: str


class SmallTaskUpdate(BaseModel):
    title: Optional[str] = None
    done: Optional[bool] = None


class SmallTask(BaseModel):
    id: str
    title: str
    done: bool = False
    created_at: str
    done_at: Optional[str] = None


KnowledgeCategory = Literal["money_directions", "cases_and_data", "agent_tips"]
KnowledgeTier = Literal["L0", "L1", "L2", "general"]


class KnowledgeItemCreate(BaseModel):
    id: Optional[str] = None
    category: KnowledgeCategory = "money_directions"
    sub_topic: str = ""
    tier: KnowledgeTier = "general"
    title: str
    summary: str = ""
    full_text: str
    images: list[str] = Field(default_factory=list)
    source_url: str = ""
    created_at: Optional[str] = None


class KnowledgeItem(BaseModel):
    id: str
    category: str
    sub_topic: str = ""
    tier: str = "general"
    title: str
    summary: str = ""
    full_text: str
    images: list[str] = Field(default_factory=list)
    source_url: str = ""
    created_at: str


class IntelItem(BaseModel):
    id: str
    topic: str = ""
    title: str
    body: str
    source_url: str = ""
    created_at: str
    is_read: bool = False


class IntelScoutRequest(BaseModel):
    topic: Optional[str] = None


class ASRResponse(BaseModel):
    text: str
    raw_text: str
    provider: str
    cleaned: bool
    mock: bool = False
    intent: str = "dictate"
    action_summary: str = ""
    created_task_id: Optional[str] = None
    created_memory_id: Optional[str] = None


class AdvisorMissionContext(BaseModel):
    title: str = ""
    summary: str = ""
    first_step: str = ""
    verdict: str = ""
    fatal_flaw: str = ""


class AdvisorHistoryItem(BaseModel):
    role: Literal["user", "assistant"]
    content: str


class QuickOption(BaseModel):
    label: str
    prompt: str
    kind: Literal["angle", "step", "digest", "lock"] = "angle"


class SuggestedMission(BaseModel):
    title: str
    first_step: str
    summary: str = ""


class AdvisorChatRequest(BaseModel):
    mode: Literal["evaluate", "coach"] = "evaluate"
    message: str = ""
    image_base64: Optional[str] = None
    image_mime_type: str = "image/jpeg"
    current_mission: Optional[AdvisorMissionContext] = None
    active_mission: Optional[AdvisorMissionContext] = None
    advisor_name: Optional[str] = None
    history: list[AdvisorHistoryItem] = Field(default_factory=list)
    custom_provider: Optional[str] = None
    custom_api_key: Optional[str] = None
    custom_model: Optional[str] = None

    def resolved_mission(self) -> Optional[AdvisorMissionContext]:
        mission = self.active_mission or self.current_mission
        if mission and (mission.title.strip() or mission.first_step.strip()):
            return mission
        return None


class AdvisorEvaluation(BaseModel):
    verdict: Literal["go", "adjust", "drop"]
    verdict_label: str
    summary: str
    fatal_flaw: str
    how_to_fix: str
    suggested_title: str
    first_step: str


class AdvisorChatResponse(BaseModel):
    mode: Literal["evaluate", "coach"]
    provider: str
    model: str
    reply: str
    card_prompt: str = ""
    quick_options: list[QuickOption] = Field(default_factory=list)
    suggested_first_step: Optional[str] = None
    suggested_mission: Optional[SuggestedMission] = None
    captured_memories: list[str] = Field(default_factory=list)
    captured_small_task: Optional[str] = None
    # Backward-compatible v0.4.0 fields
    evaluation: Optional[AdvisorEvaluation] = None
    verdict: Optional[str] = None
    verdict_label: Optional[str] = None
    summary: Optional[str] = None
    fatal_flaw: Optional[str] = None
    how_to_fix: Optional[str] = None
    suggested_title: Optional[str] = None
    first_step: Optional[str] = None
    next_step: Optional[str] = None
    vision_supported: bool = False
    vision_notice: Optional[str] = None
    # v0.5.1: live web search proof + progress steps
    search_sources: list[dict[str, str]] = Field(default_factory=list)
    searched_query: str = ""
    searched: bool = False
    steps: list[dict[str, str]] = Field(default_factory=list)


class AdvisorNudgesRequest(BaseModel):
    mission_title: str
    first_step: str = ""
    recent_context: str = ""
    advisor_name: str = "军师"
    count: int = 10
    custom_provider: Optional[str] = None
    custom_api_key: Optional[str] = None
    custom_model: Optional[str] = None
    byok: Optional[dict[str, Any]] = None


class AdvisorNudgeItem(BaseModel):
    title: str
    body: str


class AdvisorNudgesResponse(BaseModel):
    provider: str
    model: str
    nudges: list[AdvisorNudgeItem] = Field(default_factory=list)


class HealthResponse(BaseModel):
    status: str = "ok"
    version: str
    storage: str
    asr_provider: str
    asr_ready: bool
    advisor_provider: str = "none"
    advisor_ready: bool = False
    time: str
