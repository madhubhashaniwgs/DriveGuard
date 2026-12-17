"""Assign legacy trips (documents without user_id) to a user account.

Legacy trips created before authentication was introduced have no
user_id and are invisible to all users. This script assigns them to
the account registered with the given email address.

Usage (from the backend directory, with .env configured):

    python scripts/assign_legacy_trips.py user@example.com --dry-run
    python scripts/assign_legacy_trips.py user@example.com
"""

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from database import db  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Assign legacy trips to a user by email."
    )
    parser.add_argument("email", help="Email of the owning account")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would change without writing",
    )
    args = parser.parse_args()

    user = db.users.find_one({"email": args.email.strip().lower()})
    if user is None:
        print(f"No user found with email {args.email}")
        return 1

    user_id = str(user["_id"])
    legacy = list(db.trips.find({"user_id": {"$exists": False}}))

    if not legacy:
        print("No legacy trips found.")
        return 0

    print(f"Found {len(legacy)} legacy trip(s) to assign to {args.email}:")
    for trip in legacy:
        print(f"  - {trip.get('trip_id')} ({trip.get('start_time')})")

    if args.dry_run:
        print("Dry run: no changes written.")
        return 0

    result = db.trips.update_many(
        {"user_id": {"$exists": False}},
        {"$set": {"user_id": user_id}},
    )
    print(f"Assigned {result.modified_count} trip(s) to user {user_id}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
