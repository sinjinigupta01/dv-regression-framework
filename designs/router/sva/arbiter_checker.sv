// Independent reference arbiter plus fairness bound, bound to every qos_arbiter.
module arbiter_checker #(parameter int N = 4, QOS_W = 2, STARVE_LIMIT = 8) (
  input logic clk, rst_n, en,
  input logic [N-1:0] req,
  input logic [N-1:0][QOS_W-1:0] qos,
  input logic gnt_valid,
  input logic [$clog2(N)-1:0] gnt_idx
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  typedef enum int {SOLE, BY_QOS, BY_RR, BY_AGE} win_e;

  int losses [N];     // unsaturated, so it also measures the fairness bound
  int last;           // last winner

  covergroup cg_arb with function sample(int contenders, win_e why, int winner);
    option.per_instance = 1;
    cp_contenders: coverpoint contenders { bins n[] = {[1:4]}; }
    cp_why:        coverpoint why        { bins sole = {SOLE}; bins qos = {BY_QOS}; bins rr = {BY_RR}; bins age = {BY_AGE}; }
    cp_winner:     coverpoint winner     { bins p[] = {[0:3]}; }
    x_why_winner:  cross cp_why, cp_winner;
  endgroup
  cg_arb cg = new;

  // Returns the port the specification says must win.
  function automatic int ref_pick(output win_e why);
    int best_rank = -1, pick = -1, n_best = 0, n_req = 0, rank;
    for (int step = 1; step <= N; step++) begin     // nearest after the last winner first
      int p = (last + step) % N;
      if (!req[p]) continue;
      n_req++;
      rank = (losses[p] >= STARVE_LIMIT) ? 1000 : int'(qos[p]);
      if (rank > best_rank)       begin best_rank = rank; pick = p; n_best = 1; end
      else if (rank == best_rank) n_best++;
    end
    why = (n_req <= 1) ? SOLE : (best_rank == 1000) ? BY_AGE : (n_best > 1) ? BY_RR : BY_QOS;
    return pick;
  endfunction

  always @(posedge clk) begin
    automatic win_e why;
    automatic int   pick;
    if (!rst_n) begin
      last <= N - 1;
      foreach (losses[i]) losses[i] <= 0;
    end else begin
      if (gnt_valid != (en && req != 0))
        `uvm_error("ARB_WORK_CONSERVING", $sformatf("%m gnt_valid=%0b en=%0b req=%b", gnt_valid, en, req))
      if (en && req != 0) begin
        pick = ref_pick(why);
        if (int'(gnt_idx) != pick)
          `uvm_error("ARB_WINNER", $sformatf("%m granted %0d expected %0d (req=%b)", gnt_idx, pick, req))
        cg.sample($countones(req), why, pick);
        last <= int'(gnt_idx);
        foreach (losses[i]) begin
          if (i == int'(gnt_idx)) losses[i] <= 0;
          else if (req[i]) begin
            losses[i] <= losses[i] + 1;
            if (losses[i] + 1 > STARVE_LIMIT + N - 1)
              `uvm_error("ARB_STARVED", $sformatf("%m port %0d lost %0d grants in a row", i, losses[i] + 1))
          end
        end
      end
    end
  end

  default clocking cb @(posedge clk); endclocking
  // Only the port being served may drop its request (when its packet has left).
  a_req_held: assert property (disable iff (!rst_n) ($past(req) & ~req & ~(N'(1) << last)) == 0)
    else `uvm_error("ARB_REQ_HELD", $sformatf("%m a waiting request was withdrawn"))
endmodule
