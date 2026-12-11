"""Заполняет каталог и демо-аккаунты данными из seed/catalog.json.

Файл выгружен из приложения (flutter test tools/export_seed_test.dart),
поэтому номера товаров совпадают с базой на телефоне.

  python seed.py           — заполнить, только если каталог пустой
  python seed.py --reset   — очистить каталог и заполнить заново
"""
import json
import os
import sys

from sqlalchemy import delete, func, select, text

from app.db import SessionLocal
from datetime import datetime

from app.models import Category, Product, Seller, Sport, User

# Поля каталога, которые есть на сервере (в приложении их больше:
# продавец, модерация, отсканированная примерка — появятся позже).
PRODUCT_COLUMNS = {column.key for column in Product.__table__.columns}


def product_row(row: dict) -> dict:
    return {key: value for key, value in row.items() if key in PRODUCT_COLUMNS}

FIXTURE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "seed", "catalog.json")


def _dated(row: dict) -> dict:
    row = dict(row)
    row["created_at"] = datetime.fromisoformat(row["created_at"])
    return row


def seed_users(session, data: dict) -> int:
    """Добавляет демо-аккаунты, которых ещё нет (по номеру и email).
    Существующих не трогает: пароль, сменённый на сервере, сохранится."""
    ids = set(session.scalars(select(User.id)))
    emails = {e.lower() for e in session.scalars(select(User.email))}
    new = [row for row in data.get("users", [])
           if row["id"] not in ids and row["email"].lower() not in emails]
    session.add_all(User(**_dated(row)) for row in new)
    session.flush()
    users = set(session.scalars(select(User.id)))
    shops = set(session.scalars(select(Seller.user_id)))
    session.add_all(Seller(**_dated(row)) for row in data.get("sellers", [])
                    if row["user_id"] in users and row["user_id"] not in shops)
    session.flush()
    session.execute(text(
        "SELECT setval(pg_get_serial_sequence('users', 'id'), "
        "(SELECT COALESCE(MAX(id), 1) FROM users))"))
    return len(new)


def main(reset: bool) -> None:
    with open(FIXTURE, encoding="utf-8") as file:
        data = json.load(file)
    with SessionLocal() as session, session.begin():
        count = session.scalar(select(func.count()).select_from(Product))
        if count and not reset:
            # Каталог уже есть: добавляем только новые товары из приложения
            # (с теми же номерами), ничего не удаляя.
            # Новые виды спорта и категории (например, «Для всех видов
            # спорта», «Спортивное питание») — до товаров.
            sports = set(session.scalars(select(Sport.id)))
            session.add_all(Sport(**row) for row in data["sports"] if row["id"] not in sports)
            categories = set(session.scalars(select(Category.id)))
            session.add_all(
                Category(**row) for row in data["categories"] if row["id"] not in categories)
            session.flush()
            existing = set(session.scalars(select(Product.id)))
            new = [row for row in data["products"] if row["id"] not in existing]
            session.add_all(Product(**product_row(row)) for row in new)
            for row in data["products"]:
                if row["id"] in existing:
                    # Новые фото и варианты товаров из приложения.
                    session.execute(text(
                        "UPDATE products SET gallery = COALESCE(:g, gallery), "
                        "variants = COALESCE(:v, variants), rating = :r, "
                        "reviews_count = :c WHERE id = :id"),
                        {"g": row.get("gallery") or None, "v": row.get("variants"),
                         "r": row.get("rating"), "c": row.get("reviews_count", 0),
                         "id": row["id"]})
            session.flush()
            for table in ("sports", "categories", "products"):
                session.execute(text(
                    f"SELECT setval(pg_get_serial_sequence('{table}', 'id'), "
                    f"(SELECT COALESCE(MAX(id), 1) FROM {table}))"))
            added = seed_users(session, data)
            print(f"Демо-аккаунтов добавлено: {added}")
            print(f"Каталог уже заполнен ({count} товаров), добавлено новых: {len(new)}. "
                  "Для полной перезаливки: python seed.py --reset")
            return
        for model in (Seller, User, Product, Category, Sport):
            session.execute(delete(model))
        session.add_all(Sport(**row) for row in data["sports"])
        session.flush()
        session.add_all(Category(**row) for row in data["categories"])
        session.flush()
        session.add_all(Product(**product_row(row)) for row in data["products"])
        session.flush()
        # Номера заданы явно — двигаем счётчики, чтобы новые записи
        # получали следующие номера.
        for table in ("sports", "categories", "products"):
            session.execute(text(
                f"SELECT setval(pg_get_serial_sequence('{table}', 'id'), "
                f"(SELECT COALESCE(MAX(id), 1) FROM {table}))"
            ))
        users = seed_users(session, data)
    print(f"Демо-аккаунтов: {users}")
    print(f"Каталог заполнен: {len(data['sports'])} видов спорта, "
          f"{len(data['categories'])} категорий, {len(data['products'])} товаров")


if __name__ == "__main__":
    main(reset="--reset" in sys.argv)
