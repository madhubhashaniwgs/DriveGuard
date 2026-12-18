# DriveGuard Architecture

This document describes the actual implementation in this repository. For endpoint-level detail see [API.md](API.md); for setup see [SETUP.md](SETUP.md).

## High-Level Architecture

```mermaid
flowchart TB
    subgraph Device["Android Device"]
        subgraph App["Flutter App"]
            Screens["UI Screens<br/>AuthGate / Login / Register /<br/>Home / History / Analytics /<br/>Active Trip / Details / Summary"]
            AuthSvc["AuthService<br/>(ChangeNotifier + secure storage)"]
            ApiSvc["ApiService<br/>(shared http.Client, timeouts,<br/>error normalization)"]
            Sensors["Sensor & GPS pipeline<br/>SensorService → SensorFilter →<br/>GravityEstimator → Metrics →<br/>DrivingEventDetector"]
            Screens --> AuthSvc
            Screens --> ApiSvc
            Screens --> Sensors
        end
    end

    subgraph Server["Backend Host (laptop / server)"]
        FastAPI["FastAPI app (main.py)<br/>/health · / · /auth/* · /trips/*"]
        AuthDep["get_current_user<br/>JWT + bcrypt verify"]
        FastAPI --> AuthDep
    end

    Mongo[("MongoDB Atlas<br/>users · trips · driving_events")]
    N8N["n8n workflow<br/>Webhook → Edit Fields → Code →<br/>Send Email (Gmail SMTP)"]
    Gmail(["User's registered email"])

    App -- "HTTPS/HTTP JSON + Bearer JWT" --> FastAPI
    FastAPI --> Mongo
    FastAPI -- "POST trip report JSON" --> N8N
    N8N --> Gmail
```

## Flutter Frontend Architecture

- **Entry point**: `lib/main.dart` builds `DriveGuardApp` whose `home` is `AuthGate`.
- **AuthGate** (`lib/screens/auth_gate.dart`): on startup calls `AuthService.init()`, which restores the JWT from secure storage and validates it via `GET /auth/me`. While initializing it shows a spinner; authenticated users get `HomeScreen`, unauthenticated users get `LandingScreen`.
- **Auth screens**: `LoginScreen` / `RegisterScreen` call `AuthService.login/register`, which delegate to `ApiService`. On success the JWT is stored and the app navigates to `HomeScreen`.
- **Home** (`home_screen.dart`): `IndexedStack` with three tabs — `_HomeTab` (dashboard stats from `/trips/analytics/`), `TripHistoryScreen`, `TripAnalyticsScreen`.
- **Trip flow**: `ActiveTripScreen` records sensor/GPS data locally via `SensorDataRecorder`; on stop it uploads the trip (`POST /trips/`), each driving event (`POST /trips/{id}/events`), then completion (`POST /trips/{id}/complete`) and notifies `TripDataRefreshService` so open screens reload.
- **State**: `AuthService` (ChangeNotifier singleton) owns session state; `ApiService` is a static façade over a shared `http.Client` with per-request timeouts and normalized `{success, data|message}` results.

## Backend Architecture

`backend/main.py` creates the FastAPI app and mounts two routers:

- `routes/auth.py` — prefix `/auth`
- `routes/trips.py` — prefix `/trips`

`database.py` wraps `MongoClient` in `_LazyMongo` proxies (`client`, `db`) so the connection is only opened on first use — the app can boot and serve `/health` even if Atlas is unreachable at startup.

### Authentication & JWT flow

```mermaid
sequenceDiagram
    participant F as Flutter App
    participant A as /auth endpoints
    participant DB as MongoDB users
    participant T as Trip endpoints

    F->>A: POST /auth/register {name,email,password,confirm_password}
    A->>A: validate + normalize email, bcrypt hash
    A->>DB: insert user doc
    A-->>F: {user, token (JWT), token_type:"bearer"}

    F->>A: POST /auth/login {email,password}
    A->>DB: find user by email
    A->>A: bcrypt.checkpw
    A-->>F: {user, token, token_type:"bearer"}

    F->>T: GET /trips/  Authorization: Bearer <jwt>
    T->>T: get_current_user → decode JWT → load user
    T-->>F: 200 {trips:[...]}  (only caller's trips)
```

- Passwords are hashed with `bcrypt` (`auth.hash_password` / `verify_password`).
- Tokens are HS256 JWTs signed with `JWT_SECRET`, carrying `sub` (user `_id`), `email`, `iat`, `exp` (`JWT_EXPIRE_MINUTES`, default 1440).
- `get_current_user` (FastAPI dependency, `HTTPBearer`) decodes the token, loads the user from `users`, and returns a safe profile (`id`, `name`, `email`, `created_at`) — `password_hash` is never exposed.
- Failures return `401` with `WWW-Authenticate: Bearer`.

### Trip ownership flow

```mermaid
flowchart LR
    Req["Request + Bearer JWT"] --> Dep["get_current_user"]
    Dep --> UID["user_id = user.id<br/>(from token, never client)"]
    UID --> Q{"Query"}
    Q -->|"create"| Stamp["trip_document['user_id'] = user_id"]
    Q -->|"read/update"| Filter["find_one({trip_id, user_id})"]
    Filter -->|"no match"| N404["404 Trip not found<br/>(no existence leak)"]
    Filter -->|"match"| OK["proceed"]
```

- `POST /trips/` stamps `user_id` server-side; the client cannot supply it.
- `GET /trips/` filters `{"user_id": ...}`; `GET /trips/{id}`, event upload/fetch, and completion all resolve the trip via `_find_owned_trip(trip_id, user_id)` → `find_one({"trip_id": ..., "user_id": ...})`.
- Analytics (`GET /trips/analytics/`) aggregates only the caller's trips; driving events are selected by `{"trip_id": {"$in": <user's trip ids>}}`.
- **Legacy trips** (documents without `user_id`) match no ownership filter and are invisible to all users. `backend/scripts/assign_legacy_trips.py <email> [--dry-run]` assigns them to an account explicitly.

### Sensor & event pipeline (on device)

`ActiveTripScreen` runs a stream pipeline per sensor sample:

1. `SensorDataRecorder.record` — raw sample stored locally.
2. `SensorFilter` — smoothing.
3. `GravityEstimator.removeGravity` — linear acceleration.
4. `SensorMetricsService` — magnitudes.
5. `MotionCalibrationService` — phone-top-as-forward calibration → longitudinal/lateral acceleration.
6. `DrivingEventDetector.detect` — classifies `normal | suddenAcceleration | suddenBraking | harshTurn`.

Only non-`normal` events are recorded. GPS comes from `LocationService` (geolocator stream, accuracy ≤ 25 m) accumulating distance and max speed for the trip upload.

### MongoDB collections

| Collection | Key fields | Notes |
|---|---|---|
| `users` | `_id`, `name`, `email` (unique by app check), `password_hash`, `created_at` | Written by `/auth/register` |
| `trips` | `trip_id` (client UUID), `user_id`, `start_time`, `end_time`, `duration_seconds`, `distance_km`, `average_speed_kmh`, `max_speed_kmh`, `overall_status`, `event_count`, `notification_status?`, `notification_attempted_at?` | `notification_status` implements exactly-once completion |
| `driving_events` | `trip_id`, `user_id`, `type`, `timestamp`, `value` | `type` ∈ `normal`, `suddenAcceleration`, `suddenBraking`, `harshTurn` |

Relationships: `trips.user_id → users._id` (string form); `driving_events.trip_id → trips.trip_id`.

### Trip completion & n8n email automation

```mermaid
sequenceDiagram
    participant F as Flutter App
    participant API as FastAPI /trips/{id}/complete
    participant DB as MongoDB
    participant N8N as n8n workflow
    participant G as Gmail SMTP

    F->>API: POST /trips/{id}/complete (Bearer JWT)
    API->>DB: find trip scoped by user_id (404 if foreign/missing)
    API->>DB: count driving_events == trip.event_count?<br/>and trip is complete? (else 409)
    API->>DB: atomic claim: set notification_status="sending"<br/>where status does not exist
    alt already claimed
        API-->>F: notification_status: already_processed
    else claimed
        API->>DB: load owner user record
        API->>N8N: POST webhook {trip_id, recipient_email,<br/>user_name, distance_km, duration_seconds,<br/>average_speed_kmh, max_speed_kmh, driving_events[]}
        alt webhook OK
            API->>DB: notification_status="sent"
            API-->>F: sent
        else webhook fails
            API->>DB: notification_status="failed"
            API-->>F: failed (trip stays saved)
        end
    end
    N8N->>G: Send an Email to recipient_email
```

Key properties:

- `recipient_email` and `user_name` come **only** from the authenticated user's `users` document — client input is never trusted.
- The `update_one` claim on `notification_status: {$exists: false}` makes completion idempotent; retries return `already_processed` without re-sending.
- Webhook failure is caught (`httpx.HTTPError`, `RuntimeError`), logged, and recorded as `failed` — it never rolls back the saved trip.
- n8n uses a 5s timeout (`connect=2s`) and its own Gmail SMTP credential, configured outside this repo.

## Data Flow Summary

1. **Register/login** → JWT stored in `flutter_secure_storage`; every subsequent API call sends `Authorization: Bearer <jwt>`.
2. **Trip start** → sensors+GPS recorded locally (offline-capable).
3. **Trip end** → trip doc → event docs (one POST each) → complete → n8n email.
4. **Reads** → `/trips/`, `/trips/{id}`, `/trips/{id}/events`, `/trips/analytics/` all return only the caller's data.
5. **Session expiry** → any `401` on a protected request triggers `AuthService.handleUnauthorized`, clearing token + state and returning to the login flow.

## Error Handling & Security Boundaries

- `ApiService._requestJson` normalizes transport errors (timeout, `ClientException`/`SocketException`), non-JSON bodies (empty/HTML/array) and HTTP errors into `{success:false, message}` with status codes; parse failures in list endpoints skip malformed records rather than failing the screen.
- Backend returns `404` (not `403`) for foreign trips to avoid leaking existence; auth failures return `401`.
- Cleartext HTTP is permitted only in **debug** Android builds and only for the dev backend addresses via `network_security_config.xml`; release builds deny cleartext.
- Secrets live only in `backend/.env` (git-ignored); `.env.example` contains placeholders.
