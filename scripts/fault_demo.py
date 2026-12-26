#!/usr/bin/env python3
"""Prove that a broken design turns the regression red.

Copies the repository, plants one RTL bug per design and runs that suite. The
regression must fail, and at least one failure group must match the expected
symptom. The designs in this repository are not modified.
"""
import re, shutil, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from regress import runner

FAULTS = [
    ("spi", "designs/spi/rtl/spi_master.sv", "rx_shift <= {rx_shift[DATA_W-2:0], miso};",
     "rx_shift <= {miso, rx_shift[DATA_W-1:1]};", "receive shift register fills from the wrong end",
     r"master_d4|loop_d4_t8_s4", r"got|mismatch"),
    ("axi4lite", "designs/axi4lite/rtl/axi_lite_regs.sv", "if (strobe_buffer[lane])", "if (|strobe_buffer)",
     "byte strobes ignored", r"regression", r"read|data|expected"),
    ("router", "designs/router/rtl/axis_ingress_voq.sv", "if (new_drop) used_next = used_next & ~cur_mask;", ";",
     "buffer slots of a dropped packet never freed", r"^voq_(smoke|error|lossy)", r"slots in use"),
]

if __name__ == "__main__":
    out = ROOT / "build" / "fault_demo"
    if out.exists():
        sys.exit(f"{out} exists; move it away first")
    failed = False
    for suite, path, old, new, what, match, symptom in FAULTS:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "repo"
            shutil.copytree(ROOT, root, ignore=shutil.ignore_patterns("build", ".git", ".venv", "third_party"))
            (root / "third_party").symlink_to(ROOT / "third_party")
            text = (root / path).read_text()
            if text.count(old) != 1:
                sys.exit(f"{path}: fault pattern found {text.count(old)} times")
            (root / path).write_text(text.replace(old, new))
            cases, builds = runner.load_suites([suite], [1, 2])
            cases = [c for c in cases if re.search(match, c["name"]) and c["expect"] == "PASS"]
            rc = runner.run_all(cases, root, out / suite, 2, 300, builds)
        groups = runner.read(out / suite / "summary.json")["failure_groups"].values()
        hits = [g for g in groups if re.search(symptom, g["sample"])]
        ok = rc != 0 and bool(hits)
        failed |= not ok
        print(f"{'DETECTED' if ok else 'MISSED'}  {suite}: {what}")
        for g in hits[:1]:
            print(f"          {g['category']} in {len(g['cases'])}/{len(cases)} runs: {g['sample'][:110]}")
    sys.exit(failed)
