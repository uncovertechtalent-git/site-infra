"""Tests for the reader, robot and scanner classes of stats/site_visits.py.
Run: python3 -m unittest discover -s tests
"""
import json
import os
import pathlib
import re
import sys
import tempfile
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parent.parent
os.environ.setdefault("LOG_BUCKET", "test-bucket")
sys.path.insert(0, str(ROOT / "stats"))
import site_visits as sv  # noqa: E402

SITE = "example.org"
CHROME = "Mozilla/5.0%20(Windows%20NT%2010.0;%20Win64;%20x64)%20AppleWebKit/537.36%20Chrome/{}.0.0.0%20Safari/537.36"
FIREFOX = "Mozilla/5.0%20(X11;%20Linux%20x86_64;%20rv:160.0)%20Gecko/20100101%20Firefox/160.0"


def req(path, clock, ua=FIREFOX, country="NL", referrer="-", status="200", ctype="text/html"):
    if path.endswith(".woff2"):
        ctype = "font/woff2"
    if status == "404":
        ctype = "text/html"
    return {"date": "2026-12-10", "time": clock, "cs-uri-stem": path, "sc-status": status, "sc-content-type": ctype,
            "cs(User-Agent)": ua, "c-country": country, "cs(Referer)": referrer, "x-edge-request-id": path + clock}


def judged(*records, since=0, until=9e9):
    return [(v, json.loads(line)) for v, _, line in sv.visits(list(records), SITE, since, until)]


def classes(*records):
    return [v for v, _ in judged(*records)]


FONT = req("/fonts/a.woff2", "10:00:01")


class Judge(unittest.TestCase):
    def test_reader_from_a_link(self):
        (v, line), = judged(req("/a/", "10:00:00", referrer="https://www.reddit.com/r/x"), FONT)
        self.assertEqual((v, line["why"], line["referrer"], line["first"]), ("reader", "outside link", "reddit.com", True))

    def test_reader_of_several_pages(self):
        got = judged(req("/a/", "10:00:00"), FONT, req("/b/", "10:03:00", referrer="https://example.org/a/"))
        self.assertEqual([v for v, _ in got], ["reader", "reader"])
        self.assertEqual([line["first"] for _, line in got], [True, False])  # one visit, two page views

    def test_one_page_without_referrer_is_only_possible(self):
        self.assertEqual(classes(req("/a/", "10:00:00"), FONT), ["possible"])

    def test_a_reload_is_neither_a_second_page_nor_a_robot(self):
        self.assertEqual(classes(req("/a/", "10:00:00"), FONT, req("/a/", "10:00:01")), ["possible", "possible"])

    def test_quick_reloads_of_one_page_are_not_too_fast(self):
        self.assertEqual(classes(FONT, *[req("/a/", f"10:00:0{i}") for i in range(4)]), ["possible"] * 4)

    def test_no_fonts_is_a_robot_even_when_it_clicks_around(self):
        self.assertEqual(classes(req("/a/", "10:00:00"), req("/s.css", "10:00:01", ctype="text/css"),
                                 req("/b/", "10:03:00", referrer="https://example.org/a/"),
                                 req("/x.woff2", "10:00:00", country="US")), ["robot", "robot"])

    def test_another_clients_font_does_not_count(self):
        self.assertEqual(classes(req("/a/", "10:00:00", country="US"), FONT), ["robot"])

    def test_fonts_outside_the_window_do_not_count(self):
        self.assertEqual(classes(req("/a/", "10:30:01"), FONT), ["possible"])
        self.assertEqual(classes(req("/a/", "10:30:02"), FONT), ["robot"])

    def test_a_redirect_before_the_page_does_not_hide_the_visit(self):
        got = judged(req("/a", "09:59:57", status="301", ctype="-"), req("/a/", "10:00:00"), FONT)
        self.assertEqual([line["first"] for _, line in got], [True])

    def test_one_first_page_when_two_share_a_second(self):
        got = judged(req("/a/", "10:00:00"), req("/b/", "10:00:00"), FONT)
        self.assertEqual([line["first"] for _, line in got], [True, False])

    def test_a_cached_page_and_font_count(self):
        cached = [req("/b/", "10:02:00", status="304", ctype="-"), req("/x.woff2", "10:02:01", status="304")]
        self.assertEqual(classes(req("/a/", "10:00:00"), *cached), ["reader", "reader"])

    def test_a_site_without_fonts_is_not_sorted(self):
        self.assertEqual(classes(req("/a/", "10:00:00"), req("/s.css", "10:00:01", ctype="text/css")), [])

    def test_too_fast_is_a_robot(self):
        self.assertEqual(classes(FONT, *[req(f"/{i}/", f"10:00:0{i}") for i in range(3)]), ["robot"] * 3)
        self.assertEqual(classes(FONT, *[req(f"/{i}/", f"10:00:{i * 4:02}") for i in range(3)]), ["reader"] * 3)

    def test_scanner(self):
        probes = [req(p, "10:01:00", status="404") for p in ("/.env", "/.git/config", "/config.json")]
        self.assertEqual(classes(req("/", "10:00:00"), FONT, *probes), ["scanner"])
        self.assertEqual(classes(req("/", "10:00:00"), FONT, *probes[:2]), ["possible"])

    def test_a_server_fault_does_not_make_a_scanner(self):
        faults = [req(f"/{i}/", "10:01:00", status="503") for i in range(5)]
        self.assertEqual(classes(req("/", "10:00:00"), FONT, *faults), ["possible"])

    def test_icons_and_source_maps_do_not_make_a_scanner(self):
        misses = [req(p, "10:01:00", status="404") for p in ("/favicon.ico", "/bar.js.map", "/apple-touch-icon.png", "/x.css.map")]
        self.assertEqual(classes(req("/", "10:00:00"), FONT, *misses), ["possible"])

    def test_the_test_host_is_not_an_outside_link(self):
        (v, line), = judged(req("/a/", "10:00:00", referrer="https://next.example.org/"), FONT)
        self.assertEqual((v, line["referrer"]), ("possible", "internal"))

    def test_owner(self):
        with mock.patch.multiple(sv, OWNER_AGENT=re.compile("Linux.*Firefox"), OWNER_COUNTRY="NL"):
            self.assertEqual(classes(FONT, req("/a/", "10:00:00"), req("/a/", "10:00:00", country="US")), ["owner", "robot"])


class OutdatedChrome(unittest.TestCase):
    def fonts(self, version, countries):
        return [req("/fonts/a.woff2", "09:00:00", ua=CHROME.format(version), country=c) for c in countries]

    def visit(self, version, referrer="-"):
        ua = CHROME.format(version)
        return [req("/a/", "10:00:00", ua=ua, referrer=referrer), req("/fonts/a.woff2", "10:00:01", ua=ua), req("/b/", "10:02:00", ua=ua)]

    def test_far_behind_the_newest_in_use(self):
        newest = self.fonts(160, ("DE", "US", "FR"))
        self.assertEqual(classes(*newest, *self.visit(148)), ["reader", "reader"])
        self.assertEqual(classes(*newest, *self.visit(147)), ["possible", "possible"])
        self.assertEqual(classes(*newest, *self.visit(120, "https://www.linkedin.com/")), ["reader", "reader"])

    def test_one_robot_cannot_raise_the_newest_version(self):
        self.assertEqual(classes(*self.fonts(999, ("DE", "US")), *self.visit(150)), ["reader", "reader"])


class Run(unittest.TestCase):
    def test_only_the_asked_period_but_with_its_surroundings(self):
        records = [req("/a/", "10:00:00"), FONT, req("/b/", "10:03:00")]
        cut = sv.shipper.epoch_of(records[2])
        self.assertEqual([line["path"] for _, line in judged(*records, since=cut)], ["/b/"])
        self.assertEqual([v for v, _ in judged(*records, since=cut)], ["reader"])  # /a/ still counts as a page of the visit
        self.assertEqual([line["path"] for _, line in judged(*records, until=cut)], ["/a/"])

    def test_a_late_log_file_is_still_judged(self):
        page = req("/a/", "10:00:00")
        since = sv.at(page) + 60
        settled = since + sv.SETTLE + sv.WINDOW
        for arrived, want in ((settled, []), (settled + 1, ["possible"])):
            self.assertEqual([v for v, _ in judged(dict(page, arrived=arrived), FONT, since=since)], want)

    def test_a_broken_file_is_skipped_and_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = pathlib.Path(tmp) / "raw" / SITE / "bad.gz"
            bad.parent.mkdir(parents=True)
            bad.write_bytes(b"not gzip")
            self.touch(bad, "10:05:00")
            push = mock.Mock()
            self.assertEqual(self.run_main(tmp, push), 1)
            self.assertEqual([c.args[1] for c in push.call_args_list], ["possible"])  # the good file still ships

    def test_no_user_agent_in_the_line(self):
        self.assertNotIn("Firefox", json.dumps(judged(req("/a/", "10:00:00"), FONT)))

    def run_main(self, tmp, push, clock="12:00:00", mirrored="12:00:00"):
        import gzip
        raw = pathlib.Path(tmp) / "raw" / SITE
        raw.mkdir(parents=True, exist_ok=True)
        with gzip.open(raw / "a.gz", "wt") as fh:
            fh.writelines(json.dumps(r) + "\n" for r in (req("/a/", "10:00:00"), FONT))
        self.touch(raw / "a.gz", "10:05:00")
        mark = pathlib.Path(tmp) / "mirrored"
        mark.touch()
        self.touch(mark, mirrored)
        with mock.patch.multiple(sv.shipper, RAW_DIR=raw.parent, MIRRORED=mark), \
                mock.patch.object(sv, "STATE_FILE", pathlib.Path(tmp) / "visits.json"), mock.patch("sys.stderr"), \
                mock.patch.object(sv.time, "time", return_value=sv.at(req("/", clock))), mock.patch.object(sv, "push", push), \
                mock.patch("builtins.print"):
            return sv.main()

    @staticmethod
    def touch(path, clock):
        os.utime(path, (sv.at(req("/", clock)),) * 2)

    def test_nothing_is_judged_past_the_last_good_mirror(self):
        with tempfile.TemporaryDirectory() as tmp:
            push = mock.Mock()
            self.run_main(tmp, push, mirrored="10:49:00")  # the window of 10:00 closes at 10:30, settled at 10:50
            push.assert_not_called()
            self.run_main(tmp, push, mirrored="10:51:00")
            push.assert_called_once()

    def test_a_refused_late_line_does_not_hold_the_mark(self):
        with tempfile.TemporaryDirectory() as tmp:
            state = pathlib.Path(tmp) / "visits.json"
            state.write_text(json.dumps({SITE: sv.at(req("/", "10:01:00"))}))
            late = pathlib.Path(tmp) / "raw" / SITE / "late.gz"
            late.parent.mkdir(parents=True)
            import gzip
            with gzip.open(late, "wt") as fh:
                fh.write(json.dumps(req("/late/", "09:59:00")) + "\n")
            self.touch(late, "11:55:00")
            push = mock.Mock(side_effect=OSError("entry too far behind"))
            self.assertEqual(self.run_main(tmp, push), 0)
            push.assert_called_once()
            self.assertGreater(json.loads(state.read_text())[SITE], sv.at(req("/", "11:00:00")))

    def test_a_failed_push_is_repeated_and_a_done_one_is_not(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self.run_main(tmp, mock.Mock(side_effect=OSError("down"))), 1)
            push = mock.Mock()
            self.assertEqual(self.run_main(tmp, push), 0)
            self.assertEqual([c.args[1] for c in push.call_args_list], ["possible"])
            push.reset_mock()
            self.assertEqual(self.run_main(tmp, push), 0)
            push.assert_not_called()


if __name__ == "__main__":
    unittest.main()
