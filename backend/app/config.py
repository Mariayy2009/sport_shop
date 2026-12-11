"""Настройки сервера: берутся из переменных окружения или файла .env."""
import os

from dotenv import load_dotenv

load_dotenv(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env"))

DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql+psycopg://postgres:postgres@localhost:5432/sport_shop",
)
SHOP_PORT = int(os.environ.get("SHOP_PORT", "8080"))


def _jwt_secret() -> str:
    """Ключ подписи токенов входа. Берётся из JWT_SECRET в .env; если его
    нет — создаётся один раз и хранится в файле .jwt_secret рядом с .env
    (файл не попадает в Git). Ключ знает только сервер."""
    if os.environ.get("JWT_SECRET"):
        return os.environ["JWT_SECRET"]
    import secrets
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".jwt_secret")
    if os.path.exists(path):
        with open(path, encoding="utf-8") as file:
            return file.read().strip()
    secret = secrets.token_hex(32)
    with open(path, "w", encoding="utf-8") as file:
        file.write(secret)
    return secret


JWT_SECRET = _jwt_secret()
# Сколько живёт вход без повторного ввода пароля.
TOKEN_DAYS = int(os.environ.get("TOKEN_DAYS", "30"))
