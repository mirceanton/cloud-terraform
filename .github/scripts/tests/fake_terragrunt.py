#!/usr/bin/env python3
"""Stands in for terragrunt. Replays the attempts that a test wrote to $FAKE_TERRAGRUNT, one per run."""

import json
import os
import sys
import time
from pathlib import Path

args = sys.argv[1:]
home = Path(os.environ["FAKE_TERRAGRUNT"])

if "show" in args:
    print(Path(args[-1]).read_text())
    sys.exit()

path = min(home.glob("attempt-*.json"))
attempt = json.loads(path.read_text())
path.unlink()

(home / "args.json").write_text(json.dumps(args))
print(attempt["log"], flush=True)

if attempt["hang"]:
    (home / "hanging").touch()
    time.sleep(3)

if attempt["results"] is not None:
    Path(args[args.index("--report-file") + 1]).write_text(json.dumps(attempt["results"]))
if "--out-dir" in args:
    out_dir = Path(args[args.index("--out-dir") + 1])
    (home / "out-dir").write_text(str(out_dir))
    for unit, plan in attempt["plans"].items():
        path = out_dir / unit / "tfplan.tfplan"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(plan if isinstance(plan, str) else json.dumps(plan))
sys.exit(attempt["exit_code"])
