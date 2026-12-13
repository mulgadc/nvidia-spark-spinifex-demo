#!/bin/sh
# Build the demo AMI: the Debian 13 arm64 cloud image with app/install/*.sh run
# and the app code in /opt/spark-demo.
# Run it on an arm64 Linux host with KVM and libguestfs (a DGX Spark works).
# Output: $OUT/spark-demo-$VERSION-arm64.qcow2 and its .sha256 file.
set -eu
VERSION=${VERSION:-v1}
OUT=${OUT:-$(pwd)/build}
SIZE=${SIZE:-20G}
BASE_URL=https://cloud.debian.org/images/cloud/trixie/latest
BASE=debian-13-genericcloud-arm64.qcow2
NAME=spark-demo-$VERSION-arm64.qcow2
repo=$(cd "$(dirname "$0")/.." && pwd)

[ "$(uname -m)" = aarch64 ] || { echo "build.sh: run this on an arm64 host" >&2; exit 1; }
mkdir -p "$OUT"
cd "$OUT"

curl -fsSL -o "$BASE" "$BASE_URL/$BASE"
curl -fsSL "$BASE_URL/SHA512SUMS" | grep " $BASE\$" | sha512sum -c

qemu-img create -f qcow2 work.qcow2 "$SIZE"
virt-resize --expand /dev/sda1 "$BASE" work.qcow2
virt-customize -a work.qcow2 --network --memsize 4096 --smp 4 \
    --mkdir /usr/local/lib/spark-demo \
    --copy-in "$repo/app/install:/usr/local/lib/spark-demo" \
    --run-command /usr/local/lib/spark-demo/install/web.sh \
    --run-command /usr/local/lib/spark-demo/install/vision.sh \
    --run-command /usr/local/lib/spark-demo/install/llm.sh \
    --copy-in "$repo/app/vision/worker.py:/opt/spark-demo" \
    --copy-in "$repo/app/web/app.py:/opt/spark-demo" \
    --run-command 'chown spark:spark /opt/spark-demo/worker.py /opt/spark-demo/app.py' \
    --run-command 'cloud-init clean --logs' \
    --truncate /etc/machine-id

qemu-img convert -c -O qcow2 work.qcow2 "$NAME"
rm work.qcow2
sha256sum "$NAME" > "$NAME.sha256"
ls -l "$NAME"
cat "$NAME.sha256"
