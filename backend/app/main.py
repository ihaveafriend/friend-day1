from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import Depends, FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware

from app import __version__
from app.advisor import default_advisor_provider, run_advisor_chat, run_advisor_nudges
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
    Memory,
    MemoryCreate,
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


@app.post("/api/advisor/nudges", response_model=AdvisorNudgesResponse, dependencies=[Depends(require_token)])
async def advisor_nudges(payload: AdvisorNudgesRequest) -> AdvisorNudgesResponse:
    try:
        return await run_advisor_nudges(get_settings(), payload)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc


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


@app.get("/api/memories", response_model=list[Memory], dependencies=[Depends(require_token)])
def list_memories() -> list[Memory]:
    return get_task_source().list_memories()


@app.post("/api/memories", response_model=Memory, dependencies=[Depends(require_token)])
def create_memory(payload: MemoryCreate) -> Memory:
    if not payload.text.strip():
        raise HTTPException(status_code=400, detail="记忆内容不能为空")
    return get_task_source().create_memory(payload)


@app.delete("/api/memories/{memory_id}", dependencies=[Depends(require_token)])
def delete_memory(memory_id: str) -> dict:
    deleted = get_task_source().delete_memory(memory_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="记忆不存在")
    return {"deleted": True, "id": memory_id}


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
        created = get_task_source().create_memory(MemoryCreate(text=result.memory_text, source=source))
        resp.created_memory_id = created.id
        preview = created.text if len(created.text) <= 28 else created.text[:27] + "…"
        resp.action_summary = f"已存入记忆库：{preview}"
    return resp


@app.post("/api/asr/transcribe", response_model=ASRResponse, dependencies=[Depends(require_token)])
async def asr_transcribe(
    file: UploadFile = File(...),
    cleanup: bool | None = Form(default=None),
    detect_intent: bool = Form(default=False),
    source: str = Form(default="主App"),
) -> ASRResponse:
    return await _handle_asr(file, cleanup, detect_intent, source)


@app.post("/api/asr", response_model=ASRResponse, dependencies=[Depends(require_token)])
async def asr_alias(
    file: UploadFile = File(...),
    cleanup: bool | None = Form(default=None),
    detect_intent: bool = Form(default=False),
    source: str = Form(default="主App"),
) -> ASRResponse:
    return await _handle_asr(file, cleanup, detect_intent, source)
