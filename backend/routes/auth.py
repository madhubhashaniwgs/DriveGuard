from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, status

from auth import (
    create_access_token,
    get_current_user,
    hash_password,
    safe_user,
    verify_password,
)
from database import db
from models.user import UserLogin, UserRegister

router = APIRouter(
    prefix="/auth",
    tags=["Auth"],
)


def _normalize_email(email) -> str:
    return str(email).strip().lower()


def _auth_response(user: dict) -> dict:
    token = create_access_token(str(user["_id"]), user["email"])
    return {
        "user": safe_user(user),
        "token": token,
        "token_type": "bearer",
    }


@router.post("/register", status_code=status.HTTP_201_CREATED)
def register(data: UserRegister):
    email = _normalize_email(data.email)

    if db.users.find_one({"email": email}) is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="An account with this email already exists",
        )

    result = db.users.insert_one(
        {
            "name": data.name.strip(),
            "email": email,
            "password_hash": hash_password(data.password),
            "created_at": datetime.now(timezone.utc),
        }
    )

    user = db.users.find_one({"_id": result.inserted_id})
    return _auth_response(user)


@router.post("/login")
def login(data: UserLogin):
    email = _normalize_email(data.email)
    invalid = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Invalid email or password",
    )

    user = db.users.find_one({"email": email})
    if user is None or not verify_password(
        data.password, user.get("password_hash", "")
    ):
        raise invalid

    return _auth_response(user)


@router.get("/me")
def me(user: dict = Depends(get_current_user)):
    return {"user": user}
