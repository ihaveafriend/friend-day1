from fastapi import Header, HTTPException, status

from app.config import get_settings


async def require_token(authorization: str | None = Header(default=None), x_api_token: str | None = Header(default=None)) -> None:
    expected = get_settings().friend_day1_api_token.strip()
    if not expected:
        return
    provided = ""
    if authorization and authorization.lower().startswith("bearer "):
        provided = authorization[7:].strip()
    elif x_api_token:
        provided = x_api_token.strip()
    if provided != expected:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="无效的访问令牌")
