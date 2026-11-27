from contextlib import closing
import os
import secrets
import string
import threading
import time
from urllib.parse import urlparse

import psycopg2
from flask import Flask, Response, jsonify, redirect, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    Counter,
    Histogram,
    generate_latest,
    multiprocess,
)
from werkzeug.exceptions import HTTPException


app = Flask(__name__)

MAX_URL_LENGTH = 2048
CODE_LENGTH = 6
CODE_ATTEMPTS = 5
SCHEMA_LOCK_ID = 72531001

CREATE_URLS_TABLE = """
CREATE TABLE IF NOT EXISTS urls (
    id SERIAL PRIMARY KEY,
    code VARCHAR(20) UNIQUE NOT NULL,
    original_url TEXT NOT NULL
)
"""

# HTTP metrics
HTTP_REQUESTS = Counter(
    "http_requests_total",
    "Total number of HTTP requests",
    ["method", "endpoint", "status"]
)

HTTP_REQUEST_DURATION = Histogram(
    "http_request_duration_seconds",
    "HTTP request processing duration",
    ["method", "endpoint"]
)

# Business metrics
URLS_CREATED = Counter(
    "url_shortener_created_total",
    "Total number of successfully created short URLs"
)

DATABASE_ERRORS = Counter(
    "url_shortener_database_errors_total",
    "Total number of database errors"
)

# Health probes are excluded from application metrics
PROBE_PATHS = {"/health", "/livez", "/readyz", "/metrics"}

_schema_ready = False
_schema_lock = threading.Lock()


@app.before_request
def start_timer():
    request.start_time = time.time()


@app.after_request
def record_metrics(response):
    if request.path not in PROBE_PATHS:
        duration = time.time() - getattr(request, "start_time", time.time())

        HTTP_REQUESTS.labels(
            method=request.method,
            endpoint=request.endpoint or "unknown",
            status=response.status_code
        ).inc()

        HTTP_REQUEST_DURATION.labels(
            method=request.method,
            endpoint=request.endpoint or "unknown"
        ).observe(duration)

    return response


@app.errorhandler(HTTPException)
def handle_http_exception(error):
    return jsonify({
        "error": error.description
    }), error.code


@app.errorhandler(Exception)
def handle_unexpected_error(error):
    app.logger.exception("Unhandled exception")
    return jsonify({
        "error": "internal server error"
    }), 500


def get_db_connection():
    return psycopg2.connect(
        host=os.getenv("DATABASE_HOST", "localhost"),
        port=os.getenv("DATABASE_PORT", "5432"),
        database=os.getenv("DATABASE_NAME", "urlshortener"),
        user=os.getenv("DATABASE_USER", "urluser"),
        password=os.getenv("DATABASE_PASSWORD", "urlpassword"),
        connect_timeout=int(os.getenv("DATABASE_CONNECT_TIMEOUT", "3")),
        application_name="url-shortener",
    )


def ensure_schema():
    """Create the schema once per process, safely across replicas."""
    global _schema_ready

    if _schema_ready:
        return

    with _schema_lock:
        if _schema_ready:
            return

        with closing(get_db_connection()) as conn:
            with conn.cursor() as cur:
                # Serialize schema creation between pods and workers.
                cur.execute("SELECT pg_advisory_xact_lock(%s)", (SCHEMA_LOCK_ID,))
                cur.execute(CREATE_URLS_TABLE)
            conn.commit()

        _schema_ready = True


def database_ready():
    try:
        with closing(get_db_connection()) as conn, conn.cursor() as cur:
            cur.execute("SELECT 1")
        return True

    except Exception as exc:
        app.logger.warning("Database health check failed: %s", exc)
        return False


def generate_code(length=CODE_LENGTH):
    characters = string.ascii_letters + string.digits
    return ''.join(secrets.choice(characters) for _ in range(length))


def is_valid_url(value):
    if not isinstance(value, str):
        return False

    value = value.strip()

    if not value or len(value) > MAX_URL_LENGTH:
        return False

    parsed = urlparse(value)

    return parsed.scheme in ("http", "https") and bool(parsed.netloc)


@app.get("/metrics")
def metrics():
    # With gunicorn's multiple workers, metrics must be aggregated
    # from the shared multiprocess directory.
    if os.getenv("PROMETHEUS_MULTIPROC_DIR"):
        registry = CollectorRegistry()
        multiprocess.MultiProcessCollector(registry)
        payload = generate_latest(registry)
    else:
        payload = generate_latest()

    return Response(payload, mimetype=CONTENT_TYPE_LATEST)


@app.get("/livez")
def livez():
    return jsonify({
        "status": "ok"
    })


@app.get("/readyz")
def readyz():
    if not database_ready():
        DATABASE_ERRORS.inc()

        return jsonify({
            "status": "error",
            "database": "unavailable"
        }), 503

    return jsonify({
        "status": "ok",
        "database": "ok"
    })


@app.get("/health")
def health():
    # Kept for backwards compatibility; behaves like a readiness probe.
    return readyz()


@app.post("/shorten")
def shorten_url():
    data = request.get_json(silent=True)

    if not isinstance(data, dict) or "url" not in data:
        return jsonify({
            "error": "url is required"
        }), 400

    if not is_valid_url(data["url"]):
        return jsonify({
            "error": "url must be a valid http(s) URL"
        }), 400

    original_url = data["url"].strip()

    try:
        ensure_schema()

        with closing(get_db_connection()) as conn:
            code = None

            for _ in range(CODE_ATTEMPTS):
                candidate = generate_code()

                try:
                    with conn.cursor() as cur:
                        cur.execute(
                            """
                            INSERT INTO urls (code, original_url)
                            VALUES (%s, %s)
                            """,
                            (candidate, original_url)
                        )

                    conn.commit()
                    code = candidate
                    break

                except psycopg2.errors.UniqueViolation:
                    # Extremely unlikely, but retry with a new code.
                    conn.rollback()

            if code is None:
                return jsonify({
                    "error": "could not generate a unique code"
                }), 500

        URLS_CREATED.inc()

        return jsonify({
            "code": code,
            "url": original_url,
            "short_url": f"/{code}"
        }), 201

    except Exception:
        DATABASE_ERRORS.inc()
        raise


@app.get("/<code>")
def redirect_url(code):
    try:
        ensure_schema()

        with closing(get_db_connection()) as conn, conn.cursor() as cur:
            cur.execute(
                """
                SELECT original_url
                FROM urls
                WHERE code = %s
                """,
                (code,)
            )

            result = cur.fetchone()

    except Exception:
        DATABASE_ERRORS.inc()
        raise

    if not result:
        return jsonify({
            "error": "URL not found"
        }), 404

    return redirect(result[0])


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5001)
