# DriveGuard API Reference

Base URL (development): `http://<backend-host>:8000` — configured in `frontend/lib/config/api_config.dart`.

Interactive docs: `GET /docs` (Swagger UI) and `GET /openapi.json` while the server runs.

## Conventions

- All bodies are JSON (`Content-Type: application/json` for POSTs with a body).
- **Protected endpoints** require `Authorization: Bearer <jwt>` where `<jwt>` is the access token returned by `/auth/register` or `/auth/login`.
- `GET /health` and `GET /` are public; everything else requires authentication.
- Errors use FastAPI's standard shape: `{"detail": "..."}` (a string, or a list of validation errors for 422).
- Ownership: `user_id` is always derived from the verified JWT. Requests for trips owned by another user — or legacy trips with no `user_id` — return `404` (existence is not revealed).

Auth failure responses:

| Status | Meaning |
|---|---|
| `401` | Missing/invalid/expired token (`detail: "Invalid or expired authentication token"`) |
| `422` | Request body failed Pydantic validation |

---

## Authentication

### `POST /auth/register`

Creates a user account and returns a JWT immediately.

- **Auth:** none (public)
- **Body:**

| Field | Type | Rules |
|---|---|---|
| `name` | string | 1–120 chars |
| `email` | string | valid email; normalized to lowercase |
| `password` | string | 8–128 chars |
| `confirm_password` | string | must equal `password` |

- **201 Created**

```json
{
  "user": {
    "id": "665f1a2b3c4d5e6f7a8b9c0d",
    "name": "Test User",
    "email": "user@example.com",
    "created_at": "2026-12-18T10:00:00+00:00"
  },
  "token": "<jwt>",
  "token_type": "bearer"
}
```

- **409** — email already registered (`detail: "An account with this email already exists"`)
- **422** — validation failure (e.g. `password` ≠ `confirm_password`, short password)

The password is bcrypt-hashed before storage; `password_hash` never appears in responses.

### `POST /auth/login`

- **Auth:** none (public)
- **Body:** `{ "email": "user@example.com", "password": "..." }`
- **200 OK** — same response shape as register (`user`, `token`, `token_type`).
- **401** — `detail: "Invalid email or password"` (same message for unknown email and wrong password).

### `GET /auth/me`

- **Auth:** Bearer token required.
- **200 OK**

```json
{ "user": { "id": "...", "name": "Test User", "email": "user@example.com", "created_at": "..." } }
```

- **401** — missing/invalid/expired token or deleted user.

> Logout is client-side: the Flutter app deletes the stored token. There is no `/auth/logout` endpoint.

---

## Trips

### `POST /trips/`

Creates a completed-trip record. `user_id` is stamped server-side from the JWT.

- **Auth:** Bearer token required.
- **Body** (`TripCreate`):

| Field | Type | Notes |
|---|---|---|
| `trip_id` | string | client-generated UUID |
| `start_time` | ISO-8601 datetime | |
| `end_time` | ISO-8601 datetime | must be after `start_time` for completion |
| `duration_seconds` | int | |
| `distance_km` | float | default `0.0` |
| `average_speed_kmh` | float | default `0.0` |
| `max_speed_kmh` | float | default `0.0` |
| `overall_status` | string | e.g. `"Smooth Driving"`, `"Driving Events Detected"` |
| `event_count` | int | client sets `0`; incremented per uploaded event |

- **200 OK**

```json
{ "message": "Trip created successfully", "trip_id": "...", "database_id": "..." }
```

### `GET /trips/`

- **Auth:** Bearer token required.
- **200 OK** — only the caller's trips.

```json
{ "trips": [ { "_id": "...", "trip_id": "...", "user_id": "...", "start_time": "...", "end_time": "...", "duration_seconds": 26, "distance_km": 0.03, "average_speed_kmh": 4.5, "max_speed_kmh": 0.26, "overall_status": "Driving Events Detected", "event_count": 3 } ] }
```

### `GET /trips/{trip_id}`

- **Auth:** Bearer token required; trip must belong to caller.
- **200 OK** — the raw trip document (`_id` serialized to string).
- **404** — not found or owned by another user.

### `POST /trips/{trip_id}/complete`

Marks a trip complete and triggers the n8n email notification exactly once.

- **Auth:** Bearer token required; trip must belong to caller.
- **Preconditions:** trip exists for the user, `_is_completed_trip` passes (`end_time > start_time`, `duration_seconds > 0`), and `event_count` equals the number of stored driving events — otherwise **409**.
- **200 OK** — one of:

```json
{ "message": "Trip completed successfully", "trip_id": "...", "notification_status": "sent" }
{ "message": "Trip completed; notification delivery failed", "trip_id": "...", "notification_status": "failed" }
{ "message": "Trip completion was already processed", "trip_id": "...", "notification_status": "already_processed" }
```

- **404** — foreign/missing trip. **409** — incomplete trip or event-count mismatch.
- Webhook payload sent to n8n: `trip_id`, `recipient_email`, `user_name`, `distance_km`, `duration_seconds`, `average_speed_kmh`, `max_speed_kmh`, `driving_events[]` (`event_type`, `timestamp`, `value`). `recipient_email`/`user_name` come from the owner's `users` record.

---

## Driving Events

### `POST /trips/{trip_id}/events`

- **Auth:** Bearer token required; trip must belong to caller (else **404**).
- **Body** (`DrivingEventCreate`):

| Field | Type | Notes |
|---|---|---|
| `type` | string | `normal`, `suddenAcceleration`, `suddenBraking`, `harshTurn` |
| `timestamp` | ISO-8601 datetime | |
| `value` | float | measured value |

- **200 OK**

```json
{ "message": "Driving event created successfully", "event_id": "...", "trip_id": "..." }
```

Side effect: `trips.event_count` is incremented atomically (`$inc`).

### `GET /trips/{trip_id}/events`

- **Auth:** Bearer token required; trip must belong to caller (else **404**).
- **200 OK**

```json
{ "trip_id": "...", "events": [ { "_id": "...", "trip_id": "...", "user_id": "...", "type": "suddenBraking", "timestamp": "...", "value": 1.5 } ] }
```

---

## Analytics

### `GET /trips/analytics/`

Aggregates **only the caller's** trips and their driving events.

- **Auth:** Bearer token required.
- **200 OK**

```json
{
  "total_trips": 14,
  "total_driving_time_seconds": 1409,
  "total_distance_km": 0.17,
  "average_speed_kmh": 2.1,
  "max_speed_kmh": 4.4,
  "total_events": 33,
  "smooth_trips": 3,
  "trips_with_events": 11,
  "event_breakdown": { "suddenAcceleration": 5, "suddenBraking": 22, "harshTurn": 6 },
  "recent_trips": [ /* up to 5 newest trip documents, same shape as GET /trips/ items */ ]
}
```

Field semantics:

- `total_driving_time_seconds` — sum of `duration_seconds` over all user trips.
- `total_distance_km` / `average_speed_kmh` — computed only over trips that have `distance_km`.
- `max_speed_kmh` — max `max_speed_kmh` across trips.
- `smooth_trips` — trips whose `overall_status == "Smooth Driving"`; `trips_with_events = total_trips - smooth_trips`.
- `event_breakdown` — counts of each event `type` across the user's events.

---

## Public Endpoints

| Method & Path | Purpose |
|---|---|
| `GET /` | `{"message": "DriveGuard API is running!"}` |
| `GET /health` | MongoDB ping → `{"status":"healthy","database":"connected"}` or `{"status":"unhealthy",...,"error":"..."}` (always HTTP 200) |

## Example Session

```bash
# Register
curl -X POST http://localhost:8000/auth/register \
  -H 'Content-Type: application/json' \
  -d '{"name":"Test User","email":"user@example.com","password":"password123","confirm_password":"password123"}'

# → {"user": {...}, "token": "<jwt>", "token_type": "bearer"}

TOKEN="<jwt>"

# Create trip
curl -X POST http://localhost:8000/trips/ \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"trip_id":"t-1","start_time":"2026-12-18T10:00:00","end_time":"2026-12-18T10:30:00","duration_seconds":1800,"distance_km":12.5,"average_speed_kmh":25.0,"max_speed_kmh":80.0,"overall_status":"Driving Events Detected","event_count":0}'

# Upload event, then complete
curl -X POST http://localhost:8000/trips/t-1/events \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"type":"suddenBraking","timestamp":"2026-12-18T10:15:00","value":1.5}'

curl -X POST http://localhost:8000/trips/t-1/complete \
  -H "Authorization: Bearer $TOKEN"
```
