"""4-port AXI4-Stream packet router: UVM on Verilator, two architectures."""
from .verilator import uvm_build, uvm_case

D = "{root}/designs/router"
SOURCES = [f"{D}/{f}" for f in (
    "rtl/axis_ingress.sv", "rtl/axis_ingress_voq.sv", "rtl/qos_arbiter.sv", "rtl/axis_egress.sv", "rtl/axis_router.sv",
    "sva/axis_protocol_sva.sv", "sva/ingress_checker.sv", "sva/voq_buffer_sva.sv", "sva/arbiter_checker.sv",
    "tb/router_ifs.sv", "tb/router_pkg.sv", "tb/tb_top.sv")]
BUILDS = {f"router_{arch}": uvm_build("tb_top", SOURCES, f"+incdir+{D}/tb", f"-GVOQ={v}")
          for arch, v in (("voq", 1), ("single", 0))}
TESTS = ["smoke", "random", "error", "lossy", "mode_switch", "qos_order", "starvation", "reset", "reset_order", "sideband", "perf", "hol"]


def cases(seeds):
    return [uvm_case(f"router_{arch}", f"{t}_test", s, name=f"{arch}_{t}")
            for arch in ("voq", "single") for t in TESTS for s in seeds]
