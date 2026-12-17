import copy
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from bson import ObjectId
from fastapi import HTTPException

import routes.trips as trips
from models.driving_event import DrivingEventCreate


USER_A = "507f1f77bcf86cd799439011"
USER_B = "507f191e810c19729de860ea"

USER_A_PROFILE = {"id": USER_A, "name": "Alice", "email": "a@example.com"}
USER_B_PROFILE = {"id": USER_B, "name": "Bob", "email": "b@example.com"}

TRIP_DOC = {
    "_id": ObjectId("507f1f77bcf86cd799439012"),
    "trip_id": "trip-a",
    "user_id": USER_A,
    "start_time": "2026-11-05T17:45:45",
    "end_time": "2026-11-05T17:46:11",
    "duration_seconds": 26,
    "overall_status": "Smooth Driving",
    "event_count": 0,
}


class OwnershipTestBase(unittest.TestCase):
    def setUp(self):
        self.trips_collection = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=None),
            find=unittest.mock.Mock(return_value=[]),
            insert_one=unittest.mock.Mock(
                return_value=SimpleNamespace(inserted_id=ObjectId())
            ),
            update_one=unittest.mock.Mock(
                return_value=SimpleNamespace(matched_count=0)
            ),
        )
        self.events_collection = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=None),
            find=unittest.mock.Mock(return_value=[]),
            insert_one=unittest.mock.Mock(
                return_value=SimpleNamespace(inserted_id=ObjectId())
            ),
        )
        self.users_collection = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=None)
        )
        self.database = SimpleNamespace(
            trips=self.trips_collection,
            driving_events=self.events_collection,
            users=self.users_collection,
        )
        patcher = patch.object(trips, "db", self.database)
        patcher.start()
        self.addCleanup(patcher.stop)


class TripReadOwnershipTests(OwnershipTestBase):
    def test_get_trips_queries_only_callers_user_id(self):
        trips.get_trips(USER_A_PROFILE)

        self.trips_collection.find.assert_called_once_with(
            {"user_id": USER_A}
        )

    def test_get_trip_scoped_to_owner(self):
        self.trips_collection.find_one.return_value = copy.deepcopy(TRIP_DOC)

        result = trips.get_trip("trip-a", USER_A_PROFILE)

        self.trips_collection.find_one.assert_called_once_with(
            {"trip_id": "trip-a", "user_id": USER_A}
        )
        self.assertEqual(result["trip_id"], "trip-a")

    def test_other_users_trip_returns_404(self):
        # Simulates User B requesting User A's trip: the ownership
        # filter yields no document.
        with self.assertRaises(HTTPException) as error:
            trips.get_trip("trip-a", USER_B_PROFILE)

        self.assertEqual(error.exception.status_code, 404)
        self.trips_collection.find_one.assert_called_once_with(
            {"trip_id": "trip-a", "user_id": USER_B}
        )

    def test_legacy_trip_without_user_id_is_invisible(self):
        # Legacy docs lack user_id, so the scoped query cannot match.
        with self.assertRaises(HTTPException) as error:
            trips.get_trip("legacy-trip", USER_A_PROFILE)

        self.assertEqual(error.exception.status_code, 404)


class TripWriteOwnershipTests(OwnershipTestBase):
    def test_create_trip_stamps_user_id_from_token(self):
        from datetime import datetime

        from models.trip import TripCreate

        trips.create_trip(
            TripCreate(
                trip_id="new-trip",
                start_time=datetime(2026, 1, 1),
                end_time=datetime(2026, 1, 1, 0, 10),
                duration_seconds=600,
                overall_status="Smooth Driving",
                event_count=0,
            ),
            USER_B_PROFILE,
        )

        document = self.trips_collection.insert_one.call_args.args[0]
        self.assertEqual(document["user_id"], USER_B)

    def test_cannot_upload_event_to_other_users_trip(self):
        with self.assertRaises(HTTPException) as error:
            trips.create_driving_event(
                "trip-a",
                DrivingEventCreate(
                    type="suddenBraking",
                    timestamp="2026-12-17T18:00:00",
                    value=1.5,
                ),
                USER_B_PROFILE,
            )

        self.assertEqual(error.exception.status_code, 404)
        self.events_collection.insert_one.assert_not_called()
        self.trips_collection.update_one.assert_not_called()

    def test_cannot_complete_other_users_trip(self):
        import asyncio

        with self.assertRaises(HTTPException) as error:
            asyncio.run(trips.complete_trip("trip-a", USER_B_PROFILE))

        self.assertEqual(error.exception.status_code, 404)
        self.trips_collection.update_one.assert_not_called()

    def test_cannot_read_other_users_events(self):
        with self.assertRaises(HTTPException) as error:
            trips.get_driving_events("trip-a", USER_B_PROFILE)

        self.assertEqual(error.exception.status_code, 404)
        self.events_collection.find.assert_not_called()


class AnalyticsOwnershipTests(OwnershipTestBase):
    def test_analytics_scoped_to_user(self):
        self.trips_collection.find.return_value = [
            copy.deepcopy(TRIP_DOC)
        ]
        self.events_collection.find.return_value = []

        trips.get_trip_analytics(USER_A_PROFILE)

        self.trips_collection.find.assert_called_once_with(
            {"user_id": USER_A}
        )
        self.events_collection.find.assert_called_once_with(
            {"trip_id": {"$in": ["trip-a"]}}
        )

    def test_analytics_empty_user_skips_events_query(self):
        self.trips_collection.find.return_value = []

        result = trips.get_trip_analytics(USER_A_PROFILE)

        self.events_collection.find.assert_not_called()
        self.assertEqual(result["total_trips"], 0)
        self.assertEqual(result["total_events"], 0)


if __name__ == "__main__":
    unittest.main()
