#!/bin/sh
# Vision container: PyTorch with CUDA and Ultralytics YOLO, on the GPU that the
# scheduler gives it. Credentials come from the node or task role.
set -eu
export DEBIAN_FRONTEND=noninteractive
printf '%s' "$CA_B64" | base64 -d > /usr/local/share/ca-certificates/spinifex.crt
update-ca-certificates
apt-get update
apt-get install -y --no-install-recommends libgl1 libglib2.0-0t64
mkdir -p /var/tmp/pip /app "$YOLO_CONFIG_DIR"
TMPDIR=/var/tmp/pip pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cu130 torch==2.14.1 torchvision==0.29.1
TMPDIR=/var/tmp/pip pip install --no-cache-dir ultralytics==8.4.233 boto3==1.44.23 "psycopg[binary]==3.3.10"
printf '%s' "$WORKER_PY" | base64 -d | gunzip > /app/worker.py
cd /app
exec python -u /app/worker.py
