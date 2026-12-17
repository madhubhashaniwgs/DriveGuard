from fastapi import FastAPI

from database import client
from routes.auth import router as auth_router
from routes.trips import router as trips_router

app = FastAPI(title="DriveGuard API")

app.include_router(auth_router)
app.include_router(trips_router)


@app.get("/")
def root():
    return {
        "message": "DriveGuard API is running!"
    }


@app.get("/health")
def health_check():
    try:
        client.admin.command("ping")

        return {
            "status": "healthy",
            "database": "connected"
        }

    except Exception as e:
        return {
            "status": "unhealthy",
            "database": "disconnected",
            "error": str(e)
        }