import os
import shutil

bind = "0.0.0.0:5000"
workers = int(os.getenv("GUNICORN_WORKERS", "2"))
threads = int(os.getenv("GUNICORN_THREADS", "4"))
timeout = 30
graceful_timeout = 30
keepalive = 5

accesslog = "-"
errorlog = "-"
loglevel = os.getenv("GUNICORN_LOG_LEVEL", "info")


def on_starting(server):
    """Start every container with a clean metrics directory."""
    path = os.getenv("PROMETHEUS_MULTIPROC_DIR")

    if path:
        shutil.rmtree(path, ignore_errors=True)
        os.makedirs(path, exist_ok=True)


def worker_exit(server, worker):
    """Remove metrics files of a finished worker."""
    path = os.getenv("PROMETHEUS_MULTIPROC_DIR")

    if path:
        from prometheus_client import multiprocess

        multiprocess.mark_process_dead(worker.pid)
