"""hello-db: smallest useful consumer of a PostgresDatabase.

Every GET / inserts a row into hits and returns the running total plus the
latest rows. /healthz is liveness (no database), /readyz is readiness (needs
the database), Prometheus metrics are served on a second port.
"""
import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from prometheus_client import Counter, Histogram, start_http_server
from psycopg_pool import ConnectionPool

DATABASE_URL = os.environ["DATABASE_URL"]
PORT = int(os.environ.get("PORT", "8080"))
METRICS_PORT = int(os.environ.get("METRICS_PORT", "9113"))

REQUESTS = Counter("hello_db_requests_total", "HTTP requests", ["path", "code"])
QUERY_SECONDS = Histogram("hello_db_query_seconds", "Database time per request")

pool = ConnectionPool(DATABASE_URL, min_size=1, max_size=5, open=False)
ready = threading.Event()


def init_db():
    """Create the table once the database accepts connections."""
    while True:
        try:
            pool.open(wait=True, timeout=10)
            with pool.connection() as conn:
                conn.execute(
                    "CREATE TABLE IF NOT EXISTS hits ("
                    " id bigserial PRIMARY KEY,"
                    " at timestamptz NOT NULL DEFAULT now(),"
                    " client text)"
                )
            ready.set()
            print("database ready", flush=True)
            return
        except Exception as exc:  # database not up yet
            print(f"waiting for database: {exc}", flush=True)
            time.sleep(3)


class Handler(BaseHTTPRequestHandler):
    server_version = "hello-db"

    def _send(self, code, body, label):
        payload = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)
        REQUESTS.labels(path=label, code=str(code)).inc()

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/healthz":
            return self._send(200, {"status": "ok"}, "/healthz")
        if path == "/readyz":
            if not ready.is_set():
                return self._send(503, {"status": "database not ready"}, "/readyz")
            try:
                with pool.connection() as conn:
                    conn.execute("SELECT 1")
            except Exception as exc:
                return self._send(503, {"status": str(exc)}, "/readyz")
            return self._send(200, {"status": "ok"}, "/readyz")
        if path == "/":
            if not ready.is_set():
                return self._send(503, {"error": "database not ready"}, "/")
            try:
                with QUERY_SECONDS.time(), pool.connection() as conn:
                    conn.execute(
                        "INSERT INTO hits (client) VALUES (%s)",
                        (self.headers.get("X-Forwarded-For", self.client_address[0]),),
                    )
                    total = conn.execute("SELECT count(*) FROM hits").fetchone()[0]
                    rows = conn.execute(
                        "SELECT id, at, client FROM hits ORDER BY id DESC LIMIT 5"
                    ).fetchall()
            except Exception as exc:
                return self._send(500, {"error": str(exc)}, "/")
            latest = [{"id": r[0], "at": r[1].isoformat(), "client": r[2]} for r in rows]
            return self._send(200, {"service": "hello-db", "total_hits": total, "latest": latest}, "/")
        self._send(404, {"error": "not found"}, "other")


if __name__ == "__main__":
    start_http_server(METRICS_PORT)
    threading.Thread(target=init_db, daemon=True).start()
    print(f"listening on :{PORT}, metrics on :{METRICS_PORT}", flush=True)
    ThreadingHTTPServer(("", PORT), Handler).serve_forever()
