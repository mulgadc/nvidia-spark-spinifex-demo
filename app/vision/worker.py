"""Vision worker: detect objects in new captures on the GPU, ask the LLM to
describe the scene, and store the result in PostgreSQL.

Configuration comes from /etc/spark-demo/env (see cloud-init/vision.yaml).
"""

import hashlib
import io
import json
import logging
import os
import time
import urllib.request

import boto3
import psycopg
import torch
from PIL import Image, ImageOps
from ultralytics import YOLO

log = logging.getLogger("vision")

# Detections at or below this confidence are dropped: they are mostly wrong.
MIN_SCORE = 0.40

SCHEMA = """
CREATE TABLE IF NOT EXISTS results (
    id           bigserial PRIMARY KEY,
    s3_key       text UNIQUE NOT NULL,
    taken_at     timestamptz NOT NULL,
    labels       jsonb NOT NULL,
    scene        text NOT NULL,
    description  text NOT NULL,
    actions      text NOT NULL,
    vision_model text NOT NULL,
    llm_model    text NOT NULL,
    vision_ms    integer NOT NULL,
    llm_ms       integer NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS results_taken_at ON results (taken_at DESC);
ALTER TABLE results ADD COLUMN IF NOT EXISTS sha256 text;
CREATE INDEX IF NOT EXISTS results_sha256 ON results (sha256);
"""

PROMPT = """You are looking at a camera image through an object detector.
The detector found: {objects}.
Use these counts exactly when you mention them.
Reply with JSON only, with three string fields:
"scene": a short name for the kind of place,
"description": one or two sentences that describe what is probably happening,
"actions": one or two short, practical suggestions for an operator watching this camera.
"""


def env(name):
    value = os.environ.get(name)
    if not value:
        raise SystemExit(f"{name} is not set")
    return value


def connect_db():
    return psycopg.connect(
        host=env("DB_HOST"), dbname=env("DB_NAME"), user=env("DB_USER"),
        password=env("DB_PASSWORD"), sslmode="verify-full",
        sslrootcert=env("CA_BUNDLE"), connect_timeout=10, autocommit=True,
    )


def taken_at_from_key(key):
    # captures/<YYYY-MM-DD>/<HHMMSS>-<random>-<name>
    parts = key.split("/")
    try:
        day, rest = parts[1], parts[2]
        hms = rest.split("-", 1)[0]
        return f"{day}T{hms[0:2]}:{hms[2:4]}:{hms[4:6]}Z"
    except (IndexError, ValueError):
        return None


def counted(name, n):
    # "29 cars" is read correctly by a small model more often than "car: 29".
    if n == 1 or name in ("sheep", "skis", "scissors"):
        return f"{n} {name}"
    return f"{n} {name}es" if name.endswith(("s", "sh", "ch")) else f"{n} {name}s"


def describe(labels, llm_url, llm_model):
    counts = {}
    for item in labels:
        counts[item["label"]] = counts.get(item["label"], 0) + 1
    objects = ", ".join(counted(k, v) for k, v in sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))) or "nothing"
    body = {
        "model": llm_model,
        "messages": [{"role": "user", "content": PROMPT.format(objects=objects)}],
        "temperature": 0.3,
        "max_tokens": 300,
        "response_format": {"type": "json_object"},
        "reasoning_effort": "none",
    }
    req = urllib.request.Request(
        f"{llm_url}/v1/chat/completions", data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=120) as resp:
        reply = json.load(resp)
    text = reply["choices"][0]["message"]["content"]
    model = reply.get("model", "llm")
    try:
        out = json.loads(text[text.index("{"): text.rindex("}") + 1])
    except ValueError:
        out = {"scene": "unknown", "description": text.strip(), "actions": ""}
    return {k: str(out.get(k, "")) for k in ("scene", "description", "actions")}, model


def warm_up(model, device, llm_url, llm_model):
    # The first call of each model compiles CUDA kernels for the GB10 (YOLO about
    # 6 s, a full LLM prompt about 25 s). Do it now, not on the first capture.
    model.predict(Image.new("RGB", (640, 480)), device=device, verbose=False)
    sample = [{"label": name, "score": 0.9, "box": [0, 0, 1, 1]} for name in ("person", "person", "car", "bicycle")]
    deadline = time.monotonic() + 900
    while True:
        t0 = time.monotonic()
        try:
            describe(sample, llm_url, llm_model)
        except (OSError, ValueError, KeyError) as err:
            if time.monotonic() > deadline:
                log.warning("LLM warm-up failed, the first capture will be slow: %s", err)
                return
            time.sleep(10)
            continue
        log.info("models warm: LLM answered in %d ms", int((time.monotonic() - t0) * 1000))
        return


def backfill_sha256(db, s3, bucket):
    # Rows stored before the sha256 column existed. The archive uses the hash
    # to show the same image only once.
    for rid, key in db.execute("SELECT id, s3_key FROM results WHERE sha256 IS NULL").fetchall():
        try:
            data = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
        except s3.exceptions.NoSuchKey:
            continue
        db.execute("UPDATE results SET sha256 = %s WHERE id = %s", (hashlib.sha256(data).hexdigest(), rid))


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    bucket, prefix = env("BUCKET"), "captures/"
    llm_url, llm_model = env("LLM_URL"), env("LLM_MODEL")
    s3 = boto3.client("s3", endpoint_url=env("S3_ENDPOINT"), verify=env("CA_BUNDLE"),
                      region_name=os.environ.get("AWS_REGION", "ap-southeast-2"))

    if not torch.cuda.is_available():
        raise SystemExit("CUDA is not available: the vision worker runs on the GPU only")
    device = "cuda:0"
    gpu = torch.cuda.get_device_name(0)
    weights = env("YOLO_MODEL")
    model = YOLO(weights)
    model.to(device)
    log.info("model %s loaded on %s (%s), torch %s, CUDA %s",
             weights, device, gpu, torch.__version__, torch.version.cuda)

    warm_up(model, device, llm_url, llm_model)

    db = connect_db()
    db.execute(SCHEMA)
    backfill_sha256(db, s3, bucket)

    # Keys that do not decode. They are skipped until the worker restarts, so
    # one bad capture does not stop the others.
    unreadable = set()
    while True:
        try:
            done = {row[0] for row in db.execute("SELECT s3_key FROM results")}
            pages = s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix)
            todo = [o["Key"] for p in pages for o in p.get("Contents", [])
                    if o["Key"] not in done and o["Key"] not in unreadable]
            for key in sorted(todo):
                data = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
                try:
                    image = Image.open(io.BytesIO(data))
                    image.load()
                    # Turn the pixels the way the browser shows them, so the boxes match.
                    image = ImageOps.exif_transpose(image).convert("RGB")
                except (OSError, ValueError, Image.DecompressionBombError) as err:
                    log.warning("skip %s: not a readable image: %s", key, err)
                    unreadable.add(key)
                    continue

                t0 = time.monotonic()
                result = model.predict(image, device=device, verbose=False)[0]
                vision_ms = int((time.monotonic() - t0) * 1000)
                # Box corners scaled to 0..1, so the web page can draw them at any size.
                labels = [
                    {"label": result.names[int(c)], "score": round(float(s), 3),
                     "box": [round(float(v), 4) for v in b]}
                    for c, s, b in zip(result.boxes.cls.tolist(), result.boxes.conf.tolist(),
                                       result.boxes.xyxyn.tolist())
                    if s > MIN_SCORE
                ]
                log.info("inference %s on %s (%s): %d objects in %d ms, GPU memory %d MiB",
                         key, result.boxes.data.device, gpu, len(labels), vision_ms,
                         torch.cuda.memory_allocated(0) // 2**20)

                t0 = time.monotonic()
                text, used_model = describe(labels, llm_url, llm_model)
                llm_ms = int((time.monotonic() - t0) * 1000)

                db.execute(
                    """INSERT INTO results (s3_key, taken_at, labels, scene, description, actions,
                                            vision_model, llm_model, vision_ms, llm_ms, sha256)
                       VALUES (%s, coalesce(%s::timestamptz, now()), %s, %s, %s, %s, %s, %s, %s, %s, %s)
                       ON CONFLICT (s3_key) DO NOTHING""",
                    (key, taken_at_from_key(key), json.dumps(labels), text["scene"],
                     text["description"], text["actions"], weights, used_model, vision_ms, llm_ms,
                     hashlib.sha256(data).hexdigest()),
                )
                log.info("stored %s: scene=%r, LLM %d ms", key, text["scene"], llm_ms)
        except Exception:
            log.exception("loop failed; retrying")
            try:
                db.close()
            except Exception:
                pass
            time.sleep(5)
            db = connect_db()
        time.sleep(float(os.environ.get("POLL_SECONDS", "3")))


if __name__ == "__main__":
    main()
