#!/usr/bin/env bash
# End-to-end test of the demo, one deployment mode at a time: deploy, feed the
# sample images, check the results through the web app, then remove everything.
#
# Usage: tests/e2e.sh <ec2|ecs|eks> [mode ...]
#
# Environment:
#   TFVARS    tfvars file with your LAN addresses (required). It has the same keys
#             as terraform/<mode>/terraform.tfvars.example; keys a mode does not
#             use only give a warning.
#   NAME      name prefix (default spark-e2e-<mode>). Keep it different from a
#             live demo, because names in the VPC and the bucket use it.
#   COUNT     sample images to feed after the deploy (default 5, at most 50)
#   PRELOAD   1 (default) deploys with the 50 sample images preloaded; 0 does not
#   WAIT_MIN  minutes to wait for the web app, and again for the results (default 40)
#   KEEP=1    leave the deployment up after the test
#   WORK      work directory (default a new temporary directory)
#   TOFU      OpenTofu binary (default tofu)
#   S3_ENDPOINT  Predastore endpoint for the feeder (default https://127.0.0.1:8443)
#
# The test copies the repository into WORK, so its state never mixes with a
# deployment in this checkout. The output uses `go test -v` markers, so
# go-junit-report can turn it into a JUnit file for a nightly run.
set -uo pipefail

REPO=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TOFU=${TOFU:-tofu}
COUNT=${COUNT:-5}
PRELOAD=${PRELOAD:-1}
WAIT_MIN=${WAIT_MIN:-40}
export AWS_PROFILE=${AWS_PROFILE:-spinifex}
export S3_ENDPOINT=${S3_ENDPOINT:-https://127.0.0.1:8443}

log() { printf '    %s %s\n' "$(date -u +%H:%M:%S)" "$*"; }

[ $# -ge 1 ] || { echo "usage: $0 <ec2|ecs|eks> [mode ...]" >&2; exit 2; }
if [ -z "${TFVARS:-}" ] || [ ! -f "$TFVARS" ]; then echo "set TFVARS to your tfvars file" >&2; exit 2; fi
TFVARS=$(realpath "$TFVARS")
for m in "$@"; do
    case $m in ec2|ecs|eks) ;; *) echo "unknown mode: $m" >&2; exit 2 ;; esac
done
WORK=${WORK:-$(mktemp -d /var/tmp/spark-demo-e2e.XXXXXX)}
log "work directory: $WORK"

tf() { "$TOFU" -chdir="$1" "${@:2}" -no-color; }

# copy_repo puts the code of the repository in dir, without state or secrets.
copy_repo() {
    mkdir -p "$1"
    tar -C "$REPO" --exclude=.terraform --exclude='*.tfstate*' --exclude='*.pem' \
        --exclude=terraform.tfvars --exclude=.git -cf - app docs images terraform | tar -C "$1" -xf -
}

# bucket_of prints the bucket name of a root, or nothing when there is none.
bucket_of() {
    tf "$1" output -raw bucket 2>/dev/null | grep -E '^[a-z0-9][a-z0-9.-]{2,62}$'
}

# web_url prints the URL of the web app, or nothing while it is not known yet.
web_url() {
    local mode=$1 dir=$2 host
    if [ "$mode" = eks ]; then
        tf "$dir/terraform/eks/k8s" apply -refresh-only -auto-approve >/dev/null 2>&1
        host=$(tf "$dir/terraform/eks/k8s" output -raw ingress_hostname 2>/dev/null)
        [ -n "$host" ] && echo "http://$host/"
    else
        tf "$dir/terraform/$mode" output -raw web_url 2>/dev/null
    fi
}

# processed prints the "<n> images processed" count from the latest page.
processed() {
    curl -s -m 20 "$1" | grep -o '[0-9]* images processed' | grep -o '^[0-9]*'
}

# until_ok runs its command every 15 s until it succeeds or WAIT_MIN ends.
until_ok() {
    local end=$((SECONDS + WAIT_MIN * 60))
    until "$@"; do
        [ $SECONDS -lt $end ] || return 1
        sleep 15
    done
}

test_mode() {
    local mode=$1 dir="$WORK/$1" root name url bucket n page id
    name=${NAME:-spark-e2e-$mode}
    root="$dir/terraform/$mode"
    copy_repo "$dir"
    local preload=false expect=$COUNT
    if [ "$PRELOAD" = 1 ]; then
        preload=true
        expect=$((COUNT + $(find "$REPO/images" -maxdepth 1 -name '*.jpg' | wc -l)))
    fi
    local vars=(-var-file="$TFVARS" -var "name=$name" -var "preload_samples=$preload")

    log "apply $mode as $name"
    tf "$root" init -input=false >/dev/null || { log "init failed"; return 1; }
    tf "$root" apply -input=false -auto-approve "${vars[@]}" || { log "apply failed"; return 1; }
    if [ "$mode" = eks ]; then
        tf "$root/k8s" init -input=false >/dev/null || { log "k8s init failed"; return 1; }
        tf "$root/k8s" apply -input=false -auto-approve ||
            { log "k8s apply failed"; return 1; }
    fi
    bucket=$(bucket_of "$root")

    log "wait for the web app"
    have_web() { url=$(web_url "$mode" "$dir") && [ -n "$url" ] && [ -n "$(processed "$url")" ]; }
    until_ok have_web || { log "the web app did not answer"; return 1; }
    log "web app: $url"

    log "feed $COUNT sample images to $bucket"
    "$REPO/app/feeder/feed.sh" "$bucket" --count "$COUNT" || { log "the feeder failed"; return 1; }

    log "wait for $expect results (preloaded samples and fed images)"
    have_results() { n=$(processed "$url"); log "processed: ${n:-?}"; [ "${n:-0}" -ge "$expect" ]; }
    until_ok have_results || { log "only ${n:-0} of $expect images were processed"; return 1; }

    # One result must show a scene from the LLM, and both model timings.
    id=$(curl -s -m 20 "$url" | grep -o 'href="/r/[0-9]*"' | head -1 | grep -o '[0-9]*')
    page=$(curl -s -m 20 "${url}r/$id")
    echo "$page" | grep -q '<p><strong>[^<][^<]*</strong> ·' || { log "result $id has no scene"; return 1; }
    echo "$page" | grep -q 'ms on the GPU' || { log "result $id has no GPU timing"; return 1; }
    echo "$page" | grep -q 'LLM: [^,<][^,<]*, [0-9][0-9]* ms' || { log "result $id has no LLM timing"; return 1; }
    log "result $id: scene, GPU timing and LLM timing are present"
}

remove_mode() {
    local mode=$1 dir="$WORK/$1" root bucket name
    name=${NAME:-spark-e2e-$mode}
    root="$dir/terraform/$mode"
    [ -d "$root" ] || return 0
    log "remove $mode"
    if [ "$mode" = eks ]; then
        tf "$root/k8s" destroy -input=false -auto-approve || tf "$root/k8s" destroy -input=false -auto-approve
    fi
    local preload=false
    [ "$PRELOAD" = 1 ] && preload=true
    bucket=$(bucket_of "$root")
    if [ -n "$bucket" ]; then
        aws s3 rm "s3://$bucket" --recursive --only-show-errors --endpoint-url "$S3_ENDPOINT"
    fi
    tf "$root" destroy -input=false -auto-approve -var-file="$TFVARS" -var "name=$name" -var "preload_samples=$preload" ||
        tf "$root" destroy -input=false -auto-approve -var-file="$TFVARS" -var "name=$name" -var "preload_samples=$preload"
}

rc=0
for mode in "$@"; do
    tname="TestSparkDemo_$mode"
    echo "=== RUN   $tname"
    start=$SECONDS
    test_mode "$mode"
    result=$?
    if [ "${KEEP:-0}" != 1 ]; then
        remove_mode "$mode" || { log "remove failed; resources remain"; result=1; }
    fi
    if [ $result -eq 0 ]; then
        printf -- '--- PASS: %s (%d.00s)\n' "$tname" "$((SECONDS - start))"
    else
        printf -- '--- FAIL: %s (%d.00s)\n' "$tname" "$((SECONDS - start))"
        rc=1
    fi
done
if [ $rc -eq 0 ]; then
    echo "PASS"
    printf 'ok  \tspark-demo\t%d.000s\n' "$SECONDS"
else
    echo "FAIL"
    printf 'FAIL\tspark-demo\t%d.000s\n' "$SECONDS"
fi
exit $rc
