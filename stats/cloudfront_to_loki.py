#!/usr/bin/env python3
"""Ship CloudFront access logs (standard logging v2, JSON) to Loki as site traffic.

Runs on the operator host from a systemd timer. Each run:
  1. mirrors the log bucket's cloudfront/ prefix to RAW_DIR with `aws s3 sync`,
     as the read-only reader role (AWS_PROFILE);
  2. reads every .gz file it has not shipped yet, one JSON object per line;
  3. pushes one Loki line per request to the stream {job="site-traffic", site, agent}.

What a Loki line holds: host, path, status, method, kind (page, asset, redirect,
error), agent (human or bot), the bot's name, country, referrer host, CloudFront
result type, bytes and time to first byte; a browser page view also gets "rendered":
whether the same client (User-Agent and country) fetched a stylesheet, script or font
within 30 minutes before or 1 minute after it. Scripts with a browser User-Agent fetch
HTML only, so "rendered" is what separates readers from them. The logs carry no IP address (the
distribution does not record one), and this job keeps no User-Agent string and
no full referrer URL either: only the class, the bot name and the referrer host.

Idempotent: a file is marked shipped only after Loki accepted all of its lines,
and Loki drops exact duplicates, so a failed run is repeated safely by the next.
Standard library only; needs the AWS CLI on PATH.
"""
import bisect
import datetime
import gzip
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request

LOG_BUCKET = os.environ["LOG_BUCKET"]
LOG_PREFIX = os.environ.get("LOG_PREFIX", "cloudfront")
LOKI_URL = os.environ.get("LOKI_URL", "http://localhost:3100")
STATE_DIR = pathlib.Path(os.environ.get("STATE_DIR", "~/.local/state/site-traffic")).expanduser()
RAW_DIR = STATE_DIR / "raw"
STATE_FILE = STATE_DIR / "shipped.json"
MIRRORED = STATE_DIR / "mirrored"  # its time is the start of the last sync that worked; site_visits.py judges up to there
# Hashed (site, User-Agent, country) -> stylesheet/script/font fetch times of the last RENDER_BEFORE seconds,
# carried between runs so a page served while the browser still caches the stylesheet counts as rendered.
RENDER_FILE = STATE_DIR / "renderers.json"
RENDER_BEFORE = 1800  # the stylesheet is cached for 10 minutes; a reader may read longer than that
RENDER_AFTER = 60
RENDER_ASSETS = (".css", ".js", ".woff2", ".woff")
KEEP_RAW_DAYS = int(os.environ.get("KEEP_RAW_DAYS", "32"))  # S3 keeps 30 days; older local copies go
MAX_AGE = 6 * 86400  # Loki rejects samples older than 7 days
# Days of log folders the S3 sync fetches: MAX_AGE plus a margin for late log delivery. Older files could not
# ship anyway; fetching them again after KEEP_RAW_DAYS removed the local copy made a delete/download loop.
SYNC_DAYS = 8
BATCH = 2000

NAMED_BOTS = [
    # AI crawlers and assistants first: the AIEO question is which of them read the site.
    "GPTBot", "OAI-SearchBot", "ChatGPT-User", "ClaudeBot", "Claude-User", "Claude-SearchBot",
    "anthropic-ai", "PerplexityBot", "Perplexity-User", "Google-Extended", "Applebot-Extended",
    "Bytespider", "CCBot", "Amazonbot", "meta-externalagent", "meta-externalfetcher",
    "MistralAI-User", "cohere-ai", "DuckAssistBot", "YouBot", "Diffbot",
    "meta-webindexer", "AzureAI-SearchBot", "ExaSearchBot", "KeenableBot", "ShapBot",
    # Search engines and link previews.
    "Googlebot", "GoogleOther", "Google-InspectionTool", "bingbot", "Applebot", "DuckDuckBot", "YandexBot", "Baiduspider", "SeznamBot",
    "facebookexternalhit", "LinkedInBot", "Twitterbot", "Slackbot", "Discordbot", "TelegramBot",
    "WhatsApp", "redditbot", "Mastodon",
    # SEO tools.
    "AhrefsBot", "SemrushBot", "MJ12bot", "DotBot",
]
# Our own clients, as (name, User-Agent token): the parity check, the /map/ graph crawler in the
# machinebehavior.io deploy, the home server's deploy exporter, the site owner's name-count audit, the
# house portal and the CTO powersuit's reference pack builder. Named so dashboards can leave them
# out; unnamed, the crawler counted as "other" and the exporter (no bot word in its User-Agent) as human.
OWN_AGENTS = [
    ("site-infra-parity", "site-infra-parity"),
    ("site-map-crawler", "site-map crawler"),
    ("deploy-exporter", "deploy-exporter"),
    ("name-count", "name-count/"),
    ("house-portal", "house-portal/"),
    ("vault-reference-pack", "vault-reference-pack/"),
]
NAMED = [(name, name.lower()) for name in NAMED_BOTS] + OWN_AGENTS
GENERIC_BOT = re.compile(
    r"bot\b|bot/|crawl|spider|slurp|scan|monitor|preview|headless|lighthouse|uptime|"
    r"python|curl/|wget/|httpx|go-http|java/|okhttp|axios|node-fetch|libwww|feed|archiver",
    re.I,
)


def classify_agent(user_agent):
    ua = urllib.parse.unquote(user_agent or "")
    if ua in ("", "-"):
        return "bot", "no-user-agent"
    low = ua.lower()
    for name, token in NAMED:
        if token in low:
            return "bot", name
    if GENERIC_BOT.search(ua):
        return "bot", "other"
    return "human", ""


def referrer_host(referrer, site_hosts):
    if referrer in ("", "-"):
        return "direct"
    host = (urllib.parse.urlsplit(urllib.parse.unquote(referrer)).hostname or "").lower()
    if not host:
        return "direct"
    if host in site_hosts:
        return "internal"
    return host[4:] if host.startswith("www.") else host


def kind_of(status, content_type):
    if 300 <= status < 400:
        return "redirect"
    if status >= 400:
        return "error"
    if (content_type or "").startswith("text/html"):
        return "page"
    return "asset"


def normalise_path(path):
    path = urllib.parse.unquote(path or "/")
    if path.endswith("/index.html"):
        path = path[: -len("index.html")]
    return path


def epoch_of(record):
    stamp = datetime.datetime.strptime(f'{record["date"]} {record["time"]}', "%Y-%m-%d %H:%M:%S")
    return stamp.replace(tzinfo=datetime.timezone.utc).timestamp()


def client_key(record, site):
    """A short hash of site, User-Agent and country: enough to match a page to its stylesheet, kept locally."""
    raw = f'{site}\n{record.get("cs(User-Agent)") or ""}\n{record.get("c-country") or ""}'
    return hashlib.sha256(raw.encode()).hexdigest()[:16]


def render_asset(record):
    """A browser fetching what it needs to draw a page: a stylesheet, script or font (2xx or 304)."""
    status = int(record.get("sc-status") or 0)
    path = (record.get("cs-uri-stem") or "").lower()
    return (200 <= status < 300 or status == 304) and path.endswith(RENDER_ASSETS)


def index_renderers(path, site, renderers):
    """Add a log file's stylesheet/script/font fetches by browser User-Agents to renderers."""
    with gzip.open(path, "rt", encoding="utf-8") as fh:
        for raw in fh:
            raw = raw.strip()
            if not raw:
                continue
            record = json.loads(raw)
            if render_asset(record) and classify_agent(record.get("cs(User-Agent)"))[0] == "human":
                bisect.insort(renderers.setdefault(client_key(record, site), []), epoch_of(record))


def rendered(record, site, epoch, renderers):
    times = renderers.get(client_key(record, site), [])
    i = bisect.bisect_left(times, epoch - RENDER_BEFORE)
    return i < len(times) and times[i] <= epoch + RENDER_AFTER


def to_line(record, site, renderers=None):
    host = (record.get("x-host-header") or site).lower()
    status = int(record.get("sc-status") or 0)
    agent, bot = classify_agent(record.get("cs(User-Agent)"))
    kind = kind_of(status, record.get("sc-content-type"))
    epoch = epoch_of(record)
    ttfb = record.get("time-to-first-byte")
    line = {
        "host": host,
        "path": normalise_path(record.get("cs-uri-stem")),
        "status": status,
        "method": record.get("cs-method"),
        "kind": kind,
        "agent": agent,
        "bot": bot,
        "country": record.get("c-country") if record.get("c-country") not in (None, "", "-") else "unknown",
        "referrer": referrer_host(record.get("cs(Referer)"), {site, "www." + site, "next." + site}),
        "edge": record.get("x-edge-result-type"),
        "bytes": int(record.get("sc-bytes") or 0),
        "ttfb_ms": round(float(ttfb) * 1000) if ttfb not in (None, "", "-") else None,
        "id": (record.get("x-edge-request-id") or "")[:12],
    }
    if agent == "human" and kind == "page" and renderers is not None:
        line["rendered"] = rendered(record, site, epoch, renderers)
    return epoch, agent, json.dumps(line, separators=(",", ":"))


def push(site, agent, values):
    body = json.dumps({"streams": [{"stream": {"job": "site-traffic", "site": site, "agent": agent}, "values": values}]})
    req = urllib.request.Request(f"{LOKI_URL}/loki/api/v1/push", data=body.encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        if resp.status not in (200, 204):
            raise RuntimeError(f"loki answered {resp.status}")


def ship_file(path, site, now, renderers=None):
    streams, too_old = {}, 0
    with gzip.open(path, "rt", encoding="utf-8") as fh:
        for raw in fh:
            raw = raw.strip()
            if not raw:
                continue
            epoch, agent, line = to_line(json.loads(raw), site, renderers)
            if now - epoch > MAX_AGE:
                too_old += 1
                continue
            streams.setdefault(agent, []).append([str(int(epoch * 1e9)), line])
    shipped = 0
    for agent, values in streams.items():
        values.sort()
        for i in range(0, len(values), BATCH):
            push(site, agent, values[i : i + BATCH])
        shipped += len(values)
    return shipped, too_old


def sync_command(now):
    """aws s3 sync of the last SYNC_DAYS UTC days only (keys are <site>/<yyyy>/<MM>/<dd>/<HH>/<file>.gz)."""
    today = datetime.datetime.fromtimestamp(now, datetime.timezone.utc).date()
    days = [today - datetime.timedelta(days=n) for n in range(SYNC_DAYS)]
    include = [arg for d in days for arg in ("--include", f"*/{d:%Y/%m/%d}/*")]
    return ["aws", "s3", "sync", f"s3://{LOG_BUCKET}/{LOG_PREFIX}/", str(RAW_DIR), "--only-show-errors",
            "--exclude", "*", *include]


def main():
    RAW_DIR.mkdir(parents=True, exist_ok=True)
    started = time.time()
    subprocess.run(sync_command(started), check=True)
    MIRRORED.touch()
    os.utime(MIRRORED, (started, started))
    state = json.loads(STATE_FILE.read_text()) if STATE_FILE.exists() else {}
    renderers = json.loads(RENDER_FILE.read_text()) if RENDER_FILE.exists() else {}
    now = time.time()
    files = lines = dropped = failed = 0
    # <site>/<yyyy>/<MM>/<dd>/<HH>/<file>.gz, not shipped yet
    new = [(p, str(p.relative_to(RAW_DIR))) for p in sorted(RAW_DIR.rglob("*.gz"))]
    new = [(p, rel, rel.split("/", 1)[0]) for p, rel in new if rel not in state]
    # First pass: every stylesheet/script/font fetch in this run, so a page counts as rendered
    # when its stylesheet lands in another log file of the same run.
    for path, rel, site in new:
        try:
            index_renderers(path, site, renderers)
        except Exception as exc:  # ship_file reports the same file below
            print(f"index failed {rel}: {exc}", file=sys.stderr)
    for path, rel, site in new:
        try:
            shipped, too_old = ship_file(path, site, now, renderers)
        except Exception as exc:  # leave it unmarked; the next run retries
            failed += 1
            print(f"failed {rel}: {exc}", file=sys.stderr)
            continue
        state[rel] = int(now)
        files, lines, dropped = files + 1, lines + shipped, dropped + too_old
    # Forget local copies that S3 has expired too, and their state entries.
    for path in RAW_DIR.rglob("*.gz"):
        if now - path.stat().st_mtime > KEEP_RAW_DAYS * 86400:
            path.unlink()
    state = {rel: t for rel, t in state.items() if (RAW_DIR / rel).exists()}
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, sort_keys=True))
    tmp.replace(STATE_FILE)
    # Keep only fetches recent enough to mark a page in the next runs (logs arrive minutes late).
    cutoff = now - RENDER_BEFORE - 3600
    renderers = {k: [t for t in v if t > cutoff] for k, v in renderers.items()}
    tmp = RENDER_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps({k: v for k, v in renderers.items() if v}, sort_keys=True))
    tmp.replace(RENDER_FILE)
    print(f"files {files}, lines {lines}, too old {dropped}, failed {failed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
