FROM python:3.10-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    HOME=/home/appuser \
    PROMETHEUS_MULTIPROC_DIR=/tmp/prometheus

WORKDIR /app

COPY requirements.txt .

RUN pip install --no-cache-dir -r requirements.txt

COPY services/url-service/app.py .
COPY services/url-service/gunicorn.conf.py .

RUN useradd --create-home --uid 10001 appuser \
    && mkdir -p "$PROMETHEUS_MULTIPROC_DIR" \
    && chown -R appuser:appuser /app "$PROMETHEUS_MULTIPROC_DIR"

USER 10001

EXPOSE 5000

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/livez')"

CMD ["gunicorn", "--config", "gunicorn.conf.py", "app:app"]
