#!/bin/sh
# Container entrypoint: trust the Spinifex CA from CA_B64, then run the command.
set -eu
if [ -n "${CA_B64:-}" ]; then
    printf '%s' "$CA_B64" | base64 -d > /usr/local/share/ca-certificates/spinifex.crt
    update-ca-certificates >/dev/null
fi
exec "$@"
