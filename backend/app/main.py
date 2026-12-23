from __future__ import annotations

import asyncio
import json
import logging
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

from fastapi import Depends, FastAPI, File, Form, HTTPException, Query, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import StreamingResponse
from fastapi.staticfiles import StaticFiles

logger = logging.getLogger(__name__)

from app import __version__
from app.advisor import (
    default_advisor_provider,
    run_advisor_chat,
    run_advisor_nudges,
    run_intel_scout,
    run_memory_slim,
)
from app.agent_store import get_agent_store
from app.asr.router import provider_ready, transcribe_audio
from app.auth import require_token
from app.config import get_settings
from app.models import (
    ASRResponse,
    AdvisorChatRequest,
    AdvisorChatResponse,
    AdvisorNudgesRequest,
    AdvisorNudgesResponse,
    HealthResponse,
    IntelItem,
    IntelScoutRequest,
    KnowledgeItem,
    KnowledgeItemCreate,
    Memory,
    MemoryBatchDeleteRequest,
    MemoryCreate,
    MemorySlimResponse,
    MemoryUpdate,
    SmallTask,
    SmallTaskCreate,
    SmallTaskUpdate,
    Task,
    TaskCreate,
    TaskSyncRequest,
)
from app.sorting import current_task, sort_open_tasks
from app.storage.factory import get_task_source

SGT = timezone(timedelta(hours=8))

app = FastAPI(title="Friend Day1 API", version=__version__)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

MEDIA_DIR = Path(os.environ.get("FRIEND_DAY1_MEDIA_DIR", "/opt/friend-day1/media"))
try:
    MEDIA_DIR.mkdir(parents=True, exist_ok=True)
except OSError:
    pass
app.mount("/media", StaticFiles(directory=str(MEDIA_DIR), check_dir=False), name="media")


def _now() -> str:
    return datetime.now(SGT).strftime("%Y-%m-%d %H:%M:%S")


def _build_health() -> HealthResponse:
    settings = get_settings()
    source = get_task_source()
    advisor_provider, advisor_ready = default_advisor_provider(settings)
    return HealthResponse(
        status="ok",
        version=__version__,
        storage=source.name,
        asr_provider=settings.asr_provider,
        asr_ready=provider_ready(settings),
        advisor_provider=advisor_provider,
        advisor_ready=advisor_ready,
        time=_now(),
    )


@app.get("/health", response_model=HealthResponse)
def health_root() -> HealthResponse:
    return _build_health()


@app.get("/api/health", response_model=HealthResponse)
def health() -> HealthResponse:
    return _build_health()


@app.post("/api/advisor/chat", response_model=AdvisorChatResponse, dependencies=[Depends(require_token)])
async def advisor_chat(payload: AdvisorChatRequest) -> AdvisorChatResponse:
    try:
        return await run_advisor_chat(get_settings(), payload)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc


@app.post("/api/advisor/chat/stream", dependencies=[Depends(require_token)])
async def advisor_chat_stream(payload: AdvisorChatRequest) -> StreamingResponse:
    """v0.5.1: Server-Sent Events stream of real progress stages, ending with the full chat payload."""
    queue: asyncio.Queue[dict | None] = asyncio.Queue()

    async def progress(event: dict) -> None:
        await queue.put(event)

    async def runner() -> None:
        try:
            result = await run_advisor_chat(get_settings(), payload, progress=progress)
            await queue.put({"type": "done", "payload": result.model_dump(mode="json")})
        except ValueError as exc:
            await queue.put({"type": "error", "status": 400, "detail": str(exc)})
        except Exception as exc:  # noqa: BLE001
            logger.warning("advisor stream failed: %s", exc)
            await queue.put({"type": "error", "status": 502, "detail": str(exc)})
        finally:
            await queue.put(None)

    async def event_stream():
        task = asyncio.create_task(runner())
        # Open the stream immediately so the client sees activity right away.
        yield ": connected\n\n"
        try:
            while True:
                try:
                    item = await asyncio.wait_for(queue.get(), timeout=15)
                except asyncio.TimeoutError:
                    yield ": keepalive\n\n"
                    continue
                if item is None:
                    break
                yield f"data: {json.dumps(item, ensure_ascii=False)}\n\n"
        finally:
            if not task.done():
                task.cancel()

    return StreamingResponse(
        event_stream(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache, no-transform",
            "X-Accel-Buffering": "no",
            "Connection": "keep-alive",
        },
    )


@app.post("/api/advisor/nudges", response_model=AdvisorNudgesResponse, dependencies=[Depends(require_token)])
async def advisor_nudges(payload: AdvisorNudgesRequest) -> AdvisorNudgesResponse:
    try:
        return await run_advisor_nudges(get_settings(), payload)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc


# ---------- Legacy Tasks (Watch / Boss Sheet) ----------

@app.get("/api/tasks", response_model=list[Task], dependencies=[Depends(require_token)])
def list_tasks() -> list[Task]:
    source = get_task_source()
    tasks = source.list_tasks()
    open_ids = {task.id for task in sort_open_tasks(tasks)}
    ordered_open = sort_open_tasks(tasks)
    done = [task for task in tasks if task.id not in open_ids]
    return ordered_open + done


@app.get("/api/tasks/current", dependencies=[Depends(require_token)])
def get_current_task() -> dict:
    source = get_task_source()
    task = current_task(source.list_tasks())
    if task is None:
        return {"task": None, "message": "当前没有待办"}
    return {"task": task, "message": "ok"}


@app.post("/api/tasks", response_model=Task, dependencies=[Depends(require_token)])
def create_task(payload: TaskCreate) -> Task:
    if not payload.title.strip():
        raise HTTPException(status_code=400, detail="任务内容不能为空")
    return get_task_source().create_task(payload)


@app.post("/api/tasks/{task_id}/complete", response_model=Task, dependencies=[Depends(require_token)])
def complete_task(task_id: str) -> Task:
    try:
        return get_task_source().complete_task(task_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail="任务不存在") from exc


@app.post("/api/tasks/{task_id}/skip", response_model=Task, dependencies=[Depends(require_token)])
def skip_task(task_id: str) -> Task:
    try:
        return get_task_source().skip_task(task_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail="任务不存在") from exc


@app.post("/api/tasks/sync", dependencies=[Depends(require_token)])
def sync_tasks(payload: TaskSyncRequest) -> dict:
    tasks = get_task_source().sync_tasks(payload.tasks)
    ordered = sort_open_tasks(tasks)
    return {
        "tasks": ordered,
        "current": ordered[0] if ordered else None,
        "synced_at": _now(),
    }


# ---------- v0.5 Long-term Memories & Memory Slim ----------

@app.get("/api/memories", response_model=list[Memory], dependencies=[Depends(require_token)])
def list_memories() -> list[Memory]:
    return get_agent_store().list_memories(active_only=True)


@app.post("/api/memories", response_model=Memory, dependencies=[Depends(require_token)])
def create_memory(payload: MemoryCreate) -> Memory:
    if not payload.resolved_fact():
        raise HTTPException(status_code=400, detail="记忆内容不能为空")
    return get_agent_store().create_memory(payload)


@app.patch("/api/memories/{memory_id}", response_model=Memory, dependencies=[Depends(require_token)])
def update_memory(memory_id: str, payload: MemoryUpdate) -> Memory:
    if payload.fact is not None and not payload.fact.strip():
        raise HTTPException(status_code=400, detail="记忆内容不能为空")
    updated = get_agent_store().update_memory(memory_id, payload)
    if not updated:
        raise HTTPException(status_code=404, detail="记忆不存在")
    return updated


@app.delete("/api/memories/{memory_id}", dependencies=[Depends(require_token)])
def delete_memory(memory_id: str) -> dict:
    deleted = get_agent_store().delete_memory(memory_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="记忆不存在")
    return {"deleted": True, "id": memory_id}


@app.post("/api/memories/batch-delete", dependencies=[Depends(require_token)])
def batch_delete_memories(payload: MemoryBatchDeleteRequest) -> dict:
    count = get_agent_store().batch_delete_memories(payload.ids)
    return {"deleted_count": count}


@app.post("/api/memories/slim", response_model=MemorySlimResponse, dependencies=[Depends(require_token)])
async def slim_memories() -> MemorySlimResponse:
    return await run_memory_slim(get_settings(), get_agent_store())


# ---------- v0.5 Small Tasks (Separate from ONE Focus Mission) ----------

@app.get("/api/small-tasks", response_model=list[SmallTask], dependencies=[Depends(require_token)])
def list_small_tasks() -> list[SmallTask]:
    return get_agent_store().list_small_tasks()


@app.post("/api/small-tasks", response_model=SmallTask, dependencies=[Depends(require_token)])
def create_small_task(payload: SmallTaskCreate) -> SmallTask:
    if not payload.title.strip():
        raise HTTPException(status_code=400, detail="小事内容不能为空")
    return get_agent_store().create_small_task(payload)


@app.patch("/api/small-tasks/{task_id}", response_model=SmallTask, dependencies=[Depends(require_token)])
def update_small_task(task_id: str, payload: SmallTaskUpdate) -> SmallTask:
    if payload.title is not None and not payload.title.strip():
        raise HTTPException(status_code=400, detail="小事内容不能为空")
    updated = get_agent_store().update_small_task(task_id, payload)
    if not updated:
        raise HTTPException(status_code=404, detail="小事不存在")
    return updated


@app.delete("/api/small-tasks/{task_id}", dependencies=[Depends(require_token)])
def delete_small_task(task_id: str) -> dict:
    deleted = get_agent_store().delete_small_task(task_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="小事不存在")
    return {"deleted": True, "id": task_id}


@app.post("/api/small-tasks/clear-done", dependencies=[Depends(require_token)])
def clear_done_small_tasks() -> dict:
    count = get_agent_store().clear_done_small_tasks()
    return {"cleared_count": count}


# ---------- v0.5 Knowledge Library ----------

@app.get("/api/knowledge", response_model=list[KnowledgeItem], dependencies=[Depends(require_token)])
def list_knowledge(
    category: Optional[str] = Query(default=None),
    q: Optional[str] = Query(default=None),
) -> list[KnowledgeItem]:
    return get_agent_store().list_knowledge(category=category, q=q, limit=100)


@app.post("/api/knowledge", response_model=KnowledgeItem, dependencies=[Depends(require_token)])
def create_knowledge(payload: KnowledgeItemCreate) -> KnowledgeItem:
    if not payload.title.strip() or not payload.full_text.strip():
        raise HTTPException(status_code=400, detail="标题和正文不能为空")
    return get_agent_store().upsert_knowledge(payload)


# ---------- v0.5 Hourly Intel ----------

@app.get("/api/intel", response_model=list[IntelItem], dependencies=[Depends(require_token)])
def list_intel() -> list[IntelItem]:
    return get_agent_store().list_intel(limit=30)


@app.post("/api/intel/scout", response_model=IntelItem, dependencies=[Depends(require_token)])
async def scout_intel(payload: Optional[IntelScoutRequest] = None) -> IntelItem:
    topic = payload.topic if payload else None
    return await run_intel_scout(get_settings(), get_agent_store(), focus_topic=topic)


# ---------- ASR ----------

async def _handle_asr(
    file: UploadFile,
    cleanup: bool | None,
    detect_intent: bool,
    source: str,
) -> ASRResponse:
    audio = await file.read()
    if not audio:
        raise HTTPException(status_code=400, detail="音频为空")
    result = await transcribe_audio(
        get_settings(),
        audio,
        filename=file.filename or "audio.m4a",
        content_type=file.content_type or "audio/mp4",
        cleanup=cleanup,
        detect_intent=detect_intent,
    )
    resp = result.response
    if resp.intent == "add_task" and result.task_title:
        created = get_task_source().create_task(TaskCreate(title=result.task_title, source=source))
        resp.created_task_id = created.id
        resp.action_summary = f"已自动加入任务：{created.title}"
    elif resp.intent == "add_memory" and result.memory_text:
        created = get_agent_store().create_memory(MemoryCreate(text=result.memory_text, source=source))
        resp.created_memory_id = created.id
        preview = created.fact if len(created.fact) <= 28 else created.fact[:27] + "…"
        resp.action_summary = f"已存入记忆库：{preview}"
    return resp


@app.post("/api/asr/transcribe", response_model=ASRResponse, dependencies=[Depends(require_token)])
async def asr_transcribe(
    file: UploadFile = File(...),
    cleanup: bool | None = Form(default=None),
    detect_intent: bool = Form(default=True),
    source: str = Form(default="手表"),
) -> ASRResponse:
    return await _handle_asr(file=file, cleanup=cleanup, detect_intent=detect_intent, source=source)


@app.post("/api/asr", response_model=ASRResponse, dependencies=[Depends(require_token)])
async def asr_alias(
    file: UploadFile = File(...),
    cleanup: bool | None = Form(default=None),
    detect_intent: bool = Form(default=True),
    source: str = Form(default="手表"),
) -> ASRResponse:
    return await _handle_asr(file=file, cleanup=cleanup, detect_intent=detect_intent, source=source)
