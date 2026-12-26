// AXI4-Stream protocol rules. One instance per router port, both directions.
module axis_protocol_sva #(parameter string NAME = "axis", parameter int DATA_W = 32, SIDE_W = 5) (
  input logic clk, rst_n, tvalid, tready, tlast,
  input logic [DATA_W-1:0]   tdata,
  input logic [DATA_W/8-1:0] tkeep,
  input logic [SIDE_W-1:0]   side      // tdest/tuser or tid/tuser
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  logic in_pkt;
  always_ff @(posedge clk)
    if (!rst_n) in_pkt <= 1'b0;
    else if (tvalid && tready) in_pkt <= !tlast;

  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);

  a_valid_held:   assert property (tvalid && !tready |=> tvalid)
    else `uvm_error("SVA_VALID_HELD", {NAME, ": tvalid dropped before tready"})
  a_payload_held: assert property (tvalid && !tready |=> $stable({tdata, tkeep, tlast, side}))
    else `uvm_error("SVA_PAYLOAD_HELD", {NAME, ": payload changed while stalled"})
  a_side_const:   assert property (tvalid && in_pkt |-> side == $past(side))
    else `uvm_error("SVA_SIDE_CONST", {NAME, ": sideband changed inside a packet"})
  a_keep_full:    assert property (tvalid && !tlast |-> (&tkeep))
    else `uvm_error("SVA_KEEP_FULL", {NAME, ": null byte before the last beat"})
  a_keep_contig:  assert property (tvalid && tlast |-> tkeep != 0 && (tkeep & (tkeep + 1'b1)) == 0)
    else `uvm_error("SVA_KEEP_CONTIG", {NAME, ": tkeep not contiguous"})
  a_reset_idle:   assert property (@(posedge clk) disable iff (1'b0) !rst_n ##1 !rst_n |-> !tvalid)
    else `uvm_error("SVA_RESET_IDLE", {NAME, ": tvalid high during reset"})

  c_stall:        cover property (tvalid && !tready);
  c_back_to_back: cover property (tvalid && tready && tlast ##1 tvalid && tready);
endmodule
