#!/bin/sh
# Install Ollama and pull the model into /var/lib/ollama.
# The AMI build, the LLM container image and the EC2 boot use this script.
set -eu
. "$(dirname "$0")/versions.env"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl zstd
curl -fsSL -o /var/tmp/ollama.tar.zst "https://github.com/ollama/ollama/releases/download/$OLLAMA_VERSION/ollama-linux-arm64.tar.zst"
echo "$OLLAMA_SHA256  /var/tmp/ollama.tar.zst" | sha256sum -c
tar -C /usr/local -xf /var/tmp/ollama.tar.zst
rm /var/tmp/ollama.tar.zst
id ollama >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/ollama --shell /usr/sbin/nologin ollama

# A temporary server pulls the model, so that the model is part of the image.
as_ollama() { runuser -u ollama -- env HOME=/var/lib/ollama OLLAMA_HOST=127.0.0.1:11434 "$@"; }
as_ollama /usr/local/bin/ollama serve >/var/tmp/ollama-pull.log 2>&1 &
server=$!
until curl -fsS -o /dev/null http://127.0.0.1:11434/api/version; do sleep 1; done
as_ollama /usr/local/bin/ollama pull "$LLM_MODEL"
kill "$server"
wait "$server" || true
rm -f /var/tmp/ollama-pull.log

mkdir -p /etc/systemd/system
cat > /etc/systemd/system/ollama.service <<'UNIT'
[Unit]
Description=Ollama
After=network-online.target
Wants=network-online.target
[Service]
User=ollama
Environment=HOME=/var/lib/ollama
Environment=OLLAMA_HOST=0.0.0.0:11434
Environment=OLLAMA_CONTEXT_LENGTH=4096
Environment=OLLAMA_KEEP_ALIVE=-1
ExecStart=/usr/local/bin/ollama serve
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
apt-get clean
rm -rf /var/lib/apt/lists/*
mkdir -p /usr/local/lib/spark-demo
echo "$OLLAMA_VERSION $LLM_MODEL" > /usr/local/lib/spark-demo/llm.installed
