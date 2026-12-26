// White-box rules for the shared VOQ buffer: no slot is lost, reused early or freed twice.
module voq_buffer_sva #(parameter int N = 4, DEPTH = 32) (
  input logic clk, rst_n, wr_en,
  input logic [DEPTH-1:0] used, cur_mask,
  input logic [$clog2(DEPTH)-1:0] alloc,
  input logic [N-1:0] rd_pop,
  input logic [N-1:0][$clog2(DEPTH)-1:0] head,
  input int model_beats
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);
  a_no_leak:    assert property ($countones(used) == model_beats)
    else `uvm_error("VOQ_LEAK", $sformatf("%m %0d slots in use, model holds %0d beats", $countones(used), model_beats))
  a_alloc_free: assert property (wr_en |-> !used[alloc])
    else `uvm_error("VOQ_ALLOC", $sformatf("%m slot %0d allocated twice", alloc))
  a_cur_used:   assert property ((cur_mask & ~used) == 0)
    else `uvm_error("VOQ_MASK", $sformatf("%m partial packet owns a free slot"))
  for (genvar o = 0; o < N; o++) begin : g_q
    a_pop_used: assert property (rd_pop[o] |-> used[head[o]] && !cur_mask[head[o]])
      else `uvm_error("VOQ_POP", $sformatf("%m read of a slot that holds no complete packet"))
  end
endmodule
