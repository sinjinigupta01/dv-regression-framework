"""Search for any input sequence that tells a planted bug from the original.

Both versions get the same inputs, start in reset, and a SAT solver looks for a
clock where an output differs. "no difference in N clocks" is a bounded result
at the small parameters below, not a proof for all time. It says a missed bug is
probably harmless and still has to be reviewed by a person.
"""
import os, re, shutil, subprocess, tempfile
from pathlib import Path
from . import automut

# Data pins mean nothing while their valid is low, and the router never pops an
# empty queue. These shells hide the first and rule out the second.
_INGRESS = """
module shell #(parameter N = 2) (
  input logic clk, rst_n, cfg_lossy, s_tvalid, s_tlast, input logic [7:0] s_tdata, input logic s_tkeep,
  input logic [1:0] s_tdest, input logic s_tuser, input logic [1:0] pop,
  output logic s_tready, output logic [1:0] head_valid, q, k, l, output logic [15:0] d, output logic evt_valid, output logic [1:0] code);
  logic [1:0] head_qos, rd_keep, rd_last, evt_code; logic [15:0] rd_data;
  TOP #(.N(2), .DATA_W(8), .DEST_W(2), .QOS_W(1), .DEPTH(4), .MAX_BEATS(3)EXTRA) u (.clk(clk), .rst_n(rst_n), .cfg_lossy(cfg_lossy),
    .s_tvalid(s_tvalid), .s_tready(s_tready), .s_tdata(s_tdata), .s_tkeep(s_tkeep), .s_tlast(s_tlast), .s_tdest(s_tdest), .s_tuser(s_tuser),
    .head_valid(head_valid), .head_qos(head_qos), .rd_data(rd_data), .rd_keep(rd_keep), .rd_last(rd_last), .rd_pop(pop & head_valid),
    .evt_valid(evt_valid), .evt_code(evt_code));
  assign q = head_qos & head_valid; assign k = rd_keep & head_valid; assign l = rd_last & head_valid;
  assign d = rd_data & {{8{head_valid[1]}}, {8{head_valid[0]}}}; assign code = evt_code & {2{evt_valid}};
endmodule
"""
SHELLS = {
    "axis_ingress_voq": _INGRESS.replace("TOP", "axis_ingress_voq").replace("EXTRA", ""),
    "axis_ingress": _INGRESS.replace("TOP", "axis_ingress").replace("EXTRA", ", .DESC_DEPTH(2)"),
    "qos_arbiter": """
module shell (input logic clk, rst_n, en, input logic [3:0] req, input logic [3:0] qos, output logic gnt_valid, output logic [1:0] idx);
  logic [1:0] gnt_idx;
  qos_arbiter #(.N(4), .QOS_W(1), .STARVE_LIMIT(4)) u (.clk(clk), .rst_n(rst_n), .en(en), .req(req), .qos(qos), .gnt_valid(gnt_valid), .gnt_idx(gnt_idx));
  assign idx = gnt_idx & {2{gnt_valid}};
endmodule
""",
    "axis_egress": """
module shell (input logic clk, rst_n, m_tready, input logic [1:0] req, qos, rd_keep, rd_last, input logic [15:0] rd_data,
              output logic [1:0] pop, output logic m_tvalid, output logic [7:0] d, output logic k, l, t, u);
  logic [7:0] m_tdata; logic m_tkeep, m_tlast, m_tid, m_tuser;
  axis_egress #(.N(2), .DATA_W(8), .QOS_W(1), .STARVE_LIMIT(2)) x (.clk(clk), .rst_n(rst_n), .req(req), .qos(qos), .rd_data(rd_data),
    .rd_keep(rd_keep), .rd_last(rd_last), .pop(pop), .m_tvalid(m_tvalid), .m_tready(m_tready), .m_tdata(m_tdata), .m_tkeep(m_tkeep),
    .m_tlast(m_tlast), .m_tid(m_tid), .m_tuser(m_tuser));
  assign d = m_tdata & {8{m_tvalid}}; assign k = m_tkeep & m_tvalid; assign l = m_tlast & m_tvalid; assign t = m_tid & m_tvalid; assign u = m_tuser & m_tvalid;
endmodule
""",
}
# module: (parameters, clocks, defines)
SETUP = {
    "spi_master": ("-set DATA_W 2 -set CLK_DIV 2 -set CS_SETUP 2 -set CS_HOLD 2 -set CS_IDLE 2", 40, ""),
    "spi_slave": ("-set DATA_W 3", 40, ""),
    "axi_lite_regs": ("", 12, ""),
    "axi_lite_peripheral": ("", 12, ""),
    "axis_ingress_voq": ("", 9, ""),
    "axis_ingress": ("", 9, ""),
    "qos_arbiter": ("", 11, ""),
    "axis_egress": ("", 11, ""),
}


def _plain(text):
    """Two constructs the Yosys frontend lacks, rewritten the same way in both versions."""
    text = re.sub(r"\breturn (addr[^;]*;)", r"mapped = \1", text)
    return re.sub(r"registers <= '\{default: '0\};", "begin registers[0]<=0; registers[1]<=0; registers[2]<=0; registers[3]<=0; end", text)


def compare(text, bug, helper=None, timeout=300):
    # Distribution packages of Yosys are fast but read less SystemVerilog than the
    # current release in the yowasp-yosys package. One reads, the other solves.
    solver = shutil.which("yosys") or shutil.which("yowasp-yosys")
    reader = shutil.which("yowasp-yosys") or solver
    top = bug["module"]
    if not solver or top not in SETUP:
        return "not compared"
    params, clocks, defines = SETUP[top]
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / "gold.sv").write_text(_plain(text))
        (tmp / "gate.sv").write_text(_plain(automut.single(text, bug)))
        if helper:
            (tmp / "helper.sv").write_text(Path(helper).read_text())
        shell = SHELLS.get(top)
        if shell:
            for v in ("gold", "gate"):
                (tmp / f"{v}.sv").write_text((tmp / f"{v}.sv").read_text() + shell)
            top = "shell"
        script = ""
        for v in ("gold", "gate"):
            script += (f"read_verilog -sv {defines} {'helper.sv' if helper else ''} {v}.sv\n" + (f"chparam {params} {top}\n" if params else "")
                       + f"hierarchy -top {top}\nproc\nflatten\nmemory -nomap\nmemory_map\nopt -full\nasync2sync\nrename {top} {v}\ndesign -stash {v}\ndesign -reset\n")
        reset = " ".join(f"-set-at {i} in_rst_n 0" for i in range(1, 5))
        script += ("design -copy-from gold -as gold gold\ndesign -copy-from gate -as gate gate\nmiter -equiv -flatten -make_outputs gold gate miter\n"
                   "hierarchy -top miter\nopt -full\nwrite_verilog -noattr -simple-lhs miter.v\n")
        (tmp / "read.ys").write_text(script)
        p = subprocess.run([reader, "read.ys"], cwd=tmp, capture_output=True, text=True)
        if p.returncode:
            return "undecided: " + " ".join((p.stdout + p.stderr).split())[-120:]
        script = (f"read_verilog miter.v\nhierarchy -top miter\nproc\nopt -full\nsat -tempinduct-baseonly -prove trigger 0 {reset} -seq 4 -maxsteps {clocks} -timeout {timeout} miter\n")
        (tmp / "run.ys").write_text(script)
        try:
            p = subprocess.run([solver, "run.ys"], cwd=tmp, capture_output=True, text=True, timeout=2 * timeout)
        except subprocess.TimeoutExpired:
            return "undecided: timeout"
    log = p.stdout + p.stderr
    if "Reached maximum number of time steps" in log:
        return f"no difference in {clocks} clocks"
    if "proof did fail" in log or ("base case" in log.lower() and "fail" in log.lower()):
        return "OUTPUTS DIFFER"
    return "undecided: " + " ".join(log.split())[-120:]
