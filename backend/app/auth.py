"""Вход, регистрация и «кто я» (этап 2 перехода на PostgreSQL)."""
import re
from typing import Optional

from fastapi import APIRouter, Depends, Header, HTTPException
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .db import get_session
from .models import User
from .security import create_token, hash_password, read_token, verify_password

router = APIRouter(prefix="/auth", tags=["Вход"])

_EMAIL = re.compile(r"^[\w.+-]+@[\w-]+(\.[\w-]+)+$")


def user_json(user: User) -> dict:
    """Пользователь в формате приложения (User.fromMap), без хеша пароля."""
    return {
        "id": user.id,
        "email": user.email,
        "role": user.role,
        "first_name": user.first_name,
        "last_name": user.last_name,
        "phone": user.phone,
        "created_at": user.created_at.isoformat(),
        "shop_name": user.seller.shop_name if user.seller else None,
    }


def error(status: int, message: str, field: Optional[str] = None) -> HTTPException:
    # Поле field приложение подсвечивает под нужным полем ввода.
    return HTTPException(status, {"message": message, "field": field})


class LoginBody(BaseModel):
    email: str
    password: str


class RegisterBody(BaseModel):
    email: str
    password: str
    first_name: str
    last_name: str


def current_user(
    authorization: Optional[str] = Header(None),
    session: Session = Depends(get_session),
) -> User:
    """Пользователь по заголовку «Authorization: Bearer <токен>»."""
    if not authorization or not authorization.startswith("Bearer "):
        raise error(401, "Нужно войти в аккаунт")
    user_id = read_token(authorization.removeprefix("Bearer ").strip())
    user = session.get(User, user_id) if user_id else None
    if user is None:
        raise error(401, "Сессия истекла — войдите ещё раз")
    return user


@router.post("/login")
def login(body: LoginBody, session: Session = Depends(get_session)) -> dict:
    user = session.scalar(select(User).where(func.lower(User.email) == body.email.strip().lower()))
    if user is None:
        raise error(404, "Пользователь с таким email не найден", "email")
    ok, rehash = verify_password(body.password, user.password_hash)
    if not ok:
        raise error(401, "Неверный пароль", "password")
    if rehash:
        user.password_hash = hash_password(body.password)
        session.commit()
    return {"token": create_token(user.id), "user": user_json(user)}


@router.post("/register", status_code=201)
def register(body: RegisterBody, session: Session = Depends(get_session)) -> dict:
    email = body.email.strip().lower()
    if not _EMAIL.match(email):
        raise error(422, "Введите корректный email", "email")
    if len(body.password) < 8 or not re.search(r"[A-Za-zА-Яа-я]", body.password) or not re.search(r"\d", body.password):
        raise error(422, "Пароль: не меньше 8 символов, буквы и цифры", "password")
    if not body.first_name.strip() or not body.last_name.strip():
        raise error(422, "Укажите имя и фамилию", "first_name")
    if session.scalar(select(User.id).where(func.lower(User.email) == email)):
        raise error(409, "Пользователь с таким email уже зарегистрирован", "email")
    user = User(email=email, password_hash=hash_password(body.password), role="customer",
                first_name=body.first_name.strip(), last_name=body.last_name.strip())
    session.add(user)
    session.commit()
    session.refresh(user)
    return {"token": create_token(user.id), "user": user_json(user)}


@router.get("/me")
def me(user: User = Depends(current_user)) -> dict:
    return user_json(user)
