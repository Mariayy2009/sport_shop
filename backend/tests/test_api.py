"""Проверка API каталога на настоящем PostgreSQL.

Нужна отдельная тестовая база (она очищается!):
  TEST_DATABASE_URL=postgresql+psycopg://postgres:пароль@localhost:5432/sport_shop_test
  pytest
"""
import os
import subprocess
import sys

import pytest

TEST_URL = os.environ.get("TEST_DATABASE_URL")
if not TEST_URL:
    pytest.skip("Задайте TEST_DATABASE_URL — адрес отдельной тестовой базы",
                allow_module_level=True)
os.environ["DATABASE_URL"] = TEST_URL

from fastapi.testclient import TestClient  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


@pytest.fixture(scope="module")
def client():
    env = {**os.environ, "DATABASE_URL": TEST_URL}
    for command in (["create_db.py"], ["-m", "alembic", "upgrade", "head"], ["seed.py", "--reset"]):
        subprocess.run([sys.executable, *command], cwd=ROOT, env=env, check=True)
    from app.main import app
    with TestClient(app) as test_client:
        yield test_client


def names(response):
    return {item["name"] for item in response.json()}


def test_health(client):
    body = client.get("/health").json()
    assert body["status"] == "ok"
    assert body["database"].startswith("PostgreSQL")
    assert body["products"] == 57


def test_reference_data(client):
    sports = client.get("/sports").json()
    assert [s["name"] for s in sports][:2] == ["Волейбол", "Бег"]
    assert len(client.get("/categories").json()) == 6
    assert sports[-1]["name"] == "Для всех видов спорта"


def test_product_matches_app_format(client):
    product = client.get("/products/1").json()
    # Те же поля, что читает Product.fromJson в приложении.
    assert set(product) == {
        "id", "name", "description", "price", "category_id", "sport_id", "size",
        "stock", "image_url", "gallery", "variants", "brand", "material", "composition", "diet", "rating", "reviews_count",
        "category_name", "sport_name",
    }
    assert product["name"] == "Волейбольная форма"
    assert product["category_name"] == "Одежда"
    assert isinstance(product["price"], float)
    assert client.get("/products/9999").status_code == 404
    uniform = next(p for p in client.get("/products").json()
                   if p["name"] == "Форма волейбольная женская")
    assert len(uniform["gallery"]) == 7
    assert {v["name"] for v in uniform["variants"]} >= {"Розовая", "Синяя"}
    # Поиск без разницы языка.
    found = client.get("/products", params={"query": "адидас"}).json()
    assert any("Adidas" in p["name"] for p in found)


def test_filters(client):
    assert len(client.get("/products").json()) == 57
    volleyball = client.get("/products", params={"sport_id": 1}).json()
    # Спортпит «Для всех видов спорта» виден в каталоге каждого спорта.
    assert {p["sport_name"] for p in volleyball} == {"Волейбол", "Для всех видов спорта"}
    # Размер ищется целиком: «M» не совпадает с «XL» или «12oz».
    sized = client.get("/products", params={"size": "M"}).json()
    assert all("M" in p["size"].split(",") for p in sized)
    cheap = client.get("/products", params={"max_price": 2000}).json()
    assert cheap and all(p["price"] <= 2000 for p in cheap)
    assert client.get("/products", params={"min_price": -1}).status_code == 422


def test_search_cyrillic_any_case(client):
    assert names(client.get("/products", params={"query": "КРОССОВКИ"})) == names(
        client.get("/products", params={"query": "кроссовки"})
    )
    assert "Кроссовки для бега" in names(client.get("/products", params={"query": "кроссовки"}))


# --- Этап 2: вход через сервер ---------------------------------------------

def login(client, email, password):
    return client.post("/auth/login", json={"email": email, "password": password})


def test_demo_login_upgrades_old_hash_to_bcrypt(client):
    from sqlalchemy import select
    from app.db import SessionLocal
    from app.models import User
    response = login(client, "Maria@mail.kz", "Maria123")
    assert response.status_code == 200
    body = response.json()
    assert body["user"]["id"] == 2  # тот же номер, что на телефоне
    assert body["user"]["first_name"] == "Мария"
    assert "password_hash" not in body["user"]
    with SessionLocal() as session:
        stored = session.scalar(select(User.password_hash).where(User.id == 2))
    assert stored.startswith("$2")  # старый хеш заменён на bcrypt
    # После замены вход по-прежнему работает.
    assert login(client, "maria@mail.kz", "Maria123").status_code == 200


def test_login_errors_point_to_field(client):
    wrong = login(client, "maria@mail.kz", "Wrong1234")
    assert wrong.status_code == 401
    assert wrong.json()["detail"]["field"] == "password"
    missing = login(client, "nobody@mail.kz", "Maria123")
    assert missing.status_code == 404
    assert missing.json()["detail"]["field"] == "email"


def test_seller_has_shop_name(client):
    body = login(client, "budo@sport.kz", "Seller123").json()
    assert body["user"]["shop_name"] == "Budo Pro"


def test_me_requires_valid_token(client):
    token = login(client, "admin@sport.kz", "Admin123").json()["token"]
    me = client.get("/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200 and me.json()["role"] == "admin"
    assert client.get("/auth/me").status_code == 401
    fake = token[:-3] + ("aaa" if not token.endswith("aaa") else "bbb")
    assert client.get("/auth/me", headers={"Authorization": f"Bearer {fake}"}).status_code == 401


def test_register_then_login(client):
    data = {"email": "new.buyer@mail.kz", "password": "Buyer1234",
            "first_name": "Асель", "last_name": "К."}
    created = client.post("/auth/register", json=data)
    assert created.status_code == 201
    assert created.json()["user"]["role"] == "customer"
    assert client.post("/auth/register", json=data).status_code == 409
    weak = client.post("/auth/register", json={**data, "email": "x@mail.kz", "password": "short"})
    assert weak.status_code == 422 and weak.json()["detail"]["field"] == "password"
    assert login(client, "new.buyer@mail.kz", "Buyer1234").status_code == 200
