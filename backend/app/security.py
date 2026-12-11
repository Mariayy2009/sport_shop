"""Пароли и токены входа.

Пароли — bcrypt (медленный хеш с солью: перебор паролей по украденной
базе занимает годы). Демо-аккаунты пришли из приложения со старым
хешем SHA-256; такой хеш принимается один раз и сразу заменяется на
bcrypt — так переносят пользователей при смене алгоритма.

Токен — JWT, подписанный ключом сервера: телефон хранит его вместо
пароля и показывает при каждом запросе.
"""
import hashlib
import hmac
from datetime import datetime, timedelta, timezone

import bcrypt
import jwt

from .config import JWT_SECRET, TOKEN_DAYS

_LEGACY_SALT = "sport_shop_local_salt_v1"


def hash_password(password: str) -> str:
    return bcrypt.hashpw(password.encode("utf-8"), bcrypt.gensalt(rounds=12)).decode("ascii")


def verify_password(password: str, stored: str) -> tuple[bool, bool]:
    """(пароль верный, нужно ли перехешировать в bcrypt)."""
    if stored.startswith("$2"):
        return bcrypt.checkpw(password.encode("utf-8"), stored.encode("ascii")), False
    legacy = hashlib.sha256(f"{_LEGACY_SALT}:{password}".encode("utf-8")).hexdigest()
    ok = hmac.compare_digest(legacy, stored)
    return ok, ok


def create_token(user_id: int) -> str:
    now = datetime.now(timezone.utc)
    payload = {"sub": str(user_id), "iat": now, "exp": now + timedelta(days=TOKEN_DAYS)}
    return jwt.encode(payload, JWT_SECRET, algorithm="HS256")


def read_token(token: str) -> int | None:
    """Номер пользователя из токена или None, если токен поддельный или истёк."""
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=["HS256"])
        return int(payload["sub"])
    except (jwt.PyJWTError, KeyError, ValueError):
        return None
