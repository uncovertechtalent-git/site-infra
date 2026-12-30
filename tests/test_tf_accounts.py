"""scripts/tf.sh keeps the accounts apart: a stack of another account never
runs with the state bucket or the credentials of this one.
Run: python3 -m unittest discover -s tests
"""
import os
import pathlib
import stat
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


class Accounts(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.conf = pathlib.Path(tmp.name) / "conf"
        self.bin = pathlib.Path(tmp.name) / "bin"
        self.conf.mkdir()
        self.bin.mkdir()
        (self.conf / "backend.hcl").write_text('bucket = "first-account"\n')
        for name in ("terraform", "aws"):
            tool = self.bin / name
            tool.write_text('#!/usr/bin/env bash\necho "%s profile=${AWS_PROFILE:-none} $*"\n' % name)
            tool.chmod(tool.stat().st_mode | stat.S_IXUSR)

    def run_tf(self, *args):
        env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
        env.update(PATH=f"{self.bin}:{env['PATH']}", SITE_INFRA_CONFIG=str(self.conf))
        return subprocess.run(["bash", str(ROOT / "scripts/tf.sh"), *args], env=env, capture_output=True, text=True)

    def test_without_its_own_files_a_stack_of_another_account_does_not_run(self):
        for stack in ("organization", "academy-base", "academy"):
            result = self.run_tf(stack, "output")
            self.assertEqual(result.returncode, 1, stack)
            self.assertNotIn("terraform", result.stdout)
            (self.conf / f"{stack}.backend.hcl").write_text('bucket = "other"\n')
            self.assertEqual(self.run_tf(stack, "output").returncode, 1, "a profile is needed too")

    def test_with_its_files_it_uses_its_own_bucket_and_sign_in(self):
        (self.conf / "academy.backend.hcl").write_text('bucket = "other"\n')
        (self.conf / "academy.profile").write_text("academy-read\n")
        result = self.run_tf("academy", "output")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("profile=academy-read", result.stdout)

    def test_its_variables_are_not_pushed_to_the_first_account(self):
        (self.conf / "academy.backend.hcl").write_text('bucket = "other"\n')
        (self.conf / "academy.profile").write_text("academy-read\n")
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
