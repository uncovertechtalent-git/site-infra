#!/usr/bin/env python3
"""Sort browser page views into readers, possible readers, scanners and robots, and ship them to Loki.

Runs after cloudfront_to_loki.py, on the raw logs it mirrored. That job ships a request the moment it is delivered,
so it cannot know what the same client does next. This one waits until the logs have settled and looks at everything
the client (User-Agent and country; the logs carry no IP address) did up to WINDOW seconds before and after a page view:

  owner     the site owner's own browser, when OWNER_AGENT and OWNER_COUNTRY are set
  scanner   the client asked for PROBES or more things that do not exist (/.env, /.git/config, ...)
  robot     no web font was fetched, or pages came faster than a person clicks: a script or a headless browser
  reader    fonts were fetched, at a reader's pace, and the client opened several pages or came from an outside link
  possible  fonts were fetched, but one page without a referrer, or an outdated browser: could be either

Every browser that draws the page fetches the fonts, which are cached for 10 minutes; crawlers that load stylesheets
and scripts skip them. That one signal does most of the work, so a site that serves no fonts cannot be sorted and is
skipped. Headless browsers that load everything still pass. Two people with the same browser in the same country
within the window count as one client.

One Loki line per page view in {job="site-visits", site, visitor}: path, country, referrer host, whether it opened a
visit (nothing from the client in the WINDOW before), and why it got its class. No User-Agent, as in site-traffic.
The class of a page view depends on requests within WINDOW of it, so a repeated run writes the same lines and Loki
drops them. One exception: when the newest Chrome version changes in between, a page view near that edge can be written
twice, as reader and as possible. Standard library only.
"""
import bisect
import collections
import gzip
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

import cloudfront_to_loki as shipper

WINDOW = 1800         # seconds before and after a page view that count as the same client's visit
SETTLE = 1200         # wait for late log files before judging (7,121 files in December 2026: 14 minutes at most)
PROBES = 3            # missing things asked for in the window that make a client a scanner
MIN_PACE = 2.0        # median seconds between pages; below it nobody is reading
STALE_CHROME = 12     # Chrome versions behind the newest one in use
SPREAD = 3            # countries a Chrome version must be seen in to count as in use (one robot can claim any version)
STATE_FILE = shipper.STATE_DIR / "visits.json"
OWNER_AGENT = re.compile(os.environ.get("OWNER_AGENT") or r"(?!)")  # on the User-Agent; private, set in the env file
OWNER_COUNTRY = os.environ.get("OWNER_COUNTRY", "")

FONTS = (".woff2", ".woff")
# Missing files an ordinary browser asks for by itself: icons, and source maps when the developer tools are open.
HARMLESS_MISS = re.compile(r"\.map$|favicon|apple-touch-icon|/\.well-known/", re.I)
CHROME = re.compile(r"Chrome/(\d+)")


class Client:
    """What one client asked for, as sorted times per kind of request."""

    def __init__(self):
        self.pages, self.paths, self.fonts, self.misses, self.outside = [], [], [], [], []


def at(record):
    """The request's time, parsed once per record."""
    if "at" not in record:
        record["at"] = shipper.epoch_of(record)
    return record["at"]


def client_of(record):
    return record.get("cs(User-Agent)"), record.get("c-country")


def kind(record):
    """page, asset, redirect or error, as in site-traffic, except that a page the browser already had (304) is a page."""
    if str(record.get("sc-status")) == "304":
        return "page" if (record.get("cs-uri-stem") or "").endswith(("/", ".html")) else "asset"
    return shipper.kind_of(int(record.get("sc-status") or 0), record.get("sc-content-type"))


def referrer_of(record, site):
    """The referrer host. The site's own test host counts as internal: a link from it is not an outside link."""
    host = shipper.referrer_host(record.get("cs(Referer)") or "-", {site, "www." + site})
    return "internal" if host == "next." + site else host


def chrome_version(record):
    m = CHROME.search(urllib.parse.unquote(record.get("cs(User-Agent)") or ""))
    return int(m.group(1)) if m else 0


def within(times, start, end):
    return times[bisect.bisect_left(times, start):bisect.bisect_right(times, end)]


def index_clients(records, site):
    """Requests by client, and the newest Chrome version in use among the clients that fetched fonts (0 if unknown)."""
    clients, spread = collections.defaultdict(Client), collections.defaultdict(set)
    for r in sorted(records, key=at):
        t, path, what = at(r), r.get("cs-uri-stem") or "/", kind(r)
        c = clients[client_of(r)]
        if what == "page":
            c.pages.append(t)
            c.paths.append(shipper.normalise_path(path))
            if referrer_of(r, site) not in ("direct", "internal"):
                c.outside.append(t)
        elif what == "error":
            if str(r.get("sc-status")) in ("403", "404", "410") and not HARMLESS_MISS.search(path):
                c.misses.append(t)
        elif path.lower().endswith(FONTS):
            c.fonts.append(t)
            spread[chrome_version(r)].add(r.get("c-country"))
    return clients, max((v for v, countries in spread.items() if len(countries) >= SPREAD), default=0)


def judge(record, client, newest_chrome):
    """(visitor, why) for one page view."""
    t = at(record)
    start, end = t - WINDOW, t + WINDOW
    if (record.get("c-country") == OWNER_COUNTRY
            and OWNER_AGENT.search(urllib.parse.unquote(record.get("cs(User-Agent)") or ""))):
        return "owner", "own browser"
    if len(within(client.misses, start, end)) >= PROBES:
        return "scanner", "asks for missing files"
    if not within(client.fonts, start, end):
        return "robot", "no fonts"
    pages = within(client.pages, start, end)
    first = bisect.bisect_left(client.pages, start)
    paths = set(client.paths[first:first + len(pages)])
    gaps = sorted(b - a for a, b in zip(pages, pages[1:]))
    if len(paths) > 2 and gaps[len(gaps) // 2] < MIN_PACE:  # reloading one page is not fast reading
        return "robot", "too fast"
    if within(client.outside, start, end):
        return "reader", "outside link"
    version = chrome_version(record)
    if version and version < newest_chrome - STALE_CHROME:
        return "possible", "outdated browser"
    if len(paths) > 1:
        return "reader", "several pages"
    return "possible", "one page, no referrer"


def visits(records, site, since, until):
    """(visitor, epoch, line) for each browser page view in [since, until), and for older ones whose log file arrived
    only after `since` had been settled."""
    clients, newest = index_clients(records, site)
    if not any(c.fonts for c in clients.values()):
        return
    opened, settled = set(), since + SETTLE + WINDOW
    for r in sorted(records, key=at):
        t = at(r)
        late = t < since and r.get("arrived", 0) > settled
        if not (since <= t < until or late) or kind(r) != "page":
            continue
        client = clients[client_of(r)]
        visitor, why = judge(r, client, newest)
        first = not within(client.pages, t - WINDOW, t - 1) and (client_of(r), t) not in opened
        opened.add((client_of(r), t))
        yield visitor, t, json.dumps({
            "path": shipper.normalise_path(r.get("cs-uri-stem")),
            "country": r.get("c-country") if r.get("c-country") not in (None, "", "-") else "unknown",
            "referrer": referrer_of(r, site),
            "first": first,
            "why": why,
            "id": (r.get("x-edge-request-id") or "")[:12],
        }, separators=(",", ":"))


def read_records(site_dir, since):
    """(records, unreadable files): browser-like requests from the raw files written after `since`. A file holds nothing
    newer than itself. A broken file is named and skipped, so it cannot stop the job."""
    records, broken = [], 0
    for path in site_dir.rglob("*.gz"):
        arrived = path.stat().st_mtime  # aws s3 sync keeps the time CloudFront delivered the file
        if arrived < since:
            continue
        try:
            with gzip.open(path, "rt", encoding="utf-8") as fh:
                found = [json.loads(raw) for raw in fh if raw.strip()]
        except (OSError, EOFError, ValueError) as exc:
            broken += 1
            print(f"unreadable {path.name}: {exc}", file=sys.stderr)
            continue
        for record in found:
            if shipper.classify_agent(record.get("cs(User-Agent)"))[0] == "human":
                record["arrived"] = arrived
                records.append(record)
    return records, broken


def push(site, visitor, values):
    body = json.dumps({"streams": [{"stream": {"job": "site-visits", "site": site, "visitor": visitor}, "values": values}]})
    req = urllib.request.Request(f"{shipper.LOKI_URL}/loki/api/v1/push", data=body.encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        if resp.status not in (200, 204):
            raise RuntimeError(f"loki answered {resp.status}")


def main():
    if not shipper.MIRRORED.exists():
        print("no logs mirrored yet", file=sys.stderr)
        return 1
    now, mirrored = time.time(), shipper.MIRRORED.stat().st_mtime  # judge no period whose logs are not here yet
    done = json.loads(STATE_FILE.read_text()) if STATE_FILE.exists() else {}
    until, failed = mirrored - SETTLE - WINDOW, 0
    for site_dir in sorted(p for p in shipper.RAW_DIR.iterdir() if p.is_dir()):
        site = site_dir.name
        floor = now - shipper.MAX_AGE  # Loki refuses older lines
        since, late = max(done.get(site, 0), floor), 0
        records, broken = read_records(site_dir, floor - 86400)
        failed += broken
        streams, older = collections.defaultdict(list), collections.defaultdict(list)
        for visitor, t, line in visits(records, site, since, until):
            if t >= floor:
                late += t < since
                (streams if t >= since else older)[visitor].append([str(int(t * 1e9)), line])
        for visitor, values in older.items():
            try:
                push(site, visitor, sorted(values))
            except Exception as exc:  # Loki refuses lines an hour or more behind the stream; repeating would not help
                print(f"late lines refused for {site}: {exc}", file=sys.stderr)
        try:
            for visitor, values in streams.items():
                values.sort()
                for i in range(0, len(values), shipper.BATCH):
                    push(site, visitor, values[i:i + shipper.BATCH])
        except Exception as exc:  # the mark stays where it was; the next run repeats these lines
            failed += 1
            print(f"failed {site}: {exc}", file=sys.stderr)
            continue
        done[site] = max(done.get(site, 0), until)
        print(site, {v: len(x) for v, x in sorted(streams.items())}, f"late {late}")
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(done, sort_keys=True))
    tmp.replace(STATE_FILE)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
