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


class MemoryCreate(BaseModel):
    text: str
    source: str = "主App"
    kind: str = "voice_memory"


class Memory(BaseModel):
    id: str
    text: str
    source: str
    kind: str
    created_at: str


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
    card_prompt: str = "想先聊哪一块？"
    quick_options: list[QuickOption] = Field(default_factory=list)
    suggested_first_step: Optional[str] = None
    suggested_mission: Optional[SuggestedMission] = None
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


class AdvisorNudgesRequest(BaseModel):
    mission_title: str
    first_step: str = ""
    recent_context: str = ""
    advisor_name: str = "军师"
    count: int = Field(default=10, ge=1, le=16)
    byok: Optional[dict[str, Any]] = None
    custom_provider: Optional[str] = None
    custom_api_key: Optional[str] = None
    custom_model: Optional[str] = None


class AdvisorNudgeItem(BaseModel):
    title: str
    body: str


class AdvisorNudgesResponse(BaseModel):
    provider: str
    model: str
    nudges: list[AdvisorNudgeItem]


class HealthResponse(BaseModel):
    status: str
    version: str
    storage: str
    asr_provider: str
    asr_ready: bool
    advisor_provider: str = ""
    advisor_ready: bool = False
    time: str
