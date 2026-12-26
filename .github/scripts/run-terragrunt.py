#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# ///
"""Runs Terragrunt over every unit below the current directory and reports what happened.

Usage: run-terragrunt.py <plan|drift|apply> <out-dir>

  plan   what would change
  drift  the same plan, read as "does reality still match main?"
  apply  apply everything, without asking

Output is streamed as it arrives. <out-dir> ends up holding two files, both safe to publish:

  output.log  Terragrunt's output, as redacted by OpenTofu
  report.md   what happened to each unit, short enough for a GitHub comment

The exit code is 0 only if every unit succeeded; planned changes are a success. A drift run that
succeeded also sets the step output `drift_detected` to `true` or `false`. A failed one leaves it unset.
"""

import json
import os
import re
import signal
import subprocess
import sys
import tempfile
from collections import Counter
from collections.abc import Iterator
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path

# =================================================================================================
# Outcomes
# =================================================================================================


class Outcome(Enum):
    NO_CHANGES = ("✅", "No changes")
    CHANGES = ("⚠️", "Changes")
    ROTATION = ("🔄", "Credential rotation only")
    APPLIED = ("🚀", "Applied")
    FAILED = ("❌", "Failed")
    UNKNOWN = ("❓", "Unknown")

    @property
    def icon(self) -> str:
        return self.value[0]

    @property
    def label(self) -> str:
        return self.value[1]


@dataclass
class Unit:
    name: str
    lines: list[str] = field(default_factory=list)
    # What the log says. `planned` and `applied` are the totals OpenTofu prints, `done` counts finished actions.
    planned: Counter | None = None
    applied: Counter | None = None
    done: Counter = field(default_factory=Counter)
    outputs_changed: bool = False
    no_changes: bool = False
    error: bool = False
    rotation_due: bool = False
    # What we make of it.
    outcome: Outcome = Outcome.UNKNOWN
    note: str = ""

    @property
    def display_name(self) -> str:
        return self.name.removeprefix("infrastructure/")

    @property
    def counts(self) -> Counter | None:
        """The totals to show; None if nothing trustworthy is known."""
        if self.outcome in (Outcome.CHANGES, Outcome.ROTATION):
            return self.planned or Counter()
        if self.outcome is Outcome.APPLIED:
            return self.applied
        if self.outcome is Outcome.NO_CHANGES:
            return Counter()
        return self.done or None


@dataclass
class Run:
    mode: str
    units: list[Unit]
    other_lines: list[str]  # output that belongs to no unit
    exit_code: int | None  # None if the run was cut short

    @property
    def failed(self) -> bool:
        succeeded = (0,) if self.mode == "apply" else (0, 2)
        return self.exit_code not in succeeded or self.has(Outcome.FAILED)

    @property
    def changes(self) -> bool:
        """Whether a successful plan contains anything that is not shown to be a rotation."""
        if self.has(Outcome.CHANGES):
            return True
        # Terragrunt saw changes. If no unit accounts for them, we failed to read them.
        return self.exit_code == 2 and (self.has(Outcome.UNKNOWN) or not self.has(Outcome.ROTATION))

    def has(self, outcome: Outcome) -> bool:
        return any(unit.outcome is outcome for unit in self.units)


# =================================================================================================
# Reading the log
# =================================================================================================

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
# "HH:MM:SS.mmm STDOUT [unit/path] tofu: <content>". INFO is left out: it is only `init` chatter.
UNIT_LINE_RE = re.compile(
    r"^\S+ (?:STDOUT|STDERR|WARN|ERROR) +\[(?P<unit>[^\]]+)\] (?:(?:tofu|terraform): )?(?P<content>.*)$"
)
# "│   ├── unit/path", from the tree Terragrunt prints first. A unit with several dependencies is listed repeatedly.
UNIT_TREE_RE = re.compile(r"^[│ ]*[├╰]── (?P<unit>.+)$")

PLANNED_RE = re.compile(r"(\d+) to (import|add|change|destroy|forget)")
APPLIED_RE = re.compile(r"(\d+) (import|add|change|destroy|forg)(?:ed|d|otten)\b")
DONE_RE = re.compile(r": (Import|Creation|Modifications|Destruction) complete\b")
DONE_ACTION = {"Import": "import", "Creation": "add", "Modifications": "change", "Destruction": "destroy"}
ROTATION_DUE_RE = re.compile(r"^  # (?:.+\.)?time_rotating\..+ will be created$")

# Advice about the saved plan file, which is gone by the time anybody reads it.
SAVED_PLAN_RE = re.compile(r"^(─+$|Saved the plan to:|To perform exactly these actions, run|\s*(tofu apply )?\"?/.*tfplan\"?$)")


def read_log(log: str) -> tuple[list[Unit], list[str]]:
    units: dict[str, Unit] = {}
    other_lines = []
    for raw_line in log.splitlines():
        line = ANSI_RE.sub("", raw_line)
        if match := UNIT_LINE_RE.match(line):
            unit = units.setdefault(match["unit"], Unit(match["unit"]))
            read_unit_line(unit, match["content"])
            continue
        if match := UNIT_TREE_RE.match(line):
            units.setdefault(match["unit"], Unit(match["unit"]))
        other_lines.append(line)
    return list(units.values()), other_lines


def read_unit_line(unit: Unit, line: str) -> None:
    if SAVED_PLAN_RE.match(line):
        return
    unit.lines.append(line)
    if line.startswith("Plan: "):
        unit.planned = Counter({action: int(count) for count, action in PLANNED_RE.findall(line)})
    elif line.startswith("Apply complete! "):
        totals = {action: int(count) for count, action in APPLIED_RE.findall(line)}
        unit.applied = Counter({"forget" if action == "forg" else action: n for action, n in totals.items()})
    elif line.startswith("Changes to Outputs:"):
        unit.outputs_changed = True
    elif line.startswith("No changes."):
        unit.no_changes = True
    elif line.startswith("Error: "):
        unit.error = True
    elif ROTATION_DUE_RE.match(line):
        unit.rotation_due = True
    elif match := DONE_RE.search(line):
        unit.done[DONE_ACTION[match[1]]] += 1


def judge(unit: Unit, mode: str, result: dict | None) -> None:
    """Decides a unit's outcome from its log and its entry in Terragrunt's run report, if there is one."""
    # A plan can consist of moves or outputs alone, so totals of zero do not mean "no changes".
    has_plan = unit.planned is not None or unit.outputs_changed

    failed = result["Result"] == "failed" if result else unit.error
    if failed:
        unit.outcome = Outcome.FAILED
        if mode == "apply" and unit.planned:
            unit.note = f"Stopped part-way through a plan of {describe(unit.planned)}."
    elif result and result["Result"] != "succeeded":
        cause = f": {result['Cause']}" if result.get("Reason") == "ancestor error" else ""
        unit.note = f"Did not run ({result.get('Reason') or result['Result']}{cause})."
    elif mode == "apply":
        if unit.applied is not None:
            unit.outcome = Outcome.APPLIED if has_plan else Outcome.NO_CHANGES
        elif unit.planned:
            unit.note = f"Did not finish a plan of {describe(unit.planned)}."
    elif has_plan:
        unit.outcome = Outcome.CHANGES
    elif unit.no_changes:
        unit.outcome = Outcome.NO_CHANGES


# =================================================================================================
# Recognising a due rotation
#
# A `time_rotating` that has expired is dropped from state, planned as a create, and drags along whatever
# is derived from it. The apply schedule deals with that, so it is not drift. This reads the plan as JSON
# and accepts a change only if every value it touches is unknown until the new credential exists.
# =================================================================================================

UPDATE, REPLACE = frozenset(["update"]), frozenset(["delete", "create"])
# How a rotation reaches each type of resource. Everything else is drift.
ROTATION_ACTIONS = {
    "b2_application_key": {REPLACE},
    "cloudflare_account_token": {UPDATE, REPLACE},
    "random_password": {REPLACE},
    "migadu_mailbox": {UPDATE},
    "onepassword_item": {UPDATE},
}
ROTATION_REPLACE_REASONS = {"replace_by_triggers", "replace_because_cannot_update"}
INSTANCE_KEY_RE = re.compile(r'\["((?:[^"\\]|\\.)*)"\]')


def rotation_doubts(plan: dict) -> list[str]:
    """Why a plan is more than due rotations; empty if it is nothing but. Names attributes, never their values."""
    doubts = []
    due, others = [], []
    for resource in plan["resource_changes"]:
        change = resource["change"]
        relocated = resource.get("previous_address") or change.get("importing")
        if change["actions"] in (["no-op"], ["read"]) and not relocated:
            continue
        if relocated:
            doubts.append(f"`{resource['address']}` is moved or imported")
        elif resource["type"] == "time_rotating" and change["actions"] == ["create"]:
            due.append(resource)
        else:
            others.append(resource)

    if not due:
        doubts.append("no expired rotation in the saved plan")
    for resource in others:
        address, actions = resource["address"], resource["change"]["actions"]
        if not any(same_credential(rotation, resource) for rotation in due):
            doubts.append(f"`{address}` changes without a rotation being due for it")
        elif frozenset(actions) not in ROTATION_ACTIONS.get(resource["type"], ()):
            doubts.append(f"`{address}` has an action a rotation does not cause ({'/'.join(actions)})")
        elif "delete" in actions and resource.get("action_reason") not in ROTATION_REPLACE_REASONS:
            doubts.append(f"`{address}` is replaced for another reason ({resource.get('action_reason')})")
        elif attributes := unexplained_attributes(plan, resource):
            doubts.append(f"`{address}` also changes {', '.join(f'`{name}`' for name in attributes)}")

    for rotation in due:
        if not any(same_credential(rotation, resource) for resource in others):
            doubts.append(f"`{rotation['address']}` is created, but no credential rotates with it")

    for name, change in plan.get("output_changes", {}).items():
        if change["actions"] == ["no-op"]:
            continue
        if change["actions"] != ["update"] or list(known_changes(change)):
            doubts.append(f"output `{name}` changes on its own")
    return doubts


def same_credential(rotation: dict, resource: dict) -> bool:
    """Compares `for_each` keys, wherever in the address they are, because modules may hold either side."""
    rotation_keys = set(INSTANCE_KEY_RE.findall(rotation["address"]))
    keys = set(INSTANCE_KEY_RE.findall(resource["address"]))
    if rotation_keys:
        return rotation_keys <= keys
    return not keys and rotation.get("module_address") == resource.get("module_address")


def unexplained_attributes(plan: dict, resource: dict) -> list[str]:
    change = resource["change"]
    changed = {path[0] if path else "everything" for path in known_changes(change)}
    if "delete" in change["actions"]:
        # A replacement forgets values that the provider had filled in and the configuration does not set.
        configured = configured_attributes(plan, resource)
        after = change["after"] or {}
        changed = {name for name in changed if configured is None or name in configured or after.get(name) is not None}
    return sorted(changed)


def configured_attributes(plan: dict, resource: dict) -> set[str] | None:
    """The attributes that the configuration sets on a resource; None if it cannot be found."""
    module_path = re.sub(r"\[\d+\]", "", INSTANCE_KEY_RE.sub("", resource.get("module_address", "")))
    module = plan.get("configuration", {}).get("root_module", {})
    for name in module_path.split(".")[1::2]:
        module = module.get("module_calls", {}).get(name, {}).get("module", {})
    for candidate in module.get("resources", []):
        if all(candidate.get(key) == resource.get(key) for key in ("mode", "type", "name")):
            return set(candidate.get("expressions", {}))
    return None


def known_changes(change: dict) -> Iterator[tuple]:
    """Yields the path of every value that changes to something already known at plan time."""

    def walk(before: object, after: object, unknown: object, path: tuple) -> Iterator[tuple]:
        if unknown is True:
            return
        if isinstance(before, dict) and isinstance(after, dict):
            unknown = unknown if isinstance(unknown, dict) else {}
            for key in before.keys() | after.keys() | unknown.keys():
                yield from walk(before.get(key), after.get(key), unknown.get(key), (*path, key))
        elif isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
            unknown = unknown if isinstance(unknown, list) and len(unknown) == len(after) else [None] * len(after)
            for index, values in enumerate(zip(before, after, unknown)):
                yield from walk(*values, (*path, index))
        elif before != after or unknown:
            yield path

    return walk(change["before"], change["after"], change.get("after_unknown"), ())


def inspect_rotation(unit: Unit, plan_file: Path) -> None:
    """Downgrades a unit from "changes" to "rotation only" if its saved plan proves it."""
    # The JSON holds secrets in plain text: it stays in memory, and neither it nor a parse error is ever printed.
    command = ["terragrunt", "run", "--no-color", "--working-dir", unit.name, "--", "show", "-json", str(plan_file)]
    try:
        shown = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=120, check=True)
        doubts = rotation_doubts(json.loads(shown.stdout))
    except (subprocess.SubprocessError, OSError, ValueError, KeyError, TypeError, AttributeError):
        doubts = ["the saved plan could not be read"]
    if doubts:
        more = f"; and {len(doubts) - 5} more" if len(doubts) > 5 else ""
        unit.note = f"A rotation is due, but that does not explain everything: {'; '.join(doubts[:5])}{more}."
    else:
        unit.outcome = Outcome.ROTATION


# =================================================================================================
# Report
# =================================================================================================

# GitHub rejects bodies over 65,536 characters. Counting bytes and leaving headroom keeps us clear of it.
REPORT_LIMIT = 60_000
LINE_LIMIT = 1_000
NOISE_RE = re.compile(r": (Refreshing state\.\.\.|Reading\.\.\.|Still reading\.\.\.|Read complete after)")


def size(text: str) -> int:
    return len(text.encode())


def describe(counts: Counter) -> str:
    text = f"**+{counts['add']}** add / **~{counts['change']}** change / **-{counts['destroy']}** destroy"
    return text + "".join(f" / **{counts[action]}** {action}" for action in ("import", "forget") if counts[action])


def clip(lines: list[str], budget: int) -> str:
    """Fits lines into a budget: refresh noise goes first, then the middle. Totals and errors are at the end."""
    text = "\n".join(lines)
    if size(text) <= budget:
        return text
    lines = [line if len(line) <= LINE_LIMIT else f"{line[:LINE_LIMIT]}…" for line in lines if not NOISE_RE.search(line)]
    text = "\n".join(lines)
    if size(text) <= budget:
        return text

    def fitting(candidates: list[str], room: int) -> int:
        for count, line in enumerate(candidates):
            room -= size(line) + 1
            if room < 0:
                return count
        return len(candidates)

    budget -= 100  # for the marker
    head = fitting(lines, budget // 3)
    tail = fitting(lines[head:][::-1], budget - budget // 3)
    omitted = len(lines) - head - tail
    return "\n".join([*lines[:head], f"… {omitted} lines omitted, see the workflow run …", *lines[len(lines) - tail :]])


def fair_shares(sizes: list[int], budget: int) -> list[int]:
    """Splits a budget so that small outputs stay whole and the large ones share the rest equally."""
    shares = [0] * len(sizes)
    for position, index in enumerate(sorted(range(len(sizes)), key=sizes.__getitem__)):
        shares[index] = min(sizes[index], budget // (len(sizes) - position))
        budget -= shares[index]
    return shares


def title(run: Run) -> str:
    env = os.environ
    link = ""
    if "GITHUB_RUN_ID" in env:
        url = f"{env['GITHUB_SERVER_URL']}/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}"
        link = f"\n\n> Workflow run [#{env['GITHUB_RUN_NUMBER']}]({url})"
    if run.mode == "apply":
        return f"## {'❌' if run.failed else '✅'} Terragrunt Apply Results{link}"
    if run.mode == "plan":
        return f"## {'❌' if run.failed else '🤖'} Terragrunt Plan Results{link}"
    if run.failed:
        return f"## ❌ Drift check failed{link}"
    if run.changes:
        return f"## ⚠️ Drift detected{link}"
    if run.has(Outcome.ROTATION):
        return f"## 🔄 No drift, but a credential rotation is due{link}\n\nThe next scheduled apply takes care of it."
    return f"## ✅ No drift{link}"


def render(run: Run) -> str:
    parts = [title(run)]
    if run.exit_code is None:
        parts.append("The run was cut short, so this report is incomplete.")

    if run.units:
        rows = ["| Unit | Status | Import | +Add | ~Change | -Destroy |", "|------|:------:|-----:|-----:|--------:|---------:|"]
        for unit in run.units:
            counts = unit.counts
            cells = ["-"] * 4 if counts is None else [str(counts[key]) for key in ("import", "add", "change", "destroy")]
            rows.append(f"| `{unit.display_name}` | {unit.outcome.icon} | {' | '.join(cells)} |")
        parts.append("\n".join(rows))

    # Each section is what goes above the output, and the output.
    sections = []
    for unit in run.units:
        if unit.outcome is Outcome.NO_CHANGES:
            continue
        status = f"**Status:** {unit.outcome.icon} {unit.outcome.label}"
        if unit.counts is not None:
            status += f" — {describe(unit.counts)}"
        notes = f"\n\n{unit.note}" if unit.note else ""
        sections.append((f"### `{unit.display_name}`\n\n{status}{notes}", unit.lines))
    if not run.units or (run.failed and not run.has(Outcome.FAILED)):
        # The failure is not in any unit's output, so show what is left.
        sections.append(("### Terragrunt", run.other_lines))

    def assemble(outputs: list[str]) -> str:
        blocks = []
        for (heading, _), output in zip(sections, outputs):
            fence = "`" * max(3, 1 + max(map(len, re.findall("`+", output)), default=0))
            summary = "Apply" if run.mode == "apply" else "Plan"
            block = f"<details>\n<summary>{summary} output</summary>\n\n{fence}hcl\n{output}\n{fence}\n\n</details>"
            blocks.append(f"{heading}\n\n{block}" if output else heading)
        return "\n\n".join([*parts, *blocks]) + "\n"

    room = REPORT_LIMIT - size(assemble([" "] * len(sections)))
    shares = fair_shares([size("\n".join(lines)) for _, lines in sections], max(room, 0))
    return assemble([clip(lines, share) for (_, lines), share in zip(sections, shares)])


# =================================================================================================
# Running
# =================================================================================================


def stream(command: list[str], log_path: Path) -> int | None:
    """Runs a command, copying its output to stdout and to a file. Returns None if we were told to stop."""
    interrupted = False

    def interrupt(*_: object) -> None:
        # Ctrl-C and the retry action signal the whole process tree. OpenTofu then winds down cleanly, but only
        # if somebody keeps reading its output, so stay until it is done. Do not pass the signal on: a second
        # one makes it quit without saving state.
        nonlocal interrupted
        interrupted = True

    for signum in (signal.SIGINT, signal.SIGTERM):
        signal.signal(signum, interrupt)

    with log_path.open("wb") as log:
        # Raw chunks rather than lines, so that a prompt without a line break is shown too.
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        while chunk := os.read(process.stdout.fileno(), 65536):
            log.write(chunk)
            log.flush()
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
        exit_code = process.wait()
    return None if interrupted else exit_code


def read_results(report_file: Path, units: list[Unit]) -> dict[str, dict]:
    try:
        results = {entry["Name"]: entry for entry in json.loads(report_file.read_text())}
    except (OSError, ValueError):
        return {}  # Terragrunt did not get far enough to write it
    if len(units) == len(results) == 1:
        return {units[0].name: next(iter(results.values()))}  # run inside a unit, the log calls it "."
    return results


def execute(mode: str, out_dir: Path) -> int:
    out_dir.mkdir(parents=True, exist_ok=True)
    log_path, report_path = out_dir / "output.log", out_dir / "report.md"

    # Start clean, so that a retry never inherits the previous attempt's output. If we get killed, this stays.
    log_path.unlink(missing_ok=True)
    log_path.touch()
    log_id = log_path.stat().st_ino
    report_path.write_text(render(Run(mode, [], ["The run did not finish."], None)))

    # Saved plans contain secrets in plain text. The directory is private and goes away with this block.
    with tempfile.TemporaryDirectory(prefix="terragrunt-") as temp:
        plans, results_file = Path(temp, "plans"), Path(temp, "results.json")
        command = ["terragrunt", "run", "--all", "--no-color", "--report-file", str(results_file)]
        if mode == "apply":
            command += ["--", "apply", "-auto-approve"]
        else:
            command += ["--out-dir", str(plans), "--", "plan", "--detailed-exitcode"]
        exit_code = stream(command, log_path)

        if log_path.stat().st_ino != log_id:
            print("Another attempt has taken over, discarding this one.", file=sys.stderr)
            return 1

        units, other_lines = read_log(log_path.read_text(errors="replace"))
        results = read_results(results_file, units)
        for unit in units:
            judge(unit, mode, results.get(unit.name))
            if unit.outcome is Outcome.CHANGES and unit.rotation_due and exit_code is not None:
                inspect_rotation(unit, plans / unit.name / "tfplan.tfplan")

    run = Run(mode, units, other_lines, exit_code)
    report_path.write_text(render(run))

    print("\nOutcome per unit:")
    for unit in units:
        print(f"  {unit.outcome.icon} {unit.display_name}: {unit.outcome.label}{f' - {unit.note}' if unit.note else ''}")
    if run.failed:
        print(f"Terragrunt {mode} failed (exit code {exit_code}).", file=sys.stderr)
        return exit_code if exit_code not in (None, 0, 2) else 1
    if mode == "drift":
        drift = str(run.changes).lower()
        print(f"Drift detected: {drift}")
        if output_file := os.environ.get("GITHUB_OUTPUT"):
            with open(output_file, "a") as file:
                file.write(f"drift_detected={drift}\n")
    return 0


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[1] not in ("plan", "drift", "apply"):
        print(__doc__, file=sys.stderr)
        return 64
    return execute(sys.argv[1], Path(sys.argv[2]))


if __name__ == "__main__":
    sys.exit(main())
