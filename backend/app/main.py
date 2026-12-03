import logging
from contextlib import asynccontextmanager
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from app.core.config import settings
from app.db.mongo import close_mongo_connection, connect_to_mongo, mongo
from app.routers import auth, documents, events, notes, preferences, tasks

logger = logging.getLogger("uvicorn.error")

@asynccontextmanager
async def lifespan(_: FastAPI):
    await connect_to_mongo()
    yield
    await close_mongo_connection()


app = FastAPI(title=settings.APP_NAME, version="1.0.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=[settings.FRONTEND_ORIGIN],
    allow_credentials=True,
    allow_methods=["GET", "POST", "PATCH", "PUT", "DELETE", "OPTIONS"],
    allow_headers=["Content-Type", "Authorization"],
)

app.include_router(auth.router)
app.include_router(tasks.router)
app.include_router(notes.router)
app.include_router(events.router)
app.include_router(preferences.router)
app.include_router(documents.router)


@app.get("/api/health", tags=["Health"])
async def health_check():
    if mongo.client is None:
        raise HTTPException(status_code=503, detail="Database client not initialized.")
    try:
        await mongo.client.admin.command("ping")
    except Exception as exc:
        # Full error in the logs; only its type in the public response
        # (e.g. ServerSelectionTimeoutError, OperationFailure, AutoReconnect).
        logger.exception("Health check: MongoDB ping failed")
        raise HTTPException(
            status_code=503, detail=f"Database unreachable: {type(exc).__name__}"
        ) from exc
    return {"status": "ok", "database": "connected"}
