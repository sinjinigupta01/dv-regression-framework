"""SPI master and slave in loopback: layered UVM bench on Verilator."""
from .verilator import uvm_build, uvm_case

D = "{root}/designs/spi"
BUILDS = {"spi_uvm": uvm_build("tb_spi_uvm", [f"{D}/rtl/reset_sync.sv", f"{D}/rtl/spi_master.sv", f"{D}/rtl/spi_slave.sv",
                                             f"{D}/uvm/tb_spi_uvm.sv"], f"+incdir+{D}/uvm")}
FRAMES = dict(expected_stimulus_count=48, expected_transfers=48)

# Bit errors on the first MOSI frame must be seen on the wire and in the slave,
# while the MISO direction stays correct.
WIRE_FAULT = (r"\[SPI_DATA\] frame=0 expected_mosi=00 wire_mosi=ff slave_rx=ff "
              r"expected_miso=ff wire_miso=ff master_rx=ff")


def cases(seeds):
    def must_fail(test, error, message):
        return uvm_case("spi_uvm", test, seeds[0], expect="FAIL", required_failure=message,
                        allowed_error_ids=[error], expected_returncodes=[0, 1], **FRAMES)
    return [uvm_case("spi_uvm", "spi_uvm_test", s, **FRAMES) for s in seeds] + [
        must_fail("spi_checker_fault_test", "DEMO_MISMATCH", r"\[DEMO_MISMATCH\]"),
        must_fail("spi_wire_fault_test", "SPI_DATA", WIRE_FAULT)]
