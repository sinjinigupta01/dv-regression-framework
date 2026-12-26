"""Command line for a UVM simulator built with Verilator."""


def uvm_build(top, sources, *extra):
    uvm = "{root}/third_party/uvm/src"
    return ["verilator", "--binary", "--timing", "--assert", "--coverage-user", "-j", "0",
            "--timescale", "1ns/1ps", "-Wno-fatal", "-Wno-lint", "-Wno-style",
            "+define+UVM_NO_DPI", f"+incdir+{uvm}", f"{uvm}/uvm_pkg.sv", *extra, *sources,
            "--top", top, "-CFLAGS", "-O1 -fcoroutines -std=c++20", "--Mdir", "{build}", "-o", "sim"]


def uvm_case(build, test, seed, **extra):
    return dict(name=extra.pop("name", test), seed=seed, format="uvm", build=build, coverage_db=True,
                require_seed_echo=True, require_stimulus=True,
                argv=["{build}/sim", f"+UVM_TESTNAME={test}", "+verilator+seed+{seed}", "+reg_seed={seed}",
                      "+reg_trace", "+UVM_NO_RELNOTES"], **extra)
