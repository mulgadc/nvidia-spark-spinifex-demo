"""Web app: the latest results, a detail page, a searchable archive, an upload
page and an architecture page.

Images are read from S3 with the instance profile and streamed to the browser,
so the browser never connects to the S3 endpoint. An upload is stored in
captures/ like a camera image, and the vision worker processes it.
"""

import colorsys
import html
import io
import json
import os
import secrets
import urllib.request
import zlib
from datetime import datetime, timezone
from urllib.parse import quote

import boto3
import psycopg
from flask import Flask, Response, abort, jsonify, redirect, request
from PIL import Image
from werkzeug.utils import secure_filename

MAX_UPLOAD_BYTES = 10 * 1024 * 1024
MAX_UPLOAD_PIXELS = 40_000_000
GUIDE_URL = "https://docs.mulgadc.com/hardware/nvidia/spark/"
# Detections at or below this confidence are not shown: they are mostly wrong.
MIN_SCORE = 0.40
CHAT_TURNS = 12          # messages of history sent to the LLM
CHAT_MAX_CHARS = 1000    # length of one question

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = MAX_UPLOAD_BYTES

BUCKET = os.environ["BUCKET"]
S3 = boto3.client("s3", endpoint_url=os.environ["S3_ENDPOINT"], verify=os.environ["CA_BUNDLE"],
                  region_name=os.environ.get("AWS_REGION", "ap-southeast-2"))

STYLE = """
body{font-family:system-ui,sans-serif;margin:0;background:#0f1115;color:#e6e6e6}
a{color:#9fd356}
header{background:#76b900;color:#111;padding:12px 24px;display:flex;gap:24px;align-items:center;flex-wrap:wrap}
header a{color:#111;font-weight:600;text-decoration:none}
main{padding:24px;max-width:1200px;margin:auto}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:16px}
.card{background:#1a1d24;border-radius:8px;overflow:hidden}
.thumb{height:170px;overflow:hidden;display:flex;justify-content:center;background:#000}
.thumb .photo{height:100%;max-width:none}
.thumb .photo img{height:100%;width:auto;max-width:none;border-radius:0}
.thumb .box{border-width:3px}
.card div{padding:10px 12px;font-size:14px}
.card strong a{color:inherit;text-decoration:none}
.muted{color:#9aa0a6;font-size:13px}
.tag{display:inline-block;background:#2a2f3a;border-radius:4px;padding:2px 6px;margin:2px;font-size:12px;color:#e6e6e6;text-decoration:none}
.tag:hover{background:#3a4150}
table{border-collapse:collapse;width:100%}td,th{padding:6px 8px;border-bottom:1px solid #2a2f3a;text-align:left}
input,button{padding:6px 8px;border-radius:4px;border:1px solid #444;background:#1a1d24;color:#e6e6e6}
button{background:#76b900;color:#111;font-weight:600;border:0;cursor:pointer}
.photo{position:relative;display:inline-block;max-width:100%}
.photo img{display:block;max-width:100%;border-radius:8px}
.box{position:absolute;border:2px solid;box-sizing:border-box;border-radius:2px}
.box span{position:absolute;left:-2px;top:-20px;font-size:12px;line-height:18px;padding:0 4px;color:#111;white-space:nowrap;font-weight:600}
.error{background:#3a1d1d;border:1px solid #a33;border-radius:6px;padding:10px}
.chat{margin-top:28px;max-width:820px;background:#1a1d24;border-radius:10px;padding:16px}
.chat h3{margin:0 0 4px}
.msgs{display:flex;flex-direction:column;gap:10px;max-height:420px;overflow-y:auto;padding:12px 2px}
.msg{max-width:80%;padding:9px 13px;border-radius:14px;line-height:1.45;white-space:pre-wrap;font-size:15px}
.msg.user{align-self:flex-end;background:#76b900;color:#111;border-bottom-right-radius:4px}
.msg.bot{align-self:flex-start;background:#2a2f3a;border-bottom-left-radius:4px}
.msg.wait{color:#9aa0a6;font-style:italic}
.msg.err{background:#3a1d1d}
.chips{display:flex;flex-wrap:wrap;gap:6px;margin:4px 0 10px}
.chips button{background:#2a2f3a;color:#e6e6e6;font-weight:400;border-radius:14px;padding:5px 11px}
.chips button:hover{background:#3a4150}
.ask{display:flex;gap:8px}.ask input{flex:1;padding:10px 12px;font-size:15px;border-radius:8px}
.ask button{border-radius:8px;padding:0 18px}
.ask button:disabled{opacity:.5;cursor:default}
.arch img{width:100%;background:#fff;border-radius:8px;padding:8px;box-sizing:border-box}
"""


def db():
    return psycopg.connect(
        host=os.environ["DB_HOST"], dbname=os.environ["DB_NAME"], user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"], sslmode="verify-full",
        sslrootcert=os.environ["CA_BUNDLE"], connect_timeout=10,
    )


def page(title, body, refresh=None):
    meta = f'<meta http-equiv="refresh" content="{refresh}">' if refresh else ""
    return f"""<!doctype html><html><head><meta charset="utf-8">{meta}
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)} · Spark demo</title><style>{STYLE}</style></head><body>
<header><strong>Spinifex on NVIDIA DGX Spark</strong><a href="/">Latest</a><a href="/upload">Upload</a>
<a href="/archive">Archive</a><a href="/architecture">Architecture</a></header>
<main><h2>{html.escape(title)}</h2>{body}</main></body></html>"""


def colour(label):
    hue = (zlib.crc32(label.encode()) % 360) / 360
    r, g, b = colorsys.hls_to_rgb(hue, 0.6, 0.85)
    return f"#{int(r * 255):02x}{int(g * 255):02x}{int(b * 255):02x}"


def label_link(label, text=None):
    return (f'<a class="tag" href="/archive?label={quote(label)}" style="border-left:4px solid {colour(label)}">'
            f'{html.escape(text or label)}</a>')


def visible(labels):
    return [x for x in labels if x["score"] > MIN_SCORE]


def tags(labels):
    counts = {}
    for item in labels:
        counts[item["label"]] = counts.get(item["label"], 0) + 1
    return "".join(label_link(k, f"{k} ×{v}") for k, v in sorted(counts.items()))


def pct(score):
    return f"{score * 100:.1f}%"


def cards(rows, label=None):
    """A card for each row. With a label, the card draws the boxes of that label only."""
    if not rows:
        return '<p class="muted">No results yet. Run the feeder or upload an image.</p>'
    out = []
    for row in rows:
        rid, taken, labels, scene = row[:4]
        labels = visible(labels)
        seen = row[4] if len(row) > 4 else 1
        drawn = boxes([x for x in labels if x["label"] == label], captions=False) if label else ""
        again = f' · <span class="muted">uploaded {seen} times</span>' if seen > 1 else ""
        out.append(f'<div class="card"><a class="thumb" href="/r/{rid}"><span class="photo">'
                   f'<img src="/img/{rid}" loading="lazy" alt="">{drawn}</span></a>'
                   f'<div><strong><a href="/r/{rid}">{html.escape(scene)}</a></strong>{again}<br>'
                   f'<span class="muted">{taken:%Y-%m-%d %H:%M:%S} UTC</span><br>{tags(labels)}</div></div>')
    return '<div class="grid">' + "".join(out) + "</div>"


@app.errorhandler(psycopg.errors.UndefinedTable)
def no_table(_err):
    # The vision worker creates the table when it starts.
    return page("Latest", '<p class="muted">The vision worker is not ready yet. This page refreshes every 30 s.</p>',
                refresh=30), 503


@app.errorhandler(413)
def too_large(_err):
    return upload_form(f"The file is larger than {MAX_UPLOAD_BYTES // 2**20} MB."), 413


@app.get("/")
def latest():
    with db() as conn:
        rows = conn.execute("SELECT id, taken_at, labels, scene FROM results ORDER BY taken_at DESC, id DESC LIMIT 48").fetchall()
        total = conn.execute("SELECT count(*) FROM results").fetchone()[0]
    return page("Latest", f'<p class="muted">{total} images processed. This page refreshes every 30 s.</p>' + cards(rows),
                refresh=30)


@app.get("/archive")
def archive():
    day = request.args.get("date", "").strip()
    label = request.args.get("label", "").strip()
    where, args = "true", []
    if day:
        where += " AND taken_at::date = %s"
        args.append(day)
    if label:
        where += (" AND jsonb_path_exists(labels, '$[*] ? (@.label == $l && @.score > $m)',"
                  " jsonb_build_object('l', %s::text, 'm', %s::float8))")
        args += [label, MIN_SCORE]
    # The same image uploaded again shows once: the latest result, and how many times it came in.
    sql = f"""SELECT id, taken_at, labels, scene, seen FROM (
                SELECT DISTINCT ON (coalesce(sha256, s3_key)) id, taken_at, labels, scene,
                       count(*) OVER (PARTITION BY coalesce(sha256, s3_key)) AS seen
                FROM results WHERE {where}
                ORDER BY coalesce(sha256, s3_key), taken_at DESC, id DESC) AS latest
              ORDER BY taken_at DESC, id DESC LIMIT 200"""
    with db() as conn:
        try:
            rows = conn.execute(sql, args).fetchall()
        except psycopg.errors.UndefinedColumn:
            # An older table, before the worker adds sha256 at start: list every result.
            conn.rollback()
            rows = conn.execute(f"SELECT id, taken_at, labels, scene, 1 FROM results WHERE {where} "
                                "ORDER BY taken_at DESC, id DESC LIMIT 200", args).fetchall()
    title = f"Images with {label}" if label else "Archive"
    found = (f"{len(rows)} images; the boxes show each {html.escape(label)}" if label else f"{len(rows)} images")
    form = (f'<form><input type="date" name="date" value="{html.escape(day)}"> '
            f'<input name="label" placeholder="label, for example person" value="{html.escape(label)}"> '
            f'<button>Search</button></form><p class="muted">{found} (up to 200, most recent first; '
            f'an image uploaded more than once shows once)</p>')
    return page(title, form + cards(rows, label or None))


def boxes(labels, captions=True):
    out = []
    for item in labels:
        box = item.get("box")
        if not box:
            continue
        x1, y1, x2, y2 = (v * 100 for v in box)
        c = colour(item["label"])
        caption = f'<span style="background:{c}">{html.escape(item["label"])} {pct(item["score"])}</span>' if captions else ""
        out.append(f'<div class="box" style="left:{x1:.2f}%;top:{y1:.2f}%;width:{x2 - x1:.2f}%;height:{y2 - y1:.2f}%;'
                   f'border-color:{c}" title="{html.escape(item["label"])} {pct(item["score"])}">{caption}</div>')
    return "".join(out)


@app.get("/r/<int:rid>")
def detail(rid):
    with db() as conn:
        row = conn.execute("""SELECT s3_key, taken_at, labels, scene, description, actions,
                              vision_model, llm_model, vision_ms, llm_ms FROM results WHERE id = %s""", (rid,)).fetchone()
    if not row:
        abort(404)
    key, taken, labels, scene, desc, actions, vm, lm, vms, lms = row
    labels = visible(labels)
    rows = "".join(f"<tr><td>{label_link(x['label'])}</td><td>{pct(x['score'])}</td></tr>"
                   for x in sorted(labels, key=lambda x: -x["score"]))
    body = (f'<div class="photo"><img src="/img/{rid}" alt="">{boxes(labels)}</div>'
            f'<p><strong>{html.escape(scene)}</strong> · <span class="muted">{taken:%Y-%m-%d %H:%M:%S} UTC · {html.escape(key)}</span></p>'
            f'<p>{html.escape(desc)}</p><p><strong>Suggested actions:</strong> {html.escape(actions)}</p>'
            f'<table><tr><th>Object (all images with it)</th><th>Confidence</th></tr>{rows}</table>'
            f'<p class="muted">Vision: {html.escape(vm)}, {vms} ms on the GPU. LLM: {html.escape(lm)}, {lms} ms.</p>'
            f'<p><a href="/img/{rid}?download=1">Download the original</a></p>' + chat_box(rid))
    return page(f"Result {rid}", body)


CHAT_JS = """
const msgs = document.getElementById('msgs'), form = document.getElementById('ask'),
      q = document.getElementById('q'), send = form.querySelector('button'), history = [];
function add(cls, text) {
  const d = document.createElement('div'); d.className = 'msg ' + cls; d.textContent = text;
  msgs.appendChild(d); msgs.scrollTop = msgs.scrollHeight; return d;
}
async function ask(text) {
  text = text.trim(); if (!text || send.disabled) return;
  history.push({role: 'user', content: text}); add('user', text);
  q.value = ''; send.disabled = true;
  const wait = add('bot wait', 'Thinking on the GB10 GPU...');
  try {
    const r = await fetch(form.dataset.url, {method: 'POST', headers: {'Content-Type': 'application/json'},
                                             body: JSON.stringify({messages: history})});
    const j = await r.json(); wait.remove();
    if (!r.ok) throw new Error(j.error || r.statusText);
    history.push({role: 'assistant', content: j.reply}); add('bot', j.reply);
  } catch (e) { wait.remove(); history.pop(); add('bot err', 'No answer: ' + e.message); }
  send.disabled = false; q.focus();
}
form.addEventListener('submit', e => { e.preventDefault(); ask(q.value); });
document.querySelectorAll('.chips button').forEach(b => b.addEventListener('click', () => ask(b.textContent)));
"""

CHAT_STARTERS = ("What should I check first?", "Is anyone at risk?", "Describe the scene in one line.",
                 "What is probably happening next?")


def chat_box(rid):
    chips = "".join(f'<button type="button">{html.escape(t)}</button>' for t in CHAT_STARTERS)
    return f"""<section class="chat"><h3>Ask about this scene</h3>
<p class="muted">The LLM on the GB10 answers from the analysis above: the objects, their positions and the description. It does not see the image.</p>
<div class="msgs" id="msgs"></div><div class="chips">{chips}</div>
<form class="ask" id="ask" data-url="/r/{rid}/chat"><input id="q" maxlength="{CHAT_MAX_CHARS}" autocomplete="off"
placeholder="Ask a question about this image"><button>Send</button></form></section><script>{CHAT_JS}</script>"""


def where_in_image(box):
    x1, y1, x2, y2 = box
    cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
    h = "left" if cx < 1 / 3 else "right" if cx > 2 / 3 else "centre"
    v = "top" if cy < 1 / 3 else "bottom" if cy > 2 / 3 else "middle"
    return f"{v} {h}, {round((x2 - x1) * (y2 - y1) * 100)}% of the image"


def chat_prompt(key, scene, desc, actions, labels):
    objects = "\n".join(f"- {x['label']} {pct(x['score'])}" + (f", {where_in_image(x['box'])}" if x.get("box") else "")
                         for x in sorted(labels, key=lambda x: -x["score"])) or "- nothing"
    return f"""You help an operator who watches a camera. Answer questions about one image.
You cannot see the image. Use only this analysis from an object detector and a describer:
Image: {key}
Scene: {scene}
Description: {desc}
Suggested actions: {actions}
Objects found (label, confidence, position):
{objects}
The detector can miss objects or name them wrongly. When the analysis cannot answer, say so.
Answer in plain text, no Markdown, in at most four short sentences."""


@app.post("/r/<int:rid>/chat")
def chat(rid):
    body = request.get_json(silent=True)
    msgs = body.get("messages") if isinstance(body, dict) else None
    if (not isinstance(msgs, list) or not msgs
            or any(not isinstance(m, dict) or m.get("role") not in ("user", "assistant")
                   or not isinstance(m.get("content"), str) or len(m["content"]) > CHAT_MAX_CHARS * 2 for m in msgs)
            or msgs[-1]["role"] != "user" or not msgs[-1]["content"].strip()):
        return jsonify(error="Send a question."), 400
    with db() as conn:
        row = conn.execute("SELECT s3_key, scene, description, actions, labels FROM results WHERE id = %s",
                           (rid,)).fetchone()
    if not row:
        return jsonify(error="No such result."), 404
    key, scene, desc, actions, labels = row
    req_body = {
        "model": os.environ["LLM_MODEL"],
        "messages": [{"role": "system", "content": chat_prompt(key, scene, desc, actions, visible(labels))}]
                    + [{"role": m["role"], "content": m["content"]} for m in msgs[-CHAT_TURNS:]],
        "temperature": 0.4,
        "max_tokens": 300,
        "reasoning_effort": "none",
    }
    req = urllib.request.Request(f'{os.environ["LLM_URL"]}/v1/chat/completions', data=json.dumps(req_body).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=100) as resp:
            reply = (json.load(resp)["choices"][0]["message"]["content"] or "").strip()
        if not reply:
            raise ValueError("empty reply")
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError) as err:
        app.logger.warning("chat for result %s failed: %s", rid, err)
        return jsonify(error="The LLM did not answer. Try again."), 502
    return jsonify(reply=reply)


@app.get("/img/<int:rid>")
def image(rid):
    with db() as conn:
        row = conn.execute("SELECT s3_key FROM results WHERE id = %s", (rid,)).fetchone()
    if not row:
        abort(404)
    obj = S3.get_object(Bucket=BUCKET, Key=row[0])
    headers = {"Cache-Control": "max-age=86400"}
    if request.args.get("download"):
        headers["Content-Disposition"] = f'attachment; filename="{row[0].rsplit("/", 1)[-1]}"'
    return Response(obj["Body"].iter_chunks(65536), mimetype=obj.get("ContentType") or "image/jpeg", headers=headers)


def upload_form(error=""):
    err = f'<p class="error">{html.escape(error)}</p>' if error else ""
    return page("Upload an image", err + f"""
<p>The image goes to the S3 bucket under <code>captures/</code>, the same as a camera image.
The vision worker finds it, runs YOLO on the GB10 GPU, asks the LLM to describe the scene, and stores the result.</p>
<form method="post" enctype="multipart/form-data">
<input type="file" name="image" accept=".jpg,.jpeg,.png,image/jpeg,image/png" required> <button>Analyse</button></form>
<p class="muted">JPEG or PNG, at most {MAX_UPLOAD_BYTES // 2**20} MB and {MAX_UPLOAD_PIXELS // 1_000_000} megapixels.
There is no login: this is a demo. Uploads stay in the bucket until the demo is removed.</p>""")


@app.get("/upload")
def upload_page():
    return upload_form()


@app.post("/upload")
def upload():
    f = request.files.get("image")
    if not f or not f.filename:
        return upload_form("Choose an image."), 400
    data = f.read()
    # The file type comes from the magic bytes, not the name: .jpg, .jpeg and .JPG are all the same.
    if data.startswith(b"\xff\xd8\xff"):
        ext, ctype, pil_formats = ".jpg", "image/jpeg", ("JPEG", "MPO")
    elif data.startswith(b"\x89PNG\r\n\x1a\n"):
        ext, ctype, pil_formats = ".png", "image/png", ("PNG",)
    else:
        return upload_form("Only JPEG and PNG images are accepted."), 400
    try:
        # A phone JPEG with a second picture in it (an MPF segment, for example an HDR gain map) opens as MPO.
        img = Image.open(io.BytesIO(data), formats=pil_formats)
        if img.width * img.height > MAX_UPLOAD_PIXELS:
            return upload_form(f"The image is larger than {MAX_UPLOAD_PIXELS // 1_000_000} megapixels."), 400
        img.load()  # decode all of it: a truncated or damaged file fails here
    except (OSError, ValueError, Image.DecompressionBombError):
        return upload_form("The file is not a complete JPEG or PNG image."), 400

    name = secure_filename(f.filename).rsplit(".", 1)[0][:60] or "upload"
    now = datetime.now(timezone.utc)
    key = f"captures/{now:%Y-%m-%d}/{now:%H%M%S}-{secrets.token_hex(4)}-{name}{ext}"
    S3.put_object(Bucket=BUCKET, Key=key, Body=data, ContentType=ctype)
    return redirect(f"/wait?key={quote(key)}", code=303)


@app.get("/wait")
def wait():
    key = request.args.get("key", "")
    if not key.startswith("captures/"):
        abort(404)
    with db() as conn:
        row = conn.execute("SELECT id FROM results WHERE s3_key = %s", (key,)).fetchone()
    if row:
        return redirect(f"/r/{row[0]}")
    return page("Analysing", f'<p>The vision worker is processing <code>{html.escape(key)}</code> on the GB10 GPU.</p>'
                '<p class="muted">This page refreshes every 2 s and opens the result when it is ready.</p>', refresh=2)


@app.get("/architecture")
def architecture():
    body = f"""<div class="arch"><img src="/architecture.svg" alt="Architecture of the demo"></div>
<p>Everything on this page runs on <strong>one NVIDIA DGX Spark</strong> (GB10) that runs
<strong>Spinifex</strong>, through the AWS APIs, deployed with OpenTofu and the AWS provider.</p>
<ul>
<li><strong>The images live in S3.</strong> A camera, the feeder script or the Upload page puts each image in the
bucket under <code>captures/</code>. The vision worker ingests new images from there; the web app reads them from
there. Nothing else holds a copy.</li>
<li><strong>Two <code>gb10</code> instances share the GPU.</strong> <code>gb10.small</code> runs YOLO (PyTorch with CUDA)
to find the objects; <code>gb10.large</code> runs Ollama with a 4-bit NVIDIA Nemotron model to describe the scene and
suggest actions. A <code>gb10</code> instance is a system container with the host GPU, its own VPC network interface
and an EBS root volume.</li>
<li><strong>The results are in RDS PostgreSQL</strong> (<code>db.t4g.micro</code>): labels, boxes, scene, description,
actions and timings, one row for each image.</li>
<li><strong>This web app</strong> is a <code>t4g.small</code> in the public subnet. The GPU instances and the database
are in the private subnet and reach the internet through a NAT gateway, for packages and model weights.</li>
</ul>
<p>More: the <a href="{GUIDE_URL}">NVIDIA Spark guide</a> on docs.mulgadc.com.</p>"""
    return page("Architecture", body)


@app.get("/architecture.svg")
def architecture_svg():
    obj = S3.get_object(Bucket=BUCKET, Key="site/architecture.svg")
    return Response(obj["Body"].read(), mimetype="image/svg+xml", headers={"Cache-Control": "max-age=3600"})
