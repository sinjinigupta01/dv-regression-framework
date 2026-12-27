// SPI master and slave in loopback, on unrelated clocks, with a layered UVM bench.
`timescale 1ns/1ps

interface spi_if;
    logic m_clk = 0, s_clk = 0, rst_n = 0;
    logic start = 0, cpol = 0, cpha = 0;
    logic corrupt_mosi = 0;
    logic [7:0] m_tx = 0, s_tx = 0;
    wire [7:0] m_rx, s_rx;
    wire busy, done, s_valid, sclk, cs_n, master_mosi, miso_out, miso_oe;
    // Inject isolated wire corruption.
    wire mosi = master_mosi ^ corrupt_mosi;
    // Gate slave output.
    wire miso = miso_oe ? miso_out : 1'b0;
    // Independent clock domains.
    integer valid_count = 0;
    always #5 m_clk = ~m_clk;
    initial begin
        #1.3;
        forever #4 s_clk = ~s_clk;
    end
    always @(posedge s_clk) if (s_valid) valid_count = valid_count + 1;

    // Allow reset synchronization.
    task automatic reset();
        rst_n = 0;
        start = 0;
        corrupt_mosi = 0;
        repeat (5) @(negedge m_clk);
        rst_n = 1;
        repeat (5) @(negedge m_clk);
    endtask

    task automatic drive_frame(input bit [1:0] mode, input bit [7:0] mtx, stx,
                               input bit corrupt);
        // Wait for master idle.
        wait (!busy);
        @(negedge m_clk);
        cpol = mode[1];
        cpha = mode[0];
        m_tx = mtx;
        s_tx = stx;
        corrupt_mosi = corrupt;
        start = 1;
        @(negedge cs_n);
        @(negedge m_clk);
        start = 0;
        // Wait beyond host observation.
        @(posedge done);
        repeat (5) @(negedge s_clk);
        corrupt_mosi = 0;
    endtask
endinterface

package spi_uvm_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `include "spi_items.svh"
    `include "spi_sequences.svh"
    `include "spi_agent.svh"
    `include "spi_scoreboard.svh"
    `include "spi_coverage.svh"
    `include "spi_env.svh"
endpackage

module tb_spi_uvm;
    import uvm_pkg::*;
    import spi_uvm_pkg::*;
    spi_if bus();
    // Connect production RTL.
    spi_master master(
        .clk(bus.m_clk), .rst_n(bus.rst_n), .start(bus.start),
        .cpol(bus.cpol), .cpha(bus.cpha), .tx_data(bus.m_tx), .rx_data(bus.m_rx),
        .busy(bus.busy), .done(bus.done), .sclk(bus.sclk), .mosi(bus.master_mosi),
        .miso(bus.miso), .cs_n(bus.cs_n)
    );
    spi_slave slave(
        .clk(bus.s_clk), .rst_n(bus.rst_n), .cpol(bus.cpol), .cpha(bus.cpha),
        .tx_data(bus.s_tx), .rx_data(bus.s_rx), .rx_valid(bus.s_valid),
        .sclk(bus.sclk), .cs_n(bus.cs_n), .mosi(bus.mosi),
        .miso(bus.miso_out), .miso_oe(bus.miso_oe)
    );
    initial begin
        uvm_config_db#(virtual spi_if)::set(null, "*", "vif", bus);
        run_test();
    end
    // Catch stalled simulations.
    initial begin
        #1000000;
        `uvm_fatal("WATCHDOG","SPI simulation timeout")
    end
endmodule
