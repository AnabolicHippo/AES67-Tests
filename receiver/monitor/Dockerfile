# =============================================================================
# AES67 Monitor Dashboard – lightweight Python HTTP server
# Bridge-networked so Docker Desktop can forward ports to Windows
# =============================================================================
FROM python:3.12-slim

COPY dashboard_server.py /app/dashboard_server.py
COPY dashboard.html      /app/dashboard.html

WORKDIR /app
EXPOSE 8080/tcp

CMD ["python3", "/app/dashboard_server.py"]
