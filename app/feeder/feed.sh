#!/bin/sh
# Uploads the sample images to s3://<bucket>/captures/ like a camera feed.
# Each upload gets its own key, so two images with one file name never
# replace each other.
#
# Usage: feed.sh <bucket> [--interval SECONDS] [--count N] [image ...]
# Needs the aws CLI with the spinifex profile (S3 endpoint and CA bundle).
set -eu

[ $# -ge 1 ] || { echo "usage: $0 <bucket> [--interval S] [--count N] [image ...]" >&2; exit 2; }
bucket=$1
shift
interval=0
count=0
while [ $# -gt 0 ]; do
    case $1 in
        --interval) interval=$2; shift 2 ;;
        --count) count=$2; shift 2 ;;
        *) break ;;
    esac
done

dir=$(CDPATH='' cd -- "$(dirname -- "$0")/../../images" && pwd)
if [ $# -eq 0 ]; then
    set -- "$dir"/*.jpg
fi

endpoint=${S3_ENDPOINT:-https://127.0.0.1:8443}
n=0
for f in "$@"; do
    day=$(date -u +%Y-%m-%d)
    key="captures/$day/$(date -u +%H%M%S)-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')-$(basename "$f")"
    aws s3 cp --only-show-errors --endpoint-url "$endpoint" --content-type image/jpeg "$f" "s3://$bucket/$key"
    echo "uploaded $key"
    n=$((n + 1))
    if [ "$count" -gt 0 ] && [ "$n" -ge "$count" ]; then break; fi
    if [ "$interval" -gt 0 ]; then sleep "$interval"; fi
done
