# DriveGuard

**Smart driving monitor — safer drives, smarter journeys.**

DriveGuard is a mobile driver-behavior monitoring and trip analytics application. It tracks trips using GPS, detects harsh driving events (sudden acceleration, sudden braking, harsh turns) from the phone's motion sensors, stores everything in MongoDB, and sends an automated trip report email through n8n when a trip is completed.

## Problem & Objectives

Aggressive driving — harsh braking, rapid acceleration, sharp turns — increases accident risk and vehicle wear, but drivers rarely get feedback. DriveGuard's objectives:

- Detect and record unsafe driving maneuvers in real time using on-device sensors.
- Give each user a private history and analytics dashboard of their trips.
- Notify users automatically by email when a trip is completed.

## Key Features

- **User accounts** — registration, login, JWT sessions persisted securely on device.
- **Trip tracking** — GPS distance/speed plus accelerometer, gyroscope and magnetometer sampling.
- **Driving event detection** — sudden acceleration, sudden braking and harsh-turn detection with calibration.
- **Trip history & details** — per-user list sorted newest-first, with per-trip driving events.
- **Trip analytics** — totals, distance, average/max speed, event breakdown charts, recent trips.
- **Automated email reports** — trip completion triggers an n8n workflow that emails the report to the registered user's address.

## Technology Stack

| Layer | Technology |
|---|---|
| Frontend | Flutter (Dart), `sensors_plus`, `geolocator`, `http`, `fl_chart`, `flutter_secure_storage` |
| Backend | Python, FastAPI, Uvicorn, Pydantic v2 |
| Database | MongoDB Atlas (via `pymongo`) |
| Authentication | JWT (`PyJWT`) + bcrypt password hashing |
| Automation | n8n (webhook → email via Gmail SMTP) |
| Communication | REST over HTTP (JSON) |

## Architecture Overview

```mermaid
flowchart LR
    subgraph Phone["Flutter App (Android)"]
        UI["Screens: Auth, Home,<br/>History, Analytics, Trip"]
        SVC["Services: ApiService,<br/>AuthService, Sensor/GPS services"]
        UI --> SVC
    end

    subgraph Laptop["Backend (FastAPI)"]
        API["Routers: /auth, /trips"]
        AUTH["JWT auth dependency"]
        API --> AUTH
    end

    Phone -- "REST + Bearer JWT" --> API
    API --> Mongo[("MongoDB Atlas<br/>users, trips, driving_events")]
    API -- "POST webhook" --> N8N["n8n workflow"]
    N8N -- "Gmail SMTP" --> Mail(["User email"])
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for details.

## Repository Structure

```
driveguard/
├── backend/
│   ├── main.py               # FastAPI app, / and /health
│   ├── auth.py               # JWT create/verify, bcrypt, get_current_user
│   ├── database.py           # Lazy MongoDB connection (_LazyMongo)
│   ├── models/               # Pydantic schemas (trip, driving_event, user)
│   ├── routes/
│   │   ├── auth.py           # /auth/register, /auth/login, /auth/me
│   │   └── trips.py          # /trips CRUD, events, analytics, complete
│   ├── scripts/
│   │   └── assign_legacy_trips.py  # assign pre-auth trips to a user
│   ├── tests/                # unittest suite (auth, ownership, completion)
│   ├── requirements.txt
│   └── .env.example
└── frontend/
    └── lib/
        ├── config/api_config.dart     # backend base URL
        ├── models/                    # TripData, TripHistoryData, ...
        ├── screens/                   # AuthGate, Login, Register, Home,
        │                              # History, Analytics, Trip screens
        ├── services/                  # ApiService, AuthService,
        │                              # sensor/GPS/location services
        └── widgets/
```

## Prerequisites

- Python 3.12+ with a virtual environment
- MongoDB Atlas account (or local MongoDB for dev)
- Flutter SDK (stable channel)
- Android device or emulator for the mobile app
- n8n (self-hosted or cloud) for email automation

## Backend Setup

```bash
cd backend
python -m venv venv
# Windows:
venv\Scripts\activate
# macOS/Linux:
source venv/bin/activate

pip install -r requirements.txt
```

Create `backend/.env` from `.env.example` and fill in real values (see [docs/SETUP.md](docs/SETUP.md)):

```env
MONGODB_URL=mongodb+srv://<user>:<password>@<cluster>.mongodb.net/
MONGODB_DATABASE=driveguard
N8N_WEBHOOK_URL=https://<your-n8n-host>/webhook/driveguard-trip-completed
JWT_SECRET=<long-random-secret>
JWT_EXPIRE_MINUTES=1440
```

Run the API (bind `0.0.0.0` so a phone on the same network can reach it):

```bash
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

Verify: `GET http://localhost:8000/health` → `{"status":"healthy","database":"connected"}`.

## Flutter Setup

```bash
cd frontend
flutter pub get
flutter run            # connected Android device/emulator
```

The API base URL is hardcoded in `frontend/lib/config/api_config.dart`:

```dart
static const String baseUrl = 'http://10.169.87.203:8000';
```

For a physical phone, set it to your development machine's LAN IP and make sure the backend is reachable (same network, firewall allows TCP 8000). For the Android emulator use `http://10.0.2.2:8000`.

## Environment Variables

| Variable | Required | Purpose |
|---|---|---|
| `MONGODB_URL` | Yes | MongoDB connection string (Atlas or local) |
| `MONGODB_DATABASE` | No (default `driveguard`) | Database name |
| `N8N_WEBHOOK_URL` | For emails | n8n webhook that sends trip reports |
| `JWT_SECRET` | Yes | JWT signing secret — never commit a real value |
| `JWT_EXPIRE_MINUTES` | No (default `1440`) | Access-token lifetime |

See [docs/SETUP.md](docs/SETUP.md) for full configuration details.

## Running Locally

1. Start MongoDB Atlas (or local MongoDB) and configure `backend/.env`.
2. Start the backend: `uvicorn main:app --reload --host 0.0.0.0 --port 8000`.
3. Point `api_config.dart` at the machine's reachable address.
4. `flutter run` on the Android device.
5. Register an account in the app, then start a trip from the Home tab.

## Testing

Backend (from `backend/`):

```bash
python -m unittest discover -s tests -v
```

Flutter (from `frontend/`):

```bash
dart format lib test
flutter analyze
flutter test
```

## API Documentation

All endpoints are documented in [docs/API.md](docs/API.md). Interactive OpenAPI docs are available at `http://localhost:8000/docs` while the backend is running.

## Security Considerations

- Passwords are hashed with bcrypt; hashes are never returned by the API.
- All `/trips` endpoints require a valid JWT; `user_id` is derived server-side from the token.
- Users can only read/modify their own trips; foreign and unassigned legacy trips return 404.
- JWT secret comes from the environment; `.env` is git-ignored and `.env.example` holds placeholders only.
- The Android app permits cleartext HTTP **only in debug builds** and only to the configured dev backend (`network_security_config.xml`); release builds deny cleartext.

## Known Limitations

- Cleartext HTTP is used for the dev backend; use HTTPS/TLS for any non-local deployment.
- Legacy trips created before authentication have no `user_id` and are invisible until assigned via `backend/scripts/assign_legacy_trips.py`.
- There is no server-side token revocation; logout is client-side and expired tokens are rejected on the next request.
- Email delivery depends on the external n8n workflow and Gmail SMTP credentials configured outside this repo.

## Future Improvements

- HTTPS termination (reverse proxy) and certificate pinning for production.
- Token refresh/revocation and optional biometric unlock.
- Background trip recording and trip replay from stored sensor data.
- Driver score aggregation and per-event severity thresholds configurable per user.

## License

No license file is present in this repository.
