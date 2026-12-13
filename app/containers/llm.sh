#!/bin/sh
# LLM container: the Ollama arm64 release, on the GPU that the scheduler gives it.
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl zstd
if [ ! -x /usr/local/bin/ollama ]; then
    curl -fsSL -o /var/tmp/ollama.tar.zst "https://github.com/ollama/ollama/releases/download/${OLLAMA_VERSION}/ollama-linux-arm64.tar.zst"
    echo "${OLLAMA_SHA256}  /var/tmp/ollama.tar.zst" | sha256sum -c
    tar -C /usr/local -xf /var/tmp/ollama.tar.zst
    rm /var/tmp/ollama.tar.zst
fi
export OLLAMA_HOST=0.0.0.0:11434 OLLAMA_CONTEXT_LENGTH=4096 OLLAMA_KEEP_ALIVE=-1
/usr/local/bin/ollama serve &
server=$!
until curl -fsS -o /dev/null http://127.0.0.1:11434/api/version; do sleep 2; done
/usr/local/bin/ollama pull "$LLM_MODEL"
wait "$server"
