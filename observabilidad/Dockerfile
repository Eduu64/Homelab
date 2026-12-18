# Monitor: Python sobre Alpine (~50 MB de imagen, frente a ~120 MB de slim)
FROM python:3.12-alpine

# tzdata = horas locales en los mensajes (TZ la fija el compose)
# ca-certificates = TLS hacia Discord a travÃ©s del proxy
RUN apk upgrade --no-cache && apk add --no-cache tzdata ca-certificates

# pip solo hace falta para instalar; en ejecución solo aporta CVE.
RUN pip install --no-cache-dir "Pillow>=11,<14" && pip uninstall -y pip

WORKDIR /app
COPY monitor.py daily_history.py dashboard.py discord_image.py ssh_activity.py docker_metrics.py monitor_settings.py seguridad.py ./

CMD ["python3", "-u", "monitor.py"]
