// Cycle-accurate reference model of an ingress port, bound to every instance of
// both architectures (VOQ = 1: a queue per output, VOQ = 0: a single queue).
// It sees ports only and keeps its own beat/packet counts, so a wrong full
// threshold, a missing rollback or a wrong drop reason is caught exactly.
module ingress_checker #(parameter int N = 4, DEST_W = 3, QOS_W = 2, DEPTH = 32, DESC_DEPTH = 8, MAX_BEATS = 16, VOQ = 1) (
  input logic clk, rst_n, cfg_lossy,
  input logic s_tvalid, s_tready, s_tlast,
  input logic [DEST_W-1:0] s_tdest,
  input logic [N-1:0] head_valid, rd_pop, rd_last,
  input logic evt_valid,
  input logic [1:0] evt_code
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  int  stored;     // beats held for complete packets
  int  partial;    // beats held for the packet being received
  int  pkts;       // complete packets held
  int  dests[$];   // their destinations, oldest first
  int  cur_dest;
  bit [N-1:0] exp_head;
  int  seen;       // beats accepted in the current packet
  bit  mode;       // lossy mode latched at the first beat
  int  verdict;    // -1 undecided, else drop reason
  bit  exp_evt;
  int  exp_code;
  bit  out_of_reset;
  bit  m, exp_ready;

  always_comb begin
    m = (seen == 0) ? cfg_lossy : mode;
    exp_ready = out_of_reset && (m || verdict > 0
                || (stored + partial < DEPTH && !(!VOQ && seen == 0 && pkts >= DESC_DEPTH)));
  end

  always @(posedge clk) begin
    automatic int st = stored, pa = partial, pk = pkts, se = seen, ve = verdict;
    if (!rst_n) begin
      stored <= 0; partial <= 0; pkts <= 0; seen <= 0; verdict <= -1; mode <= 0;
      exp_evt <= 0; exp_code <= 0; out_of_reset <= 0; dests.delete(); exp_head <= 0;
    end else begin
      out_of_reset <= 1;
      exp_evt <= 0;
      if (s_tvalid && s_tready) begin
        if (se == 0) begin mode <= cfg_lossy; cur_dest = int'(s_tdest); end
        if (ve < 0) begin
          if (se == 0 && s_tdest >= N)                                           ve = 1;
          else if (se == MAX_BEATS - 1 && !s_tlast)                              ve = 2;
          else if (stored + partial >= DEPTH || (!VOQ && se == 0 && pkts >= DESC_DEPTH)) ve = 3;
          if (ve > 0) pa = 0; else pa++;
        end
        se++;
        if (s_tlast) begin
          exp_evt  <= 1;
          exp_code <= (ve < 0) ? 0 : ve;
          if (ve < 0) begin st += pa; pk++; dests.push_back(cur_dest); end
          pa = 0; se = 0; ve = -1;
        end
      end
      for (int o = 0; o < N; o++) if (rd_pop[o]) begin
        int k[$];
        st--;
        if (rd_last[o]) begin
          pk--;
          k = dests.find_first_index(d) with (d == o);
          if (k.size() != 0) dests.delete(k[0]);
        end
      end
      for (int o = 0; o < N; o++) begin
        int k[$];
        k = dests.find_first_index(d) with (d == o);
        exp_head[o] <= VOQ ? (k.size() != 0) : (dests.size() != 0 && dests[0] == o);
      end
      stored <= st; partial <= pa; pkts <= pk; seen <= se; verdict <= ve;
    end
  end

  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);

  a_ready:     assert property (s_tready == exp_ready)
    else `uvm_error("SVA_READY", $sformatf("%m tready=%0b expected %0b (beats=%0d pkts=%0d)", s_tready, exp_ready, stored + partial, pkts))
  a_evt:       assert property (evt_valid == exp_evt)
    else `uvm_error("SVA_EVT", $sformatf("%m evt_valid=%0b expected %0b", evt_valid, exp_evt))
  a_evt_code:  assert property (exp_evt |-> evt_code == 2'(exp_code))
    else `uvm_error("SVA_EVT_CODE", $sformatf("%m evt_code=%0d expected %0d", evt_code, exp_code))
  a_head:      assert property (head_valid == exp_head)
    else `uvm_error("SVA_HEAD", $sformatf("%m head_valid=%b expected %b", head_valid, exp_head))
  a_underflow: assert property ((rd_pop & ~exp_head) == 0)
    else `uvm_error("SVA_UNDERFLOW", $sformatf("%m pop from an empty queue"))

  c_beats_full: cover property (stored + partial == DEPTH);
  c_simul:      cover property (s_tvalid && s_tready && rd_pop != 0);
  if (!VOQ) begin : g_single_cov
    c_desc_full:  cover property (pkts == DESC_DEPTH);
  end
  if (VOQ) begin : g_voq_cov
    c_parallel_read: cover property ($countones(rd_pop) > 1);
  end
endmodule
