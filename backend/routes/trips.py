import logging
import os
from datetime import datetime, timezone

import httpx
from fastapi import APIRouter, HTTPException

from database import db
from models.driving_event import DrivingEventCreate
from models.trip import TripCreate


logger = logging.getLogger(__name__)
N8N_WEBHOOK_URL = os.getenv("N8N_WEBHOOK_URL")

router = APIRouter(
    prefix="/trips",
    tags=["Trips"],
)


async def _send_n8n_notification(payload: dict):
    if not N8N_WEBHOOK_URL:
        raise RuntimeError("N8N_WEBHOOK_URL is not configured")

    timeout = httpx.Timeout(5.0, connect=2.0)
    async with httpx.AsyncClient(timeout=timeout) as client:
        response = await client.post(N8N_WEBHOOK_URL, json=payload)
        response.raise_for_status()


def _is_completed_trip(trip: dict) -> bool:
    start_time = trip.get("start_time")
    end_time = trip.get("end_time")

    try:
        if isinstance(start_time, str):
            start_time = datetime.fromisoformat(start_time)
        if isinstance(end_time, str):
            end_time = datetime.fromisoformat(end_time)
    except ValueError:
        return False

    return (
        isinstance(start_time, datetime)
        and isinstance(end_time, datetime)
        and end_time > start_time
        and trip.get("duration_seconds", 0) > 0
    )


@router.post("/")
def create_trip(trip: TripCreate):
    trip_document = trip.model_dump(mode="json")

    result = db.trips.insert_one(trip_document)

    return {
        "message": "Trip created successfully",
        "trip_id": trip.trip_id,
        "database_id": str(result.inserted_id),
    }


@router.post("/{trip_id}/complete")
async def complete_trip(trip_id: str):
    trip = db.trips.find_one({"trip_id": trip_id})

    if trip is None:
        raise HTTPException(status_code=404, detail="Trip not found")

    events = list(db.driving_events.find({"trip_id": trip_id}))
    if (
        not _is_completed_trip(trip)
        or trip.get("event_count") != len(events)
    ):
        raise HTTPException(
            status_code=409,
            detail="Trip and all driving events must be saved before completion",
        )

    claimed = db.trips.update_one(
        {
            "trip_id": trip_id,
            "notification_status": {"$exists": False},
        },
        {
            "$set": {
                "notification_status": "sending",
                "notification_attempted_at": datetime.now(timezone.utc),
            }
        },
    )
    if claimed.matched_count == 0:
        return {
            "message": "Trip completion was already processed",
            "trip_id": trip_id,
            "notification_status": "already_processed",
        }

    payload = {
        "trip_id": trip["trip_id"],
        "distance_km": trip["distance_km"],
        "duration_seconds": trip["duration_seconds"],
        "average_speed_kmh": trip["average_speed_kmh"],
        "max_speed_kmh": trip["max_speed_kmh"],
        "driving_events": [
            {
                "event_type": event["type"],
                "timestamp": (
                    event["timestamp"].isoformat()
                    if isinstance(event["timestamp"], datetime)
                    else event["timestamp"]
                ),
                "value": event["value"],
            }
            for event in events
        ],
    }

    try:
        await _send_n8n_notification(payload)
    except (httpx.HTTPError, RuntimeError) as error:
        logger.warning(
            "n8n notification failed for trip %s (%s)",
            trip_id,
            type(error).__name__,
        )
        db.trips.update_one(
            {"trip_id": trip_id},
            {"$set": {"notification_status": "failed"}},
        )
        return {
            "message": "Trip completed; notification delivery failed",
            "trip_id": trip_id,
            "notification_status": "failed",
        }

    db.trips.update_one(
        {"trip_id": trip_id},
        {"$set": {"notification_status": "sent"}},
    )
    return {
        "message": "Trip completed successfully",
        "trip_id": trip_id,
        "notification_status": "sent",
    }


@router.get("/")
def get_trips():
    trips = list(db.trips.find())

    for trip in trips:
        trip["_id"] = str(trip["_id"])

    return {
        "trips": trips
    }

@router.get("/analytics/")
def get_trip_analytics():
    trips = list(db.trips.find())
    events = list(db.driving_events.find())

    total_trips = len(trips)

    # Total driving duration (all trips)
    total_duration = sum(
        trip.get("duration_seconds", 0)
        for trip in trips
    )

    # Trips that have distance metrics
    trips_with_distance = [
        trip for trip in trips
        if "distance_km" in trip
    ]

    # Total distance travelled
    total_distance = sum(
        float(trip.get("distance_km", 0) or 0)
        for trip in trips_with_distance
    )

    # Duration of trips with distance data
    distance_duration = sum(
        trip.get("duration_seconds", 0)
        for trip in trips_with_distance
    )

    # Average speed based on available GPS data
    average_speed = (
        total_distance / (distance_duration / 3600)
        if distance_duration > 0
        else 0.0
    )

    # Highest speed recorded across all trips
    max_speed = max(
        (
            float(trip.get("max_speed_kmh", 0) or 0)
            for trip in trips
        ),
        default=0.0,
    )

    smooth_trips = sum(
        1
        for trip in trips
        if trip.get("overall_status") == "Smooth Driving"
    )

    event_breakdown = {
        "suddenAcceleration": 0,
        "suddenBraking": 0,
        "harshTurn": 0,
    }

    for event in events:
        event_type = event.get("type")

        if event_type in event_breakdown:
            event_breakdown[event_type] += 1

    recent_trips = sorted(
        trips,
        key=lambda trip: trip.get("start_time", ""),
        reverse=True,
    )[:5]

    for trip in recent_trips:
        trip["_id"] = str(trip["_id"])

    return {
        "total_trips": total_trips,
        "total_driving_time_seconds": total_duration,
        "total_distance_km": round(total_distance, 2),
        "average_speed_kmh": round(average_speed, 1),
        "max_speed_kmh": round(max_speed, 1),
        "total_events": len(events),
        "smooth_trips": smooth_trips,
        "trips_with_events": total_trips - smooth_trips,
        "event_breakdown": event_breakdown,
        "recent_trips": recent_trips,
    }

@router.get("/{trip_id}")
def get_trip(trip_id: str):
    trip = db.trips.find_one({"trip_id": trip_id})

    if trip is None:
        raise HTTPException(
            status_code=404,
            detail="Trip not found",
        )

    trip["_id"] = str(trip["_id"])

    return trip


@router.post("/{trip_id}/events")
def create_driving_event(
    trip_id: str,
    event: DrivingEventCreate,
):
    
    trip = db.trips.find_one({"trip_id": trip_id})

    if trip is None:
        raise HTTPException(
            status_code=404,
            detail="Trip not found",
        )

    event_document = event.model_dump(mode="json")
    event_document["trip_id"] = trip_id

    result = db.driving_events.insert_one(event_document)

    db.trips.update_one(
        {"trip_id": trip_id},
        {"$inc": {"event_count": 1}},
    )

    return {
        "message": "Driving event created successfully",
        "event_id": str(result.inserted_id),
        "trip_id": trip_id,
    }

    
@router.get("/{trip_id}/events")
def get_driving_events(trip_id: str):

    trip = db.trips.find_one({"trip_id": trip_id})

    if trip is None:
        raise HTTPException(
            status_code=404,
            detail="Trip not found",
        )

    events = list(
        db.driving_events.find({"trip_id": trip_id})
    )

    for event in events:
        event["_id"] = str(event["_id"])

    return {
        "trip_id": trip_id,
        "events": events,
    }
