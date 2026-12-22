import asyncio, httpx, json
from app import advisor
from app.config import get_settings
from app.models import AdvisorChatRequest, AdvisorNudgesRequest

def test_prompt_progress(monkeypatch):
    req = AdvisorChatRequest(message="我都网站上线了，现在要找线上朋友测试", active_mission={"title":"做网站","first_step":"约内部同事测原型"})
    sp = advisor._build_system_prompt(req)
    assert "事实更新优先" in sp and "必须以用户最新说的事实为准" in sp

def test_models(monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY","k"); get_settings.cache_clear()
    r = advisor._resolve_provider_from_params(get_settings())
    assert "llama-3.3-70b-versatile" not in r.models and "openai/gpt-oss-20b" in r.models
    get_settings.cache_clear()

def test_nudge_cache(client, monkeypatch):
    monkeypatch.setenv("GROQ_API_KEY", "k"); get_settings.cache_clear()
    advisor._nudge_cache.clear()
    calls = {"n":0}
    async def fake(**kw):
        calls["n"] += 1
        return json.dumps({"nudges":[{"title":"t","body":"b%d"%i} for i in range(10)]}), "m"
    monkeypatch.setattr(advisor, "_invoke_provider", fake)
    body={"mission_title":"A","first_step":"B","advisor_name":"军师"}
    assert client.post("/api/advisor/nudges", json=body).status_code==200
    assert client.post("/api/advisor/nudges", json=body).status_code==200
    assert calls["n"]==1
    get_settings.cache_clear()

def test_429_fallback(monkeypatch):
    advisor._groq_rate_limited_models.clear()
    seen=[]
    async def fake(resolved, model, **kw):
        seen.append(model)
        if model != "openai/gpt-oss-20b":
            req=httpx.Request("POST","https://x"); resp=httpx.Response(429, request=req, headers={"retry-after":"30"})
            raise httpx.HTTPStatusError("429", request=req, response=resp)
        return "ok"
    monkeypatch.setattr(advisor, "_call_resolved_model", fake)
    rp = advisor.ResolvedProvider("groq","k",("openai/gpt-oss-120b","qwen/qwen3.8-27b","openai/gpt-oss-20b"),False)
    out = asyncio.run(advisor._invoke_provider(resolved=rp, system_prompt="s", history=[], user_text="u"))
    assert out==("ok","openai/gpt-oss-20b")
