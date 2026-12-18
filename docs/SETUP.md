# DriveGuard Setup Guide

Step-by-step local development setup. For architecture details see [ARCHITECTURE.md](ARCHITECTURE.md); for endpoints see [API.md](API.md).

## Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Python | 3.12+ | Backend runtime |
| MongoDB Atlas | — | Cloud DB (free tier works); local MongoDB also fine |
| Flutter SDK | stable | `flutter doctor` should be clean |
| Android device/emulator | API 21+ | Physical device recommended for sensors/GPS |
| n8n | latest | Self-hosted (Docker) or n8n Cloud — for email automation |
| Gmail account | — | With an App Password for SMTP (see below) |

## 1. Clone & Backend

```bash
git clone <repo-url> driveguard
cd driveguard/backend
python -m venv venv
```

Windows:

```powershell
venv\Scripts\activate
pip install -r requirements.txt
```

macOS/Linux:

```bash
source venv/bin/activate
pip install -r requirements.txt
```

`requirements.txt` includes: `fastapi`, `uvicorn`, `pymongo`, `pydantic`, `python-dotenv`, `httpx`, `pyjwt`, `bcrypt`, `email-validator` (plus transitive deps).

## 2. MongoDB Atlas

1. Create a free cluster at <https://www.mongodb.com/cloud/atlas>.
2. Create a database user (Database Access) and note the password.
3. Under Network Access, allow your IP — **and `0.0.0.0/0` temporarily** if the backend must be reached from other devices during dev (Atlas IP allowlist applies to the backend host only, so your laptop's IP is enough).
4. Copy the connection string (SRV format, `mongodb+srv://...`).

## 3. Backend `.env`

Copy the example and fill in real values:

```bash
cp .env.example .env   # Windows: copy .env.example .env
```

```env
MONGODB_URL=mongodb+srv://<db-user>:<db-password>@<cluster>.mongodb.net/?retryWrites=true&w=majority
MONGODB_DATABASE=driveguard
N8N_WEBHOOK_URL=https://<your-n8n-host>/webhook/driveguard-trip-completed
JWT_SECRET=<generate-a-long-random-string>
JWT_EXPIRE_MINUTES=1440
```

- `JWT_SECRET`: generate e.g. `python -c "import secrets; print(secrets.token_hex(32))"`. Never commit the real value — `.env` is git-ignored.
- `N8N_WEBHOOK_URL`: leave as the example placeholder until the n8n workflow is deployed; without it, trip completion still saves the trip but reports `notification_status: "failed"`.

## 4. Start the Backend

From `backend/` with the venv activated:

```bash
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

`--host 0.0.0.0` is required for phones/other machines to reach the API. Verify:

```bash
curl http://localhost:8000/health
# {"status":"healthy","database":"connected"}
```

The first request may take a few seconds while the lazy MongoDB connection is established.

## 5. Flutter App

```bash
cd ../frontend
flutter pub get
```

### Configure the API base URL

`frontend/lib/config/api_config.dart` contains a hardcoded URL:

```dart
static const String baseUrl = 'http://10.169.87.203:8000';
```

Choose the right value for your setup:

| Scenario | `baseUrl` value |
|---|---|
| Android emulator | `http://10.0.2.2:8000` (emulator's alias for host localhost) |
| Physical phone, same Wi-Fi/hotspot | `http://<laptop-LAN-IP>:8000` |
| Backend on same machine (desktop/web dev) | `http://localhost:8000` or `http://127.0.0.1:8000` |

Find the laptop IP: `ipconfig` (Windows) / `ip addr` (Linux) / `ifconfig` (macOS).

### Device requirements

- Android: enable **Developer options → USB debugging**; grant location permission when prompted (the app needs fine location for GPS trips).
- Keep phone and laptop on the same network; ensure Windows Firewall allows inbound TCP 8000 (a "Python" allow rule is typically created automatically — verify under *Windows Defender Firewall → Inbound Rules*).
- The app uses cleartext HTTP; this is permitted **only in debug builds** via `android/app/src/main/res/xml/network_security_config.xml`, which whitelists only the dev backend IP/localhost. If you change the backend IP, update the `<domain>` entries in that file too.

### Run

```bash
flutter run            # connected device
# or
flutter build apk --debug
```

On first launch: landing screen → **GET STARTED** → Login/Register → Home.

## 6. n8n Email Automation

The backend posts trip reports to `N8N_WEBHOOK_URL` on `POST /trips/{id}/complete`. The workflow is managed in n8n (not stored in this repo).

### n8n setup

1. Run n8n — Docker example:

   ```bash
   docker run -it --rm -p 5678:5678 -v n8n_data:/home/node/.n8n docker.n8n.io/n8nio/n8n
   ```

   Open <http://localhost:5678> and create the workflow (or import an existing export): **Webhook → Edit Fields → Code → Send an Email**.

2. **Webhook node**: path e.g. `driveguard-trip-completed` → URL `https://<host>/webhook/driveguard-trip-completed`. Set the backend's `N8N_WEBHOOK_URL` to this URL.
3. **Edit Fields / Code nodes**: pass through the incoming fields — `trip_id`, `recipient_email`, `user_name`, `distance_km`, `duration_seconds`, `average_speed_kmh`, `max_speed_kmh`, `driving_events` (array of `{event_type, timestamp, value}`). Handle empty `driving_events` gracefully.
4. **Send an Email node**: set the recipient dynamically to `{{ $json.recipient_email }}` — **never hardcode a test address**; the backend always sends the registered user's email. Include `user_name` and trip metrics in subject/body.
5. **Gmail SMTP credential**: in n8n, add a Gmail credential using a Google **App Password** (Google Account → Security → 2-Step Verification → App passwords). Do not store the app password in the workflow JSON or repo.

> Manual step: these n8n changes must be made in the n8n UI; they are not versioned here.

## 7. Testing

Backend (from `backend/`, venv active):

```bash
python -m unittest discover -s tests -v
```

Flutter (from `frontend/`):

```bash
dart format lib test   # check/apply formatting
flutter analyze         # static analysis
flutter test            # unit + widget tests
```

Backend tests mock MongoDB and the n8n webhook — no real emails or DB writes occur.

## 8. Legacy Trip Migration

Trips created before authentication have no `user_id` and are invisible to all users. To assign them to an account:

```bash
cd backend
python scripts/assign_legacy_trips.py user@example.com --dry-run   # preview
python scripts/assign_legacy_trips.py user@example.com             # apply
```

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `Cannot reach backend at http://...` / timeouts in app | Backend not running; wrong `baseUrl`; phone/laptop on different networks; firewall blocking TCP 8000; backend bound to `127.0.0.1` instead of `0.0.0.0` |
| `Server returned a non-JSON response` | Something else answered on that port (captive portal, proxy, stale server) — verify `curl http://<ip>:8000/health` from the phone's browser |
| `401` on every trip call | Token expired/missing — log in again; check `JWT_SECRET` is set and stable (changing it invalidates all tokens) |
| `/health` returns `database: disconnected` | Bad `MONGODB_URL`, wrong Atlas password, or IP not allowlisted |
| Trip completes but `notification_status: failed` | `N8N_WEBHOOK_URL` unset/unreachable or n8n workflow error — trip data is still saved |
| Cleartext errors on release build | Expected — cleartext is debug-only; use HTTPS for release |
| `JWT_SECRET is not configured` | Add `JWT_SECRET` to `backend/.env` and restart |

## Production Notes

- Terminate TLS (reverse proxy such as Caddy/nginx) and use `https://` in `api_config.dart`.
- The debug-only cleartext network config does not apply to release builds — keep it that way.
- Rotate `JWT_SECRET` carefully (invalidates all sessions) and keep `.env` out of version control.
