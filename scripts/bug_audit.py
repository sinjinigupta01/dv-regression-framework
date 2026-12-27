#!/usr/bin/env python3
"""Plant every simple RTL bug, one at a time, and list the ones no test notices.

Hand-picked bugs only show that a bench catches what its author thought of. Here
regress/automut.py makes a wrong version of every assignment and condition. All
versions are compiled into one simulator and picked with +mut=<n>. A bug that
every test passes is a survivor: a hole in the bench, or a change that cannot
alter the outputs. The second kind is listed with its reason in
audit/accepted.json; any other survivor makes this script fail.

  python3 scripts/bug_audit.py                      # all targets
  python3 scripts/bug_audit.py --target spi_slave --prove
"""
import argparse, json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from regress import automut

SPI, AXI, ROUTER = (ROOT / "designs" / d for d in ("spi", "axi4lite", "router"))
UVM = ROOT / "third_party/uvm/src"
ACCEPTED = ROOT / "audit/accepted.json"
WARN = ["-Wno-fatal", "-Wno-lint", "-Wno-style", "--timescale", "1ns/1ps"]


def sh(cmd, cwd, timeout=120):
    env = dict(os.environ)
    env.setdefault("VERILATOR_SOLVER", "z3 --in")
    try:
        p = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env, capture_output=True, text=True, errors="replace", timeout=timeout)
        return p.returncode, p.stdout + p.stderr
    except subprocess.TimeoutExpired:
        return -1, "TIMEOUT"


# ---------------------------------------------------------------- verdicts
def native(rc, log):
    return rc == 0 and re.search(r"^PASS: [1-9]\d* transfers, 0 errors$", log, re.M) and not re.search(r"^(FAIL|ERROR|FATAL)", log, re.M)

def uvm(rc, log):
    return rc == 0 and all(re.search(rf"^UVM_{s}\s*:\s*0\s*$", log, re.M) for s in ("ERROR", "FATAL"))

def printed(*texts):
    return lambda rc, log: rc == 0 and all(t in log for t in texts)


# ---------------------------------------------------------------- targets
def icarus(work, src, top, params, tag):
    out = work / tag
    rc, log = sh(["iverilog", "-g2012", "-s", top, *[f"-P{top}.{k}={v}" for k, v in params.items()], "-o", out, *src], work)
    if rc:
        raise SystemExit(f"{tag} does not compile:\n{log[-2000:]}")
    return out

def verilate(work, src, top, tag, *extra):
    d = work / tag
    rc, log = sh(["verilator", "--binary", "--timing", "--assert", "-j", os.cpu_count(), *WARN, *extra, *src, "--top", top,
                  "-CFLAGS", "-O1 -fcoroutines -std=c++20", "--Mdir", d, "-o", "sim"], work, 3600)
    if rc:
        raise SystemExit(f"{tag} does not compile:\n{log[-2000:]}")
    return d / "sim"

def uvm_args():
    return "+define+UVM_NO_DPI", f"+incdir+{UVM}", UVM / "uvm_pkg.sv"

def spi_runs(work, f, benches):
    """f maps a module name to the file to compile: original or with bugs."""
    tb, runs = SPI / "tb", []
    reset, master, slave = f["reset_sync"], f["spi_master"], f["spi_slave"]
    if "slave" in benches:
        for w in (8, 2, 13):
            sim = icarus(work, [reset, slave, tb / "tb_spi_slave.sv"], "tb_spi_slave", dict(DATA_W=w), f"slave_w{w}")
            runs += [(f"slave w{w} seed {s}", ["vvp", "-n", sim, f"+seed={s}"], native) for s in (1, 2)]
    if "master" in benches:
        for c in ((3, 8, 2, 5, 1, 1), (4, 8, 4, 4, 4, 0), (2, 8, 1, 1, 1, 0), (5, 8, 7, 3, 9, 0), (8, 16, 1, 8, 2, 0), (7, 12, 3, 1, 6, 0), (2, 2, 4, 4, 4, 0)):
            p = dict(zip(("CLK_DIV", "DATA_W", "CS_SETUP", "CS_HOLD", "CS_IDLE", "RX_INDEXED"), c))
            sim = icarus(work, [reset, master, tb / "spi_protocol_checker.sv", tb / "spi_master_model.sv", tb / "tb_spi_master.sv"],
                         "tb_spi_master", p, "master_" + "_".join(map(str, c)))
            runs.append((f"master {c}", ["vvp", "-n", sim], native))
    for div, t, su, h, w in ((4, 8, 4, 4, 8), (2, 4, 3, 1, 16), (17, 50, 17, 4, 8)):
        sim = icarus(work, [reset, master, slave, tb / "spi_protocol_checker.sv", tb / "tb_spi_loopback.sv"], "tb_spi_loopback",
                     dict(CLK_DIV=div, T_SCLK=t, CS_SETUP=su, CS_HOLD=h, DATA_W=w), f"loop_{div}_{t}")
        runs += [(f"loopback {div}/{t} seed {s}", ["vvp", "-n", sim, f"+seed={s}"], native) for s in (1, 2)]
    return runs

def regs_runs(work, f):
    sim = verilate(work, [AXI / "tb/axi_lite_if.sv", f["axi_lite_regs"], AXI / "tb/axi_lite_pkg.sv", AXI / "tb/uvm/axi_duplex_pkg.sv",
                          AXI / "tb/tb_top.sv"], "tb_top", "uvm", *uvm_args(), f"+incdir+{AXI}")
    return [(f"{t} seed {s}", [sim, f"+UVM_TESTNAME={t}", f"+verilator+seed+{s}"], uvm)
            for t, s in (("axi_duplex_test", 1), ("axi_duplex_test", 2), ("axi_regression_test", 1))]

def peripheral_runs(work, f):
    sim = verilate(work, [f["axi_lite_peripheral"], AXI / "tb/stress_top.sv"], "stress_top", "stress")
    return [(f"stress seed {s}", [sim, f"+verilator+seed+{s}", f"+CASE={s}", "+verilator+rand+reset+2"],
             printed("SATURATION_PASS", f"STRESS_PASS {s} 1024 1024")) for s in (1, 2, 101)]

def wrapper_runs(work, f):
    src = [f["axi_spi"], f["axi_lite_peripheral"], SPI / "rtl/reset_sync.sv", SPI / "rtl/spi_master.sv", AXI / "tb/spi_loop.sv"]
    need = ["SPI_PASS", "FIFO_PASS", *(f"ECHO_PASS mode={m} frames=8 simultaneous=4" for m in range(4))]
    return [(f"AXI to SPI loop, RX_INDEXED={x}", [verilate(work, src, "spi_loop", f"loop{x}", "-DAXI_SPI", f"-GRX_INDEXED={x}")], printed(*need))
            for x in (0, 1)]

TESTS = ["reset", "reset_order", "error", "lossy", "mode_switch", "random", "sideband", "qos_order", "starvation", "smoke", "perf", "hol"]

def router_runs(work, f, voq):
    src = [f[m] for m in ("axis_ingress", "axis_ingress_voq", "qos_arbiter", "axis_egress", "axis_router")]
    src += [ROUTER / "sva" / s for s in ("axis_protocol_sva.sv", "ingress_checker.sv", "voq_buffer_sva.sv", "arbiter_checker.sv")]
    src += [ROUTER / "tb" / t for t in ("router_ifs.sv", "router_pkg.sv", "tb_top.sv")]
    sim = verilate(work, src, "tb_top", "uvm", *uvm_args(), f"+incdir+{ROUTER / 'tb'}", f"-GVOQ={voq}")
    return [(f"{t}_test", [sim, f"+UVM_TESTNAME={t}_test", "+verilator+seed+1", "+verilator+rand+reset+2", "+UVM_MAX_QUIT_COUNT=3"], uvm) for t in TESTS]


ROUTER_RTL = {m: ROUTER / f"rtl/{m}.sv" for m in ("axis_ingress", "axis_ingress_voq", "qos_arbiter", "axis_egress", "axis_router")}
SPI_RTL = {m: SPI / f"rtl/{m}.sv" for m in ("reset_sync", "spi_master", "spi_slave")}
PERIPHERAL = AXI / "rtl/axi_lite_peripheral.sv"
# name: (modules that get bugs, all RTL files, function that builds the runs, macro)
TARGETS = {
    "reset_sync":          (["reset_sync"], SPI_RTL, lambda w, f: spi_runs(w, f, ("slave", "master")), None),
    "spi_master":          (["spi_master"], SPI_RTL, lambda w, f: spi_runs(w, f, ("master",)), None),
    "spi_slave":           (["spi_slave"], SPI_RTL, lambda w, f: spi_runs(w, f, ("slave",)), None),
    "axi_lite_regs":       (["axi_lite_regs"], {"axi_lite_regs": AXI / "rtl/axi_lite_regs.sv"}, regs_runs, None),
    "axi_lite_peripheral": (["axi_lite_peripheral"], {"axi_lite_peripheral": PERIPHERAL}, peripheral_runs, None),
    "axi_spi":             (["axi_spi", "axi_lite_peripheral"], {"axi_spi": AXI / "rtl/axi_spi.sv", "axi_lite_peripheral": PERIPHERAL}, wrapper_runs, "AXI_SPI"),
    "router_voq":          (["axis_ingress_voq", "qos_arbiter", "axis_egress", "axis_router"], ROUTER_RTL, lambda w, f: router_runs(w, f, 1), None),
    "router_single":       (["axis_ingress"], ROUTER_RTL, lambda w, f: router_runs(w, f, 0), None),
}


HELPER = {"spi_master": SPI_RTL["reset_sync"], "spi_slave": SPI_RTL["reset_sync"], "axis_egress": ROUTER_RTL["qos_arbiter"]}


def inside(text, macro):
    """Line numbers between `ifdef macro and `endif."""
    lines, on = set(), False
    for n, line in enumerate(text.split("\n")):
        if line.strip().startswith("`ifdef"):
            on = line.split()[1] == macro
        elif line.strip().startswith("`endif"):
            on = False
        elif on:
            lines.add(n)
    return lines


def plant(name, work, shard):
    """Write the RTL with all bugs built in. Returns (bugs, module -> file)."""
    modules, rtl, _, macro = TARGETS[name]
    files, bugs = dict(rtl), []
    support = [SPI_RTL["reset_sync"], SPI_RTL["spi_master"]] if name == "axi_spi" else []
    for module in modules:
        text = rtl[module].read_text()
        guarded = inside(text, "AXI_SPI")
        found = automut.collect(text)
        if module == "axi_lite_peripheral":        # the wrapper-only lines are dead code on their own
            found = [b for b in found if (b["line"] in guarded) == (macro == "AXI_SPI")]

        def compiles(k):
            one = work / f"one_{module}_{k}.sv"
            one.write_text(automut.single(text, found[k]))
            src = [one if m == module else p for m, p in rtl.items()] + support
            if name.startswith("spi") or name == "reset_sync":
                src = [one] + ([rtl["reset_sync"]] if module != "reset_sync" else [])
            rc, _ = sh(["verilator", "--lint-only", *WARN, *([f"-D{macro}"] if macro else []),
                        *(["--top", "axis_router", f"-GVOQ={int(name == 'router_voq')}"] if name.startswith("router") else ["--top", name]), *src], work)
            one.unlink()
            return rc == 0
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            ok = list(pool.map(compiles, range(len(found))))
        legal = [b for b, good in zip(found, ok) if good]
        if not legal:
            raise SystemExit(f"{module}: no bug compiles, so the audit would prove nothing")
        for b in legal:
            b.update(id=len(bugs) + 1, module=module, source=text.split("\n")[b["line"]].strip())
            bugs.append(b)
        files[module] = work / f"{module}.sv"
        files[module].write_text(automut.merge(text, legal))
    i, n = shard
    return [b for b in bugs if b["id"] % n == i], files


def key(b):
    return " | ".join((b["module"], b["source"], b["old"], b["new"]))


def audit(name, out, shard, prove):
    work = out / name
    work.mkdir(parents=True)
    (work / "build").mkdir()
    bugs, files = plant(name, work, shard)
    print(f"{name}: {len(bugs)} bugs planted, building ...", flush=True)
    runs = TARGETS[name][2](work, files)
    for label, cmd, ok in runs:
        rc, log = sh(cmd, work)
        if not ok(rc, log):
            raise SystemExit(f"{name}: the correct design fails '{label}':\n{log[-2000:]}")

    def judge(b):
        for label, cmd, ok in runs:
            if not ok(*sh([*cmd, f"+mut={b['id']}"], work)):
                return label
        return None
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for b, hit in zip(bugs, pool.map(judge, bugs)):
            b["caught_by"] = hit
    accepted = json.loads(ACCEPTED.read_text()) if ACCEPTED.exists() else {}
    alive = [b for b in bugs if not b["caught_by"]]
    new = [b for b in alive if key(b) not in accepted]
    for b in alive:
        b["accepted"] = accepted.get(key(b))
    print(f"{name}: {len(bugs)} planted, {len(bugs) - len(alive)} caught, {len(alive) - len(new)} harmless (reviewed), {len(new)} UNEXPLAINED", flush=True)
    for b in new:
        if prove:
            from regress.equiv import compare
            rtl = TARGETS[name][1]
            b["proof"] = compare(rtl[b["module"]].read_text(), b, HELPER.get(b["module"]))
        print(f"   {b['module']}.sv:{b['line'] + 1}  {b['old']}  ->  {b['new']}  [{b['what']}]  {b.get('proof', '')}", flush=True)
    return bugs, new


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--target", nargs="+", choices=TARGETS, default=list(TARGETS))
    ap.add_argument("--out", type=Path, default=ROOT / "build/audit")
    ap.add_argument("--shard", default="0/1", help="i/n: only every n-th bug, starting at i")
    ap.add_argument("--prove", action="store_true", help="compare unexplained survivors with the original (needs Yosys)")
    a = ap.parse_args()
    if a.out.exists():
        sys.exit(f"{a.out} exists; choose another --out")
    out = a.out.resolve()
    shard = tuple(map(int, a.shard.split("/")))
    everything, unexplained = [], []
    for target in a.target:
        bugs, new = audit(target, out, shard, a.prove)
        everything += [dict(b, target=target) for b in bugs]
        unexplained += new
        (out / "bugs.json").write_text(json.dumps(everything, indent=1))
    rows = ["| Target | Bugs planted | Caught | Harmless (reviewed) | Unexplained |", "|---|---:|---:|---:|---:|"]
    for t in a.target:
        mine = [b for b in everything if b["target"] == t]
        rows.append(f"| {t} | {len(mine)} | {sum(bool(b['caught_by']) for b in mine)} | {sum(bool(b.get('accepted')) for b in mine)} | "
                    f"{sum(not b['caught_by'] and not b.get('accepted') for b in mine)} |")
    (out / "report.md").write_text("\n".join(rows) + "\n")
    print("\n".join(rows))
    sys.exit(bool(unexplained))
