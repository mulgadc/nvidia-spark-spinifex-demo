#!/bin/sh
# Install PyTorch with CUDA and Ultralytics YOLO in /opt/spark-demo/venv.
# The instance or container uses the host NVIDIA driver; this installs no driver.
set -eu
. "$(dirname "$0")/versions.env"
# The package lists hold brackets; do not expand them as file names.
set -f
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates python3-venv libgl1 libglib2.0-0t64
id spark >/dev/null 2>&1 || useradd --system --home-dir /opt/spark-demo --shell /usr/sbin/nologin spark
mkdir -p /opt/spark-demo/.config /var/tmp/pip
python3 -m venv /opt/spark-demo/venv
# /tmp can be tmpfs, which counts against memory; unpack the wheels on disk.
# shellcheck disable=SC2086
TMPDIR=/var/tmp/pip /opt/spark-demo/venv/bin/pip install --no-cache-dir --index-url "$TORCH_INDEX" $TORCH_PACKAGES
# shellcheck disable=SC2086
TMPDIR=/var/tmp/pip /opt/spark-demo/venv/bin/pip install --no-cache-dir $PY_PACKAGES
rm -rf /var/tmp/pip
# Download the detection weights now, so the first start needs no download.
cd /opt/spark-demo
YOLO_CONFIG_DIR=/opt/spark-demo/.config /opt/spark-demo/venv/bin/python -c "from ultralytics import YOLO; YOLO('$YOLO_MODEL')"
chown -R spark:spark /opt/spark-demo

mkdir -p /etc/systemd/system
cat > /etc/systemd/system/spark-vision.service <<'UNIT'
[Unit]
Description=Spark demo vision worker
After=network-online.target
Wants=network-online.target
[Service]
User=spark
WorkingDirectory=/opt/spark-demo
EnvironmentFile=/etc/spark-demo/env
ExecStart=/opt/spark-demo/venv/bin/python -u /opt/spark-demo/worker.py
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
apt-get clean
rm -rf /var/lib/apt/lists/*
mkdir -p /usr/local/lib/spark-demo
echo "$TORCH_PACKAGES $PY_PACKAGES" > /usr/local/lib/spark-demo/vision.installed
