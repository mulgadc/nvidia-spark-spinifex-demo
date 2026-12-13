#!/bin/sh
# Install Flask and gunicorn from Debian packages for the web app.
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates python3-flask python3-boto3 python3-psycopg python3-pil gunicorn
id spark >/dev/null 2>&1 || useradd --system --home-dir /opt/spark-demo --shell /usr/sbin/nologin spark
mkdir -p /opt/spark-demo /etc/systemd/system

cat > /etc/systemd/system/spark-web.service <<'UNIT'
[Unit]
Description=Spark demo web app
After=network-online.target
Wants=network-online.target
[Service]
User=spark
WorkingDirectory=/opt/spark-demo
EnvironmentFile=/etc/spark-demo/env
AmbientCapabilities=CAP_NET_BIND_SERVICE
ExecStart=/usr/bin/gunicorn --bind 0.0.0.0:80 --workers 3 --threads 4 --timeout 120 app:app
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
apt-get clean
rm -rf /var/lib/apt/lists/*
mkdir -p /usr/local/lib/spark-demo
echo web > /usr/local/lib/spark-demo/web.installed
