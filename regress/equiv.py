"""Search for any input sequence that tells a planted bug from the original.

Both versions get the same inputs, start in reset, and a SAT solver looks for a
clock where an output differs. "no difference in N clocks" is a bounded result
at the small parameters below, not a proof for all time. It says a missed bug is
probably harmless and still has to be reviewed by a person.
"""
import os, re, shutil, subprocess, tempfile
from pathlib import Path
from . import automut

# module: (parameters, clocks, defines)
SETUP = {
    "spi_master": ("-set DATA_W 2 -set CLK_DIV 2 -set CS_SETUP 2 -set CS_HOLD 2 -set CS_IDLE 2", 40, ""),
    "spi_slave": ("-set DATA_W 3", 40, ""),
    "axi_lite_regs": ("", 12, ""),
    "axi_lite_peripheral": ("", 12, ""),
    "axis_ingress_voq": ("-set N 2 -set DEST_W 2 -set DATA_W 8 -set QOS_W 1 -set DEPTH 4 -set MAX_BEATS 3", 12, ""),
    "axis_ingress": ("-set N 2 -set DEST_W 2 -set DATA_W 8 -set QOS_W 1 -set DEPTH 4 -set DESC_DEPTH 2 -set MAX_BEATS 3", 12, ""),
    "qos_arbiter": ("-set N 2 -set QOS_W 1 -set STARVE_LIMIT 2", 14, ""),
}


def _plain(text):
    """Two constructs the Yosys frontend lacks, rewritten the same way in both versions."""
    text = re.sub(r"\breturn (addr[^;]*;)", r"mapped = \1", text)
    return re.sub(r"registers <= '\{default: '0\};", "begin registers[0]<=0; registers[1]<=0; registers[2]<=0; registers[3]<=0; end", text)


def compare(text, bug, helper=None, timeout=100):
    yosys = os.environ.get("YOSYS") or shutil.which("yowasp-yosys") or shutil.which("yosys")
    top = bug["module"]
    if not yosys or top not in SETUP:
        return "not compared"
    params, clocks, defines = SETUP[top]
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / "gold.sv").write_text(_plain(text))
        (tmp / "gate.sv").write_text(_plain(automut.single(text, bug)))
        if helper:
            (tmp / "helper.sv").write_text(Path(helper).read_text())
        script = ""
        for v in ("gold", "gate"):
            script += (f"read_verilog -sv {defines} {'helper.sv' if helper else ''} {v}.sv\n" + (f"chparam {params} {top}\n" if params else "")
                       + f"hierarchy -top {top}\nproc\nflatten\nmemory -nomap\nmemory_map\nopt -full\nasync2sync\nrename {top} {v}\ndesign -stash {v}\ndesign -reset\n")
        reset = " ".join(f"-set-at {i} in_rst_n 0" for i in range(1, 5))
        script += ("design -copy-from gold -as gold gold\ndesign -copy-from gate -as gate gate\nmiter -equiv -flatten -make_outputs gold gate miter\n"
                   f"hierarchy -top miter\nopt -full\nsat -tempinduct-baseonly -prove trigger 0 {reset} -seq 4 -maxsteps {clocks} -timeout {timeout} miter\n")
        (tmp / "run.ys").write_text(script)
        p = subprocess.run([yosys, "run.ys"], cwd=tmp, capture_output=True, text=True)
    log = p.stdout + p.stderr
    if "Reached maximum number of time steps" in log:
        return f"no difference in {clocks} clocks"
    if "proof did fail" in log or ("base case" in log.lower() and "fail" in log.lower()):
        return "OUTPUTS DIFFER"
    return "undecided: " + " ".join(log.split())[-120:]
