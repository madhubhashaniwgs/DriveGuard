import copy
import unittest
from datetime import datetime
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

import httpx
from bson import ObjectId
from fastapi import HTTPException

import routes.trips as trips
from models.trip import TripCreate


USER_ID = "507f1f77bcf86cd799439011"
TEST_USER = {
    "id": USER_ID,
    "name": "Test User",
    "email": "user@example.com",
}


class TripCompletionTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.user = dict(TEST_USER)
        self.owner = {
            "_id": ObjectId(USER_ID),
            "name": "Test User",
            "email": "user@example.com",
        }
        self.trip = {
            "trip_id": "trip-123",
            "user_id": USER_ID,
            "start_time": "2026-12-17T17:45:00",
            "end_time": "2026-12-17T18:00:00",
            "duration_seconds": 900,
            "distance_km": 12.5,
            "average_speed_kmh": 50.0,
            "max_speed_kmh": 75.0,
            "overall_status": "Driving Events Detected",
            "event_count": 2,
        }
        self.events = [
            {
                "trip_id": "trip-123",
                "type": "suddenBraking",
                "timestamp": "2026-12-17T18:00:00",
                "value": 1.5,
            },
            {
                "trip_id": "trip-123",
                "type": "harshTurn",
                "timestamp": "2026-12-17T17:55:00",
                "value": 2.25,
            },
        ]
        self.trips_collection = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=copy.deepcopy(self.trip)),
            update_one=unittest.mock.Mock(
                return_value=SimpleNamespace(matched_count=1)
            ),
            insert_one=unittest.mock.Mock(
                return_value=SimpleNamespace(inserted_id="database-id")
            ),
        )
        self.events_collection = SimpleNamespace(
            find=unittest.mock.Mock(return_value=copy.deepcopy(self.events))
        )
        self.users_collection = SimpleNamespace(
            find_one=unittest.mock.Mock(return_value=copy.deepcopy(self.owner))
        )
        self.database = SimpleNamespace(
            trips=self.trips_collection,
            driving_events=self.events_collection,
            users=self.users_collection,
        )
        self.database_patch = patch.object(trips, "db", self.database)
        self.database_patch.start()
        self.addCleanup(self.database_patch.stop)

    async def _complete_with_mock_sender(self, sender):
        url_patch = patch.object(
            trips,
            "N8N_WEBHOOK_URL",
            "http://localhost:5678/webhook/driveguard-trip-completed",
        )
        url_patch.start()
        self.addCleanup(url_patch.stop)
        sender_patch = patch.object(trips, "_send_n8n_notification", sender)
        sender_patch.start()
        self.addCleanup(sender_patch.stop)
        return await trips.complete_trip("trip-123", self.user)

    async def test_completion_sends_saved_trip_and_multiple_event_payload(self):
        sender = AsyncMock()

        result = await self._complete_with_mock_sender(sender)

        sender.assert_awaited_once_with(
            {
                "trip_id": "trip-123",
                "recipient_email": "user@example.com",
                "user_name": "Test User",
                "distance_km": 12.5,
                "duration_seconds": 900,
                "average_speed_kmh": 50.0,
                "max_speed_kmh": 75.0,
                "driving_events": [
                    {
                        "event_type": "suddenBraking",
                        "timestamp": "2026-12-17T18:00:00",
                        "value": 1.5,
                    },
                    {
                        "event_type": "harshTurn",
                        "timestamp": "2026-12-17T17:55:00",
                        "value": 2.25,
                    },
                ],
            }
        )
        self.assertEqual(result["notification_status"], "sent")

    async def test_incomplete_trip_does_not_notify(self):
        self.trip["duration_seconds"] = 0
        self.trips_collection.find_one.return_value = self.trip
        sender = AsyncMock()

        with self.assertRaises(HTTPException) as error:
            await self._complete_with_mock_sender(sender)

        self.assertEqual(error.exception.status_code, 409)
        sender.assert_not_awaited()
        self.trips_collection.update_one.assert_not_called()

    async def test_mismatched_event_count_does_not_notify(self):
        self.trip["event_count"] = 1
        self.trips_collection.find_one.return_value = self.trip
        sender = AsyncMock()

        with self.assertRaises(HTTPException):
            await self._complete_with_mock_sender(sender)

        sender.assert_not_awaited()

    async def test_repeated_completion_does_not_notify_twice(self):
        self.trips_collection.update_one.return_value = SimpleNamespace(
            matched_count=0
        )
        sender = AsyncMock()

        result = await self._complete_with_mock_sender(sender)

        self.assertEqual(result["notification_status"], "already_processed")
        sender.assert_not_awaited()

    async def test_connection_failure_does_not_undo_saved_trip(self):
        sender = AsyncMock(side_effect=httpx.ConnectError("connection refused"))
        create_result = trips.create_trip(
            TripCreate(
                trip_id="trip-123",
                start_time=datetime.fromisoformat(self.trip["start_time"]),
                end_time=datetime.fromisoformat(self.trip["end_time"]),
                duration_seconds=900,
                distance_km=12.5,
                average_speed_kmh=50.0,
                max_speed_kmh=75.0,
                overall_status="Driving Events Detected",
                event_count=2,
            ),
            self.user,
        )

        result = await self._complete_with_mock_sender(sender)

        self.trips_collection.insert_one.assert_called_once()
        self.assertEqual(create_result["trip_id"], "trip-123")
        self.assertEqual(result["notification_status"], "failed")

    async def test_trip_without_events_sends_empty_list(self):
        self.trip["event_count"] = 0
        self.trips_collection.find_one.return_value = self.trip
        self.events_collection.find.return_value = []
        sender = AsyncMock()

        result = await self._complete_with_mock_sender(sender)

        sender.assert_awaited_once_with(
            {
                "trip_id": "trip-123",
                "recipient_email": "user@example.com",
                "user_name": "Test User",
                "distance_km": 12.5,
                "duration_seconds": 900,
                "average_speed_kmh": 50.0,
                "max_speed_kmh": 75.0,
                "driving_events": [],
            }
        )
        self.assertEqual(result["notification_status"], "sent")

    async def test_missing_owner_record_uses_safe_defaults(self):
        self.users_collection.find_one.return_value = None
        self.trip["event_count"] = 0
        self.trips_collection.find_one.return_value = self.trip
        self.events_collection.find.return_value = []
        sender = AsyncMock()

        result = await self._complete_with_mock_sender(sender)

        payload = sender.await_args.args[0]
        self.assertIsNone(payload["recipient_email"])
        self.assertEqual(payload["user_name"], "Driver")
        self.assertEqual(result["notification_status"], "sent")


if __name__ == "__main__":
    unittest.main()
