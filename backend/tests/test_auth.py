import os
import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import patch

import jwt
from bson import ObjectId
from fastapi import HTTPException

os.environ.setdefault("JWT_SECRET", "test-secret-key")

import auth
import routes.auth as auth_routes


USER_ID = ObjectId("507f1f77bcf86cd799439011")


def _user_doc(**overrides):
    doc = {
        "_id": USER_ID,
        "name": "Test User",
        "email": "user@example.com",
        "password_hash": auth.hash_password("correct-password"),
        "created_at": datetime(2026, 1, 1, tzinfo=timezone.utc),
    }
    doc.update(overrides)
    return doc


class RegisterTests(unittest.TestCase):
    def setUp(self):
        self.users = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=None),
            insert_one=unittest.mock.Mock(
                return_value=SimpleNamespace(inserted_id=USER_ID)
            ),
        )
        self.patch = patch.object(auth_routes, "db", SimpleNamespace(users=self.users))
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def _register(self, **overrides):
        from models.user import UserRegister

        data = {
            "name": "Test User",
            "email": "User@Example.com",
            "password": "correct-password",
            "confirm_password": "correct-password",
        }
        data.update(overrides)
        return auth_routes.register(UserRegister(**data))

    def test_successful_registration_returns_token_and_safe_user(self):
        self.users.find_one.side_effect = [None, _user_doc()]

        result = self._register()

        self.assertIn("token", result)
        self.assertEqual(result["token_type"], "bearer")
        self.assertEqual(result["user"]["email"], "user@example.com")
        self.assertNotIn("password_hash", result["user"])
        self.assertNotIn("password", result["user"])

        stored = self.users.insert_one.call_args.args[0]
        self.assertEqual(stored["email"], "user@example.com")
        self.assertNotEqual(stored["password_hash"], "correct-password")
        self.assertTrue(
            auth.verify_password("correct-password", stored["password_hash"])
        )
        self.assertIn("created_at", stored)

    def test_duplicate_email_is_rejected(self):
        self.users.find_one.return_value = _user_doc()

        with self.assertRaises(HTTPException) as error:
            self._register()

        self.assertEqual(error.exception.status_code, 409)
        self.users.insert_one.assert_not_called()

    def test_mismatched_passwords_rejected_by_schema(self):
        from pydantic import ValidationError

        with self.assertRaises(ValidationError):
            self._register(confirm_password="different-password")


class LoginTests(unittest.TestCase):
    def setUp(self):
        self.users = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=_user_doc())
        )
        self.patch = patch.object(auth_routes, "db", SimpleNamespace(users=self.users))
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def _login(self, email="user@example.com", password="correct-password"):
        from models.user import UserLogin

        return auth_routes.login(UserLogin(email=email, password=password))

    def test_successful_login(self):
        result = self._login()

        self.assertIn("token", result)
        self.assertEqual(result["user"]["email"], "user@example.com")
        self.assertNotIn("password_hash", result["user"])

    def test_invalid_password_returns_401(self):
        with self.assertRaises(HTTPException) as error:
            self._login(password="wrong-password")

        self.assertEqual(error.exception.status_code, 401)

    def test_unknown_email_returns_401(self):
        self.users.find_one.return_value = None

        with self.assertRaises(HTTPException) as error:
            self._login()

        self.assertEqual(error.exception.status_code, 401)


class CurrentUserTests(unittest.TestCase):
    def setUp(self):
        self.users = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=_user_doc())
        )
        self.patch = patch.object(auth, "db", SimpleNamespace(users=self.users))
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def _credentials(self, token):
        return SimpleNamespace(credentials=token)

    def test_valid_token_returns_user(self):
        token = auth.create_access_token(str(USER_ID), "user@example.com")

        user = auth.get_current_user(self._credentials(token))

        self.assertEqual(user["id"], str(USER_ID))
        self.assertEqual(user["email"], "user@example.com")
        self.assertNotIn("password_hash", user)

    def test_missing_token_returns_401(self):
        with self.assertRaises(HTTPException) as error:
            auth.get_current_user(None)

        self.assertEqual(error.exception.status_code, 401)

    def test_garbage_token_returns_401(self):
        with self.assertRaises(HTTPException) as error:
            auth.get_current_user(self._credentials("not-a-jwt"))

        self.assertEqual(error.exception.status_code, 401)

    def test_expired_token_returns_401(self):
        expired = jwt.encode(
            {
                "sub": str(USER_ID),
                "email": "user@example.com",
                "exp": datetime.now(timezone.utc) - timedelta(minutes=5),
            },
            "test-secret-key",
            algorithm="HS256",
        )

        with self.assertRaises(HTTPException) as error:
            auth.get_current_user(self._credentials(expired))

        self.assertEqual(error.exception.status_code, 401)

    def test_wrong_secret_returns_401(self):
        forged = jwt.encode(
            {
                "sub": str(USER_ID),
                "email": "user@example.com",
                "exp": datetime.now(timezone.utc) + timedelta(hours=1),
            },
            "wrong-secret",
            algorithm="HS256",
        )

        with self.assertRaises(HTTPException) as error:
            auth.get_current_user(self._credentials(forged))

        self.assertEqual(error.exception.status_code, 401)

    def test_deleted_user_returns_401(self):
        self.users.find_one.return_value = None
        token = auth.create_access_token(str(USER_ID), "user@example.com")

        with self.assertRaises(HTTPException) as error:
            auth.get_current_user(self._credentials(token))

        self.assertEqual(error.exception.status_code, 401)


class ProtectedEndpointTests(unittest.TestCase):
    def test_trip_endpoints_require_authentication(self):
        from fastapi.testclient import TestClient

        from main import app

        client = TestClient(app)

        for path in [
            "/trips/",
            "/trips/analytics/",
            "/trips/some-id",
            "/trips/some-id/events",
            "/auth/me",
        ]:
            response = client.get(path)
            self.assertEqual(response.status_code, 401, path)

        response = client.post("/trips/", json={})
        self.assertEqual(response.status_code, 401)


if __name__ == "__main__":
    unittest.main()
