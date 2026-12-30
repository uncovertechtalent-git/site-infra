"""scripts/tf.sh keeps the accounts apart: a stack of another account never
runs with the state bucket or the credentials of the sites.
Run: python3 -m unittest discover -s tests
"""
import os
import pathlib
import stat
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


MINE, SITES = "222222222222", "111111111111"


class Accounts(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.conf = pathlib.Path(tmp.name) / "conf"
        self.bin = pathlib.Path(tmp.name) / "bin"
        self.conf.mkdir()
        self.bin.mkdir()
        (self.conf / "backend.hcl").write_text('bucket = "sites"\n')
        # Keys in the environment win over a profile, as in the real command line.
        self.tool("aws", f'''if [ "$1" = sts ]; then
  if [ -n "${{AWS_ACCESS_KEY_ID:-}}" ] || [ -z "${{AWS_PROFILE:-}}" ]; then echo {SITES}; else echo {MINE}; fi
else echo "aws $*"; fi''')
        self.tool("terraform", 'echo "terraform profile=${AWS_PROFILE:-none} key=${AWS_ACCESS_KEY_ID:-none} $*"')

    def tool(self, name, body):
        path = self.bin / name
        path.write_text(f"#!/usr/bin/env bash\n{body}\n")
        path.chmod(path.stat().st_mode | stat.S_IXUSR)

    def files(self, stack, account=MINE):
        (self.conf / f"{stack}.tfvars").write_text(f'aws_account_id = "{account}"\n')
        (self.conf / f"{stack}.backend.hcl").write_text('bucket = "own"\n')
        (self.conf / f"{stack}.plan.profile").write_text("reads\n")
        (self.conf / f"{stack}.apply.profile").write_text("changes\n")

    def run_tf(self, *args, **extra):
        env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
        env.update(PATH=f"{self.bin}:{env['PATH']}", SITE_INFRA_CONFIG=str(self.conf), **extra)
        return subprocess.run(["bash", str(ROOT / "scripts/tf.sh"), *args], env=env, capture_output=True, text=True)

    def refused(self, result):
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertNotIn("terraform", result.stdout)

    def test_a_missing_file_stops_it(self):
        for name in ("tfvars", "backend.hcl", "plan.profile"):
            self.files("academy")
            (self.conf / f"academy.{name}").unlink()
            self.refused(self.run_tf("academy", "output"))

    def test_it_uses_its_own_sign_in(self):
        self.files("academy")
        result = self.run_tf("academy", "output")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("profile=reads", result.stdout)

    def test_keys_in_the_environment_do_not_win(self):
        self.files("academy")
        result = self.run_tf("academy", "output", AWS_ACCESS_KEY_ID="sites", AWS_SECRET_ACCESS_KEY="x")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("profile=reads key=none", result.stdout)

    def test_the_wrong_account_stops_it(self):
        self.files("academy", account=SITES)
        self.refused(self.run_tf("academy", "output"))

    def test_the_top_account_is_refused_on_the_operator_host(self):
        self.files("organization")
        self.refused(self.run_tf("organization", "output"))
        (self.conf / "backend.hcl").unlink()
        self.assertEqual(self.run_tf("organization", "output").returncode, 0)

    def test_its_variables_are_not_pushed_to_the_sites(self):
        self.files("academy")
        result = self.run_tf("academy", "push-vars")
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("s3 cp", result.stdout)

    def test_the_other_stacks_run_as_before(self):
        result = self.run_tf("shared", "output")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("profile=none", result.stdout)

    def test_ci_never_plans_the_other_accounts(self):
        text = (ROOT / "scripts/ci/terraform.sh").read_text()
        listed = next(line for line in text.splitlines() if line.startswith("operator_only="))
        for stack in ("organization", "academy-base", "academy"):
            self.assertIn(f" {stack} ", listed)


if __name__ == "__main__":
    unittest.main()
