"""Behaviour of the server's release command, with stand-ins for AWS, systemd
and the app: a good version goes live, a bad one never stays.
Run: python3 -m unittest discover -s tests
"""
import hashlib
import os
import pathlib
import subprocess
import sys
import tarfile
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "modules/academy-server/files/academy-release"
GOOD, NEXT, BROKEN = "a" * 40, "b" * 40, "c" * 40

FAKES = {
    # s3api get-object ... --key packages/<file> ... <target>
    "aws": '''#!/usr/bin/env bash
while [ "$#" -gt 1 ]; do [ "$1" = --key ] && key="$2"; shift; done
cp "$FAKE_BUCKET/${key#packages/}" "$1"''',
    "systemctl": '#!/usr/bin/env bash\necho "$*" >> "$FAKE_LOG"',
    "curl": '''#!/usr/bin/env bash
grep -q answers "$ACADEMY_ROOT/current/server.js" && echo '{"database": true}' ''',
    "sleep": "#!/usr/bin/env bash",
    "backup": '#!/usr/bin/env bash\necho backup >> "$FAKE_LOG"\nexit "${FAKE_BACKUP_EXIT:-0}"',
}


@unittest.skipUnless(sys.platform == "linux", "the server is Linux (GNU mv, find, flock)")
class Release(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = pathlib.Path(tmp.name)
        self.root, self.bucket, self.log = base / "srv", base / "bucket", base / "log"
        for d in (self.root / "releases", self.root / "data", self.bucket, base / "bin"):
            d.mkdir(parents=True)
        self.log.touch()
        for name, text in FAKES.items():
            (base / "bin" / name).write_text(text + "\n")
            (base / "bin" / name).chmod(0o755)
        (base / "env").write_text(
            "AWS_REGION=x\nPACKAGE_BUCKET=x\nSITE_HOST=app.example.org\nAPP_PORT=1\nHEALTH_PATH=/health\n")
        self.env = dict(os.environ, PATH=f"{base}/bin:{os.environ['PATH']}", ACADEMY_ENV=str(base / "env"),
                        ACADEMY_ROOT=str(self.root), BACKUP_COMMAND=str(base / "bin/backup"), HEALTH_TRIES="2",
                        FAKE_BUCKET=str(self.bucket), FAKE_LOG=str(self.log))
        (self.root / "data/academy.db").touch()

    def package(self, commit, text="answers", link=False):
        source = self.bucket / f"src-{commit[:4]}"
        source.mkdir()
        (source / "backup-db.js").write_text("x")
        if link:
            (source / "server.js").symlink_to("/etc/hostname")
        else:
            (source / "server.js").write_text(text)
        with tarfile.open(self.bucket / f"{commit}.tar.gz", "w:gz") as tar:
            tar.add(source, ".")
        digest = hashlib.sha256((self.bucket / f"{commit}.tar.gz").read_bytes()).hexdigest()
        (self.bucket / f"{commit}.sha256").write_text(f"{digest}  {commit}.tar.gz\n")

    def release(self, commit, **env):
        return subprocess.run(["bash", str(SCRIPT), commit], env={**self.env, **env}, capture_output=True, text=True)

    def live(self):
        current = self.root / "current"
        return current.readlink().name if current.is_symlink() else None

    def test_a_good_version_goes_live_after_a_backup(self):
        self.package(GOOD)
        self.assertEqual(self.release(GOOD).returncode, 0)
        self.assertEqual(self.live(), GOOD)
        self.assertEqual(self.log.read_text().splitlines()[0], "backup")

    def test_a_version_that_does_not_answer_is_taken_back(self):
        self.package(GOOD)
        self.package(BROKEN, "silent")
        self.release(GOOD)
        self.assertEqual(self.release(BROKEN).returncode, 1)
        self.assertEqual(self.live(), GOOD)

    def test_a_first_version_that_does_not_answer_leaves_nothing_live(self):
        self.package(BROKEN, "silent")
        self.assertEqual(self.release(BROKEN).returncode, 1)
        self.assertIsNone(self.live())

    def test_without_a_backup_nothing_changes(self):
        self.package(GOOD)
        self.package(NEXT)
        self.release(GOOD)
        self.assertNotEqual(self.release(NEXT, FAKE_BACKUP_EXIT="1").returncode, 0)
        self.assertEqual(self.live(), GOOD)

    def test_a_changed_package_is_refused(self):
        self.package(GOOD)
        (self.bucket / f"{GOOD}.sha256").write_text("0" * 64 + "\n")
        self.assertEqual(self.release(GOOD).returncode, 1)
        self.assertIsNone(self.live())

    def test_a_link_in_the_package_is_refused(self):
        self.package(GOOD, link=True)
        result = self.release(GOOD)
        self.assertEqual(result.returncode, 1)
        self.assertIn("other than files and folders", result.stderr)
        self.assertIsNone(self.live())

    def test_a_link_in_a_large_package_is_refused(self):
        source = self.bucket / f"src-{GOOD[:4]}"
        (source / "0").mkdir(parents=True)
        (source / "0/link").symlink_to("/etc/hostname")
        for i in range(3000):
            (source / f"file-with-a-rather-long-name-{i:05}").touch()
        for name in ("server.js", "backup-db.js"):
            (source / name).write_text("answers")
        with tarfile.open(self.bucket / f"{GOOD}.tar.gz", "w:gz") as tar:
            for path in sorted(source.rglob("*")):
                tar.add(path, path.relative_to(source), recursive=False)
        digest = hashlib.sha256((self.bucket / f"{GOOD}.tar.gz").read_bytes()).hexdigest()
        (self.bucket / f"{GOOD}.sha256").write_text(digest + "\n")
        self.assertIn("other than files and folders", self.release(GOOD).stderr)
        self.assertIsNone(self.live())

    def test_only_a_full_commit_id_is_accepted(self):
        for bad in ("", "main", GOOD[:12], GOOD + ";id", "../" + GOOD[3:]):
            self.assertEqual(self.release(bad).returncode, 2, bad)


if __name__ == "__main__":
    unittest.main()
