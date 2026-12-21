from __future__ import annotations

from abc import ABC, abstractmethod

from app.models import Memory, MemoryCreate, Task, TaskCreate, TaskSyncItem


class TaskSource(ABC):
    """Pluggable task + memory storage."""

    name: str = "base"

    @abstractmethod
    def list_tasks(self) -> list[Task]:
        raise NotImplementedError

    @abstractmethod
    def get_task(self, task_id: str) -> Task | None:
        raise NotImplementedError

    @abstractmethod
    def create_task(self, payload: TaskCreate) -> Task:
        raise NotImplementedError

    @abstractmethod
    def complete_task(self, task_id: str) -> Task:
        raise NotImplementedError

    @abstractmethod
    def skip_task(self, task_id: str) -> Task:
        raise NotImplementedError

    @abstractmethod
    def sync_tasks(self, items: list[TaskSyncItem]) -> list[Task]:
        raise NotImplementedError

    @abstractmethod
    def list_memories(self) -> list[Memory]:
        raise NotImplementedError

    @abstractmethod
    def create_memory(self, payload: MemoryCreate) -> Memory:
        raise NotImplementedError

    @abstractmethod
    def delete_memory(self, memory_id: str) -> bool:
        raise NotImplementedError
