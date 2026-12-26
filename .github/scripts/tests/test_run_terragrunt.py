"""Tests run-terragrunt.py from the outside: a fake terragrunt goes in, files and exit codes come out."""

import copy
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).parent
SCRIPT = HERE.parent / "run-terragrunt.py"

NO_CHANGES = "No changes. Your infrastructure matches the configuration."
APPLIED_NOTHING = "Apply complete! Resources: 0 added, 0 changed, 0 destroyed."
SECRET = "hunter2-plain-text"


# =================================================================================================
# Logs, in the shape Terragrunt 1.x prints them
# =================================================================================================


def log(units: dict[str, str], trailer: str = "") -> str:
    lines = ["12:00:00.000 INFO   The following units will be run, starting with dependencies:", "."]
    lines += [f"├── {unit}" for unit in units]
    lines += [f"│   ╰── {unit}" for unit in list(units)[:1]]  # a second dependency lists a unit twice
    lines += [f"12:00:01.000 INFO   [{unit}] tofu: Initializing the backend..." for unit in units]
    for unit, content in units.items():
        for line in content.splitlines():
            stream = "STDERR" if line.startswith("Error:") else "STDOUT"
            lines.append(f"12:00:02.000 {stream} [{unit}] tofu: {line}")
    return "\n".join([*lines, trailer])


def results(**overrides: str) -> list[dict]:
    """Terragrunt's run report. Units are named by keyword, with the result as value."""
    reasons = {"failed": {"Reason": "run error", "Cause": "boom"}, "early exit": {"Reason": "ancestor error", "Cause": "zone"}}
    return [{"Name": f"infrastructure/{name}", "Result": result, **reasons.get(result, {})} for name, result in overrides.items()]


PLAN_CHANGES = """\
example_thing.this: Refreshing state... [id=1]
OpenTofu will perform the following actions:
  # example_thing.this will be updated in-place
  ~ resource "example_thing" "this" {
      ~ color = "red" -> "blue"
    }
Plan: 0 to add, 1 to change, 0 to destroy."""

PLAN_ROTATION = """\
OpenTofu will perform the following actions:
  # random_password.mailbox["robot"] will be replaced due to changes in replace_triggered_by
-/+ resource "random_password" "mailbox" {
      ~ result = (sensitive value)
    }
  # time_rotating.mailbox_password["robot"] will be created
  + resource "time_rotating" "mailbox_password" {
      + rotation_days = 30
    }
Plan: 2 to add, 2 to change, 1 to destroy."""


# =================================================================================================
# Saved plans, in the shape `tofu show -json` prints them
# =================================================================================================


def resource(address: str, actions: list[str], before=None, after=None, unknown=None, **extra) -> dict:
    bare = address.split("[")[0] if not address.startswith("module.") else address.rsplit("].", 1)[-1].split("[")[0]
    if bare.startswith("module."):
        bare = ".".join(bare.split(".")[2:])
    kind, name = bare.split(".")
    module = address[: address.index(f"{kind}.{name}")].rstrip(".")
    change = {"actions": actions, "before": before, "after": after, "after_unknown": unknown or {}}
    change |= {"importing": extra.pop("importing")} if "importing" in extra else {}
    found = {"address": address, "mode": "managed", "type": kind, "name": name, "change": change, **extra}
    return found | ({"module_address": module} if module else {})


def rotating(address: str) -> dict:
    return resource(address, ["create"], None, {"rotation_days": 30}, {"id": True, "rfc3339": True})


def password(address: str, **extra) -> dict:
    before = {"length": 32, "result": SECRET}
    extra = {"action_reason": "replace_by_triggers", **extra}
    return resource(address, ["delete", "create"], before, {"length": 32}, {"result": True}, **extra)


def item(address: str, before: dict | None = None, after: dict | None = None) -> dict:
    old = {"title": "Robot", "password": SECRET, "updated_at": "2026-01-01", "section": [{"field": [{"value": SECRET}]}]}
    new = {"title": "Robot", "section": [{"field": [{}]}]}
    unknown = {"password": True, "updated_at": True, "section": [{"field": [{"value": True}]}]}
    return resource(address, ["update"], old | (before or {}), new | (after or {}), unknown)


def mailbox(address: str, before: dict | None = None, after: dict | None = None) -> dict:
    old = {"name": "Robot", "password": SECRET, "is_internal": False}
    return resource(address, ["update"], old | (before or {}), {"name": "Robot"} | (after or {}), {"password": True, "is_internal": True})


def token(address: str, replace: bool = False) -> dict:
    before, after = {"name": "robot", "expires_on": "2026-01-01"}, {"name": "robot"}
    unknown = {"expires_on": True, "id": replace}
    if replace:
        return resource(address, ["create", "delete"], before, after, unknown, action_reason="replace_because_cannot_update")
    return resource(address, ["update"], before, after, unknown)


def key(address: str) -> dict:
    """A B2 key, whose provider fills in attributes that a replacement then forgets."""
    before = {"key_name": "robot", "bucket_ids": ["b1"], "valid_duration_in_seconds": 0, "application_key": SECRET}
    after = {"key_name": "robot", "bucket_ids": None, "valid_duration_in_seconds": None}
    return resource(address, ["delete", "create"], before, after, {"application_key": True}, action_reason="replace_by_triggers")


def plan(*resources: dict, outputs: dict | None = None, configuration: dict | None = None) -> dict:
    return {
        "resource_changes": [resource("example_thing.idle", ["no-op"], {"a": 1}, {"a": 1}), *resources],
        "output_changes": outputs or {},
        "configuration": configuration or {"root_module": {}},
    }


def output(before: object, after: object, unknown: object = False, actions: tuple = ("update",)) -> dict:
    return {"actions": list(actions), "before": before, "after": after, "after_unknown": unknown, "after_sensitive": True}


ROTATION = [
    rotating('time_rotating.mailbox_password["robot"]'),
    password('random_password.mailbox["robot"]'),
    mailbox('migadu_mailbox.mailbox["robot"]'),
    item('onepassword_item.mailbox["robot"]'),
]


# =================================================================================================


class Case(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        self.fake, self.out, self.temp = self.dir / "fake", self.dir / "out", self.dir / "tmp"
        for path in (self.fake, self.dir / "bin", self.temp):
            path.mkdir()
        (self.dir / "bin/terragrunt").symlink_to(HERE / "fake_terragrunt.py")
        self.github_output = self.dir / "github-output"
        self.github_output.touch()
        self.attempts = 0

    def attempt(self, log: str, exit_code: int, results: list | None = None, plans: dict | None = None, hang=False) -> None:
        """Queues what terragrunt does the next time it is run."""
        content = {"log": log, "exit_code": exit_code, "results": results, "plans": plans or {}, "hang": hang}
        (self.fake / f"attempt-{self.attempts}.json").write_text(json.dumps(content))
        self.attempts += 1

    def command(self, mode: str) -> dict:
        env = {k: v for k, v in os.environ.items() if not k.startswith("GITHUB_")}
        env |= {
            "PATH": f"{self.dir / 'bin'}:{Path(sys.executable).parent}:{env['PATH']}",
            "FAKE_TERRAGRUNT": str(self.fake),
            "TMPDIR": str(self.temp),
            "GITHUB_OUTPUT": str(self.github_output),
            "GITHUB_SERVER_URL": "https://github.example",
            "GITHUB_REPOSITORY": "someone/something",
            "GITHUB_RUN_ID": "123",
            "GITHUB_RUN_NUMBER": "45",
        }
        return {"args": [sys.executable, str(SCRIPT), mode, str(self.out)], "env": env, "cwd": self.dir, "text": True}

    def run_script(self, mode: str) -> subprocess.CompletedProcess:
        done = subprocess.run(**self.command(mode), capture_output=True)
        self.report = (self.out / "report.md").read_text()
        self.assertLess(len(self.report.encode()), 65_536)
        self.assertEqual(list(self.temp.iterdir()), [], "left something in the temp directory")
        for text in (done.stdout, done.stderr, self.report, (self.out / "output.log").read_text()):
            self.assertNotIn(SECRET, text)
        return done

    def row(self, unit: str) -> list[str]:
        """A unit's cells in the table: status, import, add, change, destroy."""
        rows = [line for line in self.report.splitlines() if line.startswith(f"| `{unit}` |")]
        self.assertEqual(len(rows), 1, f"{unit} is not listed exactly once")
        return [cell.strip() for cell in rows[0].strip("|").split("|")[1:]]

    @property
    def drift_output(self) -> str:
        return self.github_output.read_text()


class ExitCodes(Case):
    def test_no_changes(self) -> None:
        for mode in ("plan", "drift"):
            with self.subTest(mode):
                self.attempt(log({"infrastructure/dns": NO_CHANGES}), 0, results(dns="succeeded"))
                self.assertEqual(self.run_script(mode).returncode, 0)
                self.assertEqual(self.row("dns"), ["✅", "0", "0", "0", "0"])
        self.assertEqual(self.drift_output, "drift_detected=false\n")

    def test_changes_are_a_success_and_count_as_drift(self) -> None:
        for mode in ("plan", "drift"):
            with self.subTest(mode):
                units = {"infrastructure/dns": PLAN_CHANGES, "infrastructure/zone": NO_CHANGES}
                self.attempt(log(units), 2, results(dns="succeeded", zone="succeeded"))
                self.assertEqual(self.run_script(mode).returncode, 0)
                self.assertEqual(self.row("dns"), ["⚠️", "0", "0", "1", "0"])
                self.assertEqual(self.row("zone"), ["✅", "0", "0", "0", "0"])
        self.assertIn("## ⚠️ Drift detected", self.report)
        self.assertIn("[#45](https://github.example/someone/something/actions/runs/123)", self.report)
        self.assertEqual(self.drift_output, "drift_detected=true\n")

    def test_plan_errors_fail_and_say_nothing_about_drift(self) -> None:
        for mode in ("plan", "drift"):
            with self.subTest(mode):
                units = {"infrastructure/dns": "Planning failed.\nError: Client Error", "infrastructure/mail": PLAN_CHANGES}
                self.attempt(log(units), 1, results(dns="failed", mail="succeeded"))
                self.assertEqual(self.run_script(mode).returncode, 1)
                self.assertEqual(self.row("dns"), ["❌", "-", "-", "-", "-"])
                self.assertEqual(self.row("mail")[0], "⚠️")
        self.assertIn("## ❌ Drift check failed", self.report)
        self.assertEqual(self.drift_output, "")

    def test_failure_outside_any_unit_shows_the_output(self) -> None:
        self.attempt("12:00:00.000 ERROR  Error: Unsuitable value type", 1)
        self.assertEqual(self.run_script("plan").returncode, 1)
        self.assertIn("Unsuitable value type", self.report)

    def test_changes_we_cannot_read_are_drift(self) -> None:
        self.attempt(log({"infrastructure/dns": "Something new."}), 2, results(dns="succeeded"))
        self.assertEqual(self.run_script("drift").returncode, 0)
        self.assertEqual(self.row("dns")[0], "❓")
        self.assertEqual(self.drift_output, "drift_detected=true\n")

    def test_output_is_streamed_and_kept(self) -> None:
        self.attempt(log({"infrastructure/dns": NO_CHANGES}), 0, results(dns="succeeded"))
        done = self.run_script("plan")
        self.assertIn(NO_CHANGES, done.stdout)
        self.assertIn(NO_CHANGES, (self.out / "output.log").read_text())

    def test_running_inside_a_unit(self) -> None:
        self.attempt(log({".": "Error: nope"}), 1, results(dns="failed"))
        self.run_script("plan")
        self.assertEqual(self.row(".")[0], "❌")


class PlanContents(Case):
    def plan_row(self, content: str) -> list[str]:
        self.attempt(log({"infrastructure/dns": content}), 2, results(dns="succeeded"))
        self.assertEqual(self.run_script("drift").returncode, 0)
        self.assertEqual(self.drift_output, "drift_detected=true\n")
        return self.row("dns")

    def test_import(self) -> None:
        self.assertEqual(self.plan_row("Plan: 1 to import, 2 to add, 0 to change, 0 to destroy."), ["⚠️", "1", "2", "0", "0"])
        self.assertIn("**1** import", self.report)

    def test_outputs_only(self) -> None:
        self.assertEqual(self.plan_row("Changes to Outputs:\n  + name = (sensitive value)"), ["⚠️", "0", "0", "0", "0"])

    def test_moves_only(self) -> None:
        content = "  # a.b has moved to module.c.a.b\nPlan: 0 to add, 0 to change, 0 to destroy."
        self.assertEqual(self.plan_row(content)[0], "⚠️")


class Apply(Case):
    def test_applied(self) -> None:
        units = {
            "infrastructure/dns": f"{PLAN_CHANGES}\nApply complete! Resources: 1 imported, 0 added, 1 changed, 0 destroyed.",
            "infrastructure/tokens": f"Changes to Outputs:\n  + name = 1\n{APPLIED_NOTHING}",
            "infrastructure/zone": f"{NO_CHANGES}\n{APPLIED_NOTHING}",
        }
        self.attempt(log(units), 0, results(dns="succeeded", tokens="succeeded", zone="succeeded"))
        self.assertEqual(self.run_script("apply").returncode, 0)
        self.assertEqual(self.row("dns"), ["🚀", "1", "0", "1", "0"])
        self.assertEqual(self.row("tokens"), ["🚀", "0", "0", "0", "0"])
        self.assertEqual(self.row("zone"), ["✅", "0", "0", "0", "0"])
        self.assertIn("## ✅ Terragrunt Apply Results", self.report)
        self.assertEqual(json.loads((self.fake / "args.json").read_text())[-3:], ["--", "apply", "-auto-approve"])

    def test_failure_part_way(self) -> None:
        partial = """
random_password.mailbox["robot"]: Destroying... [id=none]
random_password.mailbox["robot"]: Destruction complete after 0s
random_password.mailbox["robot"]: Creation complete after 0s [id=none]
time_rotating.mailbox_password["robot"]: Creation complete after 0s [id=2026-01-01T00:00:00Z]
migadu_mailbox.mailbox["robot"]: Modifications complete after 0s [id=robot]
Error: 1Password Item update error"""
        units = {"infrastructure/mail": PLAN_ROTATION + partial, "infrastructure/dns": ""}
        self.attempt(log(units), 1, results(mail="failed", dns="early exit"))
        self.assertEqual(self.run_script("apply").returncode, 1)
        self.assertEqual(self.row("mail"), ["❌", "0", "2", "1", "1"])
        self.assertIn("Stopped part-way through a plan of **+2** add / **~2** change / **-1** destroy", self.report)
        self.assertEqual(self.row("dns")[0], "❓")
        self.assertIn("Did not run (ancestor error: zone).", self.report)
        self.assertIn("## ❌ Terragrunt Apply Results", self.report)
        self.assertNotIn("🚀", self.report)


class Rotation(Case):
    def drift(self, saved: dict | str, exit_code: int = 2) -> str:
        self.attempt(log({"infrastructure/mail": PLAN_ROTATION}), exit_code, results(mail="succeeded"), {"infrastructure/mail": saved})
        self.github_output.write_text("")
        self.stdout = self.run_script("drift").stdout
        return {"drift_detected=false\n": "rotation", "drift_detected=true\n": "drift"}[self.drift_output]

    def assert_drift(self, saved: dict | str, why: str) -> None:
        self.assertEqual(self.drift(saved), "drift")
        self.assertEqual(self.row("mail")[0], "⚠️")
        self.assertIn(why, self.report)

    def test_rotation_only(self) -> None:
        self.assertEqual(self.drift(plan(*ROTATION)), "rotation")
        self.assertEqual(self.row("mail"), ["🔄", "0", "2", "2", "1"])
        self.assertIn("## 🔄 No drift, but a credential rotation is due", self.report)
        self.assertIn("mail: Credential rotation only", self.stdout)
        self.assertFalse(Path((self.fake / "out-dir").read_text()).exists(), "saved plans were left behind")

    def test_rotation_in_child_modules(self) -> None:
        for prefix, suffix in (("module.credential.", '["robot"]'), ('module.credential["robot"].', ""), ("module.credential.", "")):
            with self.subTest(prefix + suffix):
                saved = plan(
                    rotating(f"{prefix}time_rotating.this{suffix}"),
                    token(f"{prefix}cloudflare_account_token.this{suffix}", replace=True),
                    item(f"{prefix}onepassword_item.this{suffix}"),
                )
                self.assertEqual(self.drift(saved), "rotation")

    def test_rotation_across_modules(self) -> None:
        saved = plan(rotating('module.credential.time_rotating.this["robot"]'), token('cloudflare_account_token.this["robot"]'))
        self.assertEqual(self.drift(saved), "rotation")

    def test_rotated_sensitive_output(self) -> None:
        outputs = {"tokens": output({"robot": SECRET, "other": SECRET}, {"other": SECRET}, {"robot": True})}
        self.assertEqual(self.drift(plan(*ROTATION, outputs=outputs)), "rotation")

    def test_replacement_forgets_what_the_provider_filled_in(self) -> None:
        address = 'module.credential.b2_application_key.this["robot"]'
        resources = [rotating('module.credential.time_rotating.this["robot"]'), key(address)]

        def configured(*attributes: str) -> dict:
            found = {"mode": "managed", "type": "b2_application_key", "name": "this", "expressions": dict.fromkeys(attributes, {})}
            return {"root_module": {"module_calls": {"credential": {"module": {"resources": [found]}}}}}

        self.assertEqual(self.drift(plan(*resources, configuration=configured("key_name"))), "rotation")
        self.assert_drift(plan(*resources, configuration=configured("key_name", "bucket_ids")), "also changes `bucket_ids`")
        self.assert_drift(plan(*resources), "also changes `bucket_ids`, `valid_duration_in_seconds`")

    def test_mixed_with_drift(self) -> None:
        dns = resource("cloudflare_dns_record.www", ["update"], {"ttl": 1}, {"ttl": 300})
        self.assert_drift(plan(*ROTATION, dns), "`cloudflare_dns_record.www` changes without a rotation being due")

    def test_known_value_changes_along_with_the_rotation(self) -> None:
        changed = mailbox('migadu_mailbox.mailbox["robot"]', {"recovery": SECRET}, {"recovery": "x"})
        self.assert_drift(plan(*ROTATION[:2], changed), "also changes `recovery`")
        changed = item('onepassword_item.mailbox["robot"]', after={"section": [{"field": [{}, {}]}]})
        self.assert_drift(plan(*ROTATION[:3], changed), "also changes `section`")

    def test_rotation_due_for_another_credential(self) -> None:
        stray = item('onepassword_item.mailbox["person"]')
        self.assert_drift(plan(*ROTATION, stray), "`onepassword_item.mailbox[\"person\"]` changes without a rotation being due")

    def test_new_or_unrelated_actions(self) -> None:
        address = 'random_password.mailbox["robot"]'
        created = resource(address, ["create"], None, {"length": 32}, {"result": True})
        self.assert_drift(plan(ROTATION[0], created), "an action a rotation does not cause (create)")
        removed = resource('migadu_mailbox.mailbox["robot"]', ["delete", "create"], {}, {}, action_reason="replace_by_triggers")
        self.assert_drift(plan(*ROTATION[:2], removed), "an action a rotation does not cause (delete/create)")
        tainted = password(address, action_reason="replace_because_tainted")
        self.assert_drift(plan(ROTATION[0], tainted), "replaced for another reason")
        moved = copy.deepcopy(ROTATION[1]) | {"previous_address": 'random_password.old["robot"]'}
        self.assert_drift(plan(ROTATION[0], moved), "is moved or imported")
        imported = resource("example_thing.this", ["no-op"], {}, {}, importing={"id": "1"})
        self.assert_drift(plan(*ROTATION, imported), "is moved or imported")

    def test_rotation_without_a_credential(self) -> None:
        self.assert_drift(plan(ROTATION[0]), "no credential rotates with it")

    def test_output_that_changes_on_its_own(self) -> None:
        outputs = {"groups": output([SECRET], [SECRET, SECRET])}
        self.assert_drift(plan(*ROTATION, outputs=outputs), "output `groups` changes on its own")

    def test_unreadable_plan(self) -> None:
        self.assert_drift(f"{SECRET} is not JSON", "could not be read")
        self.assert_drift({}, "could not be read")
        self.assert_drift(plan(), "no expired rotation")

    def test_rotation_next_to_a_unit_with_drift(self) -> None:
        units = {"infrastructure/mail": PLAN_ROTATION, "infrastructure/dns": PLAN_CHANGES}
        self.attempt(log(units), 2, results(mail="succeeded", dns="succeeded"), {"infrastructure/mail": plan(*ROTATION)})
        self.run_script("drift")
        self.assertEqual((self.row("mail")[0], self.row("dns")[0]), ("🔄", "⚠️"))
        self.assertEqual(self.drift_output, "drift_detected=true\n")


class Retries(Case):
    def test_second_attempt_leaves_no_trace_of_the_first(self) -> None:
        self.attempt(log({"infrastructure/dns": f"{PLAN_CHANGES}\nError: flaky"}), 1, results(dns="failed"))
        self.attempt(log({"infrastructure/dns": NO_CHANGES}), 0, results(dns="succeeded"))
        self.assertEqual(self.run_script("drift").returncode, 1)
        self.assertEqual(self.run_script("drift").returncode, 0)
        self.assertEqual(self.row("dns"), ["✅", "0", "0", "0", "0"])
        self.assertNotIn("flaky", (self.out / "output.log").read_text())
        self.assertEqual(self.drift_output, "drift_detected=false\n")

    def start_hanging(self) -> subprocess.Popen:
        process = subprocess.Popen(**self.command("apply"), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(process.communicate)
        deadline = time.monotonic() + 10
        while not (self.fake / "hanging").exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        return process

    def test_attempt_that_is_cut_short(self) -> None:
        self.attempt(log({"infrastructure/dns": PLAN_CHANGES}), 0, results(dns="succeeded"), hang=True)
        process = self.start_hanging()
        self.assertIn("did not finish", (self.out / "report.md").read_text())  # what a SIGKILL would leave
        process.send_signal(signal.SIGTERM)
        self.assertEqual(process.wait(timeout=20), 1)
        self.report = (self.out / "report.md").read_text()
        self.assertIn("## ❌ Terragrunt Apply Results", self.report)
        self.assertIn("cut short", self.report)
        self.assertEqual(list(self.temp.iterdir()), [])

    def test_attempt_that_outlives_its_successor(self) -> None:
        self.attempt(log({"infrastructure/dns": "Error: stale"}), 1, results(dns="failed"), hang=True)
        self.attempt(log({"infrastructure/dns": f"{NO_CHANGES}\n{APPLIED_NOTHING}"}), 0, results(dns="succeeded"))
        process = self.start_hanging()
        process.send_signal(signal.SIGTERM)
        self.assertEqual(subprocess.run(**self.command("apply"), capture_output=True).returncode, 0)
        self.assertEqual(process.wait(timeout=20), 1)
        self.report = (self.out / "report.md").read_text()
        self.assertEqual(self.row("dns")[0], "✅")
        self.assertNotIn("stale", self.report + (self.out / "output.log").read_text())


class Truncation(Case):
    def test_long_output(self) -> None:
        noise = "\n".join(f"example_thing.this[{n}]: Refreshing state... [id={n}]" for n in range(2_000))
        body = "\n".join(f'      ~ value_{n} = "ä" -> "ö"' for n in range(5_000))
        long = f"{noise}\n  # first.thing will be updated in-place\n{body}\nPlan: 0 to add, 9 to change, 0 to destroy."
        units = {"infrastructure/a": long, "infrastructure/b": long, "infrastructure/c": PLAN_CHANGES}
        self.attempt(log(units), 2, results(a="succeeded", b="succeeded", c="succeeded"))
        self.run_script("plan")
        self.assertGreater(len(self.report.encode()), 50_000, "wastes the space there is")
        self.assertEqual(self.report.count("lines omitted, see the workflow run"), 2)
        self.assertEqual(self.report.count("first.thing will be updated"), 2)
        self.assertEqual(self.report.count("Plan: 0 to add, 9 to change, 0 to destroy."), 2)
        self.assertIn('~ color = "red" -> "blue"', self.report)
        self.assertEqual(self.report.count("```"), 6)
        self.assertEqual(self.report.count("</details>"), 3)
        self.assertIn("value_2500 ", (self.out / "output.log").read_text())

    def test_long_line_and_long_output_without_units(self) -> None:
        self.attempt("x" * 200_000 + "\nlast line", 1)
        self.run_script("apply")
        self.assertIn("last line", self.report)


if __name__ == "__main__":
    unittest.main()
