"""AXI4-Lite register slave: UVM on Verilator."""
from .verilator import uvm_build, uvm_case

D = "{root}/designs/axi4lite"
BUILDS = {"axi4lite": uvm_build("tb_top", [f"{D}/tb/axi_lite_if.sv", f"{D}/rtl/axi_lite_regs.sv", f"{D}/tb/axi_lite_pkg.sv",
                                           f"{D}/tb/uvm/axi_duplex_pkg.sv", f"{D}/tb/tb_top.sv"], f"+incdir+{D}")}


def cases(seeds):
    # A write bit is flipped on the pins: the scoreboard must report it, and nothing else may fail.
    result = [uvm_case("axi4lite", "axi_smoke_test", seeds[0], expected_transfers=3),
              uvm_case("axi4lite", "axi_corrupt_write_test", seeds[0], expect="FAIL",
                       required_failure=r"\[AXI_INTENT\].*expected write=")]
    for s in seeds:
        result += [uvm_case("axi4lite", "axi_regression_test", s, expected_transfers=186),
                   uvm_case("axi4lite", "axi_random_regression_test", s, expected_transfers=442),
                   uvm_case("axi4lite", "axi_duplex_test", s, expected_transfers=218)]    # reads and writes overlap, resets
    return result
