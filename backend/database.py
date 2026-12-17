import os

from dotenv import load_dotenv
from pymongo import MongoClient

load_dotenv()

MONGODB_URL = os.getenv("MONGODB_URL")
DATABASE_NAME = os.getenv("MONGODB_DATABASE", "driveguard")

if not MONGODB_URL:
    raise ValueError("MONGODB_URL is not configured")

_client = None
_db = None


def _connect():
    global _client, _db
    if _client is None:
        _client = MongoClient(MONGODB_URL)
        _db = _client[DATABASE_NAME]
    return _client, _db


class _LazyMongo:
    def __init__(self, kind):
        self._kind = kind

    def _target(self):
        mongo_client, mongo_db = _connect()
        return mongo_client if self._kind == "client" else mongo_db

    def __getattr__(self, name):
        return getattr(self._target(), name)


client = _LazyMongo("client")
db = _LazyMongo("db")
