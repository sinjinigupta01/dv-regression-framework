"""AXI4-Lite register slave: UVM on Verilator."""
from .verilator import uvm_build, uvm_case

D = "{root}/designs/axi4lite"
BUILDS = {"axi4lite": uvm_build("tb_top", [f"{D}/tb/axi_lite_if.sv", f"{D}/rtl/axi_lite_regs.sv",
                                           f"{D}/tb/axi_lite_pkg.sv", f"{D}/tb/tb_top.sv"])}


def cases(seeds):
    return [uvm_case("axi4lite", "axi_smoke_test", seeds[0], expected_transfers=3)] + \
           [uvm_case("axi4lite", "axi_regression_test", s, expected_transfers=186) for s in seeds]
