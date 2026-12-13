#!/bin/sh
# Web container: Flask under gunicorn on port 80. Credentials come from the node or task role.
set -eu
printf '%s' "$CA_B64" | base64 -d > /usr/local/share/ca-certificates/spinifex.crt
update-ca-certificates
pip install --no-cache-dir flask boto3==1.44.23 "psycopg[binary]==3.3.10" pillow gunicorn
mkdir -p /app
printf '%s' "$APP_PY" | base64 -d | gunzip > /app/app.py
exec gunicorn --chdir /app --bind 0.0.0.0:80 --workers 3 --threads 4 --timeout 120 app:app
