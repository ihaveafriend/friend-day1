from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    friend_day1_api_token: str = ""
    sqlite_path: str = "./data/friend_day1.db"

    google_sheet_id: str = ""
    google_sheet_name: str = "Sheet1"
    google_service_account_file: str = ""
    google_sheet_col_id: str = "任务编号"
    google_sheet_col_title: str = "任务"
    google_sheet_col_status: str = "状态"
    google_sheet_col_priority: str = "优先级"
    google_sheet_col_note: str = "交接说明"
    google_sheet_col_completed_at: str = "更新时间"
    google_sheet_col_created_at: str = "更新时间"
    google_sheet_col_source: str = "发起方"
    google_sheet_active_statuses: str = "进行中,等老板确认,todo,in_progress,pending,未完成"
    google_sheet_inactive_statuses: str = "已完成,已接好休眠,完成,done,completed,closed"
    google_sheet_new_status: str = "进行中"
    google_sheet_done_status: str = "已完成"

    asr_provider: str = "groq"
    asr_cleanup: bool = True
    groq_api_key: str = ""
    groq_asr_model: str = "whisper-large-v3-turbo"
    groq_llm_model: str = "qwen/qwen3.8-27b"
    groq_advisor_model: str = "openai/gpt-oss-120b"
    groq_advisor_fallback_model: str = "qwen/qwen3.8-27b"

    gemini_api_key: str = ""
    gemini_model: str = "gemini-3.5-flash-lite"
    deepseek_api_key: str = ""
    deepseek_model: str = "deepseek-chat"
    openai_api_key: str = ""
    openai_model: str = "gpt-4o-mini"
    anthropic_api_key: str = ""
    anthropic_model: str = "claude-3-5-sonnet-latest"

    deepgram_api_key: str = ""
    deepgram_asr_model: str = "nova-2"
    bailian_api_key: str = ""
    bailian_asr_model: str = "paraformer-v2"

    @property
    def sqlite_file(self) -> Path:
        path = Path(self.sqlite_path)
        path.parent.mkdir(parents=True, exist_ok=True)
        return path

    @property
    def sheets_enabled(self) -> bool:
        return bool(self.google_sheet_id.strip() and self.google_service_account_file.strip())


@lru_cache
def get_settings() -> Settings:
    return Settings()
