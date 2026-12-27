`uvm_analysis_imp_decl(_in)
`uvm_analysis_imp_decl(_out)
`uvm_analysis_imp_decl(_ctrl)

// Reference model + checker.
//  in   : every packet accepted by an ingress port
//  ctrl : the DUT's verdict for that packet (forwarded, or dropped and why)
//  out  : every packet leaving an egress port
// The model decides which verdicts are legal, then expects each forwarded packet
// exactly once, unmodified, at the right port, in order per source/destination pair.
class router_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(router_scoreboard)
  uvm_analysis_imp_in   #(axis_packet, router_scoreboard) in_imp;
  uvm_analysis_imp_out  #(axis_packet, router_scoreboard) out_imp;
  uvm_analysis_imp_ctrl #(ctrl_event,  router_scoreboard) ctrl_imp;
  router_coverage cov;
  virtual ctrl_if ctrl;

  axis_packet awaiting [N][$];        // accepted, verdict not seen yet
  axis_packet expected [N][N][$];     // [src][dst]
  int  verdicts [N][4];               // since last reset, compared with stat_cnt
  int  total_in, total_out, total_drop [4], total_flushed;
  axis_packet out_log [N][$];         // delivery order per port, for directed tests
  bit  keep_log;
  bit  trace = $test$plusargs("reg_trace");   // for replay checks by a regression runner

  function new(string name, uvm_component parent);
    super.new(name, parent);
    in_imp = new("in_imp", this); out_imp = new("out_imp", this); ctrl_imp = new("ctrl_imp", this);
  endfunction

  function void write_in(axis_packet p);
    awaiting[p.port].push_back(p);
    total_in++;
    if (trace) $display("STIMULUS: %s lossy=%0b", p.convert2string(), p.lossy);
  endfunction

  function void write_ctrl(ctrl_event e);
    axis_packet p;
    bit legal;
    if (e.is_reset) begin flush(); return; end
    if (awaiting[e.port].size() == 0) begin
      `uvm_error("SB_VERDICT", $sformatf("port %0d reported a packet that was never sent", e.port))
      return;
    end
    p = awaiting[e.port].pop_front();
    p.verdict = e.code;
    if (p.dest >= N)                    legal = (e.code == EVT_BAD_DEST);
    else if (p.data.size() > MAX_BEATS) legal = (e.code == EVT_OVERSIZE) || (p.lossy && e.code == EVT_FULL);
    else                                legal = (e.code == EVT_OK)       || (p.lossy && e.code == EVT_FULL);
    if (!legal) `uvm_error("SB_VERDICT", $sformatf("illegal verdict %s for %s lossy=%0b", e.code.name(), p.convert2string(), p.lossy))
    if (e.code == EVT_OK) expected[p.port][p.dest[1:0]].push_back(p);
    verdicts[e.port][e.code]++;
    total_drop[e.code]++;
    cov.sample_packet(p);
  endfunction

  function void write_out(axis_packet p);
    axis_packet x;
    total_out++;
    if (keep_log) out_log[p.port].push_back(p);
    if (expected[p.tid][p.port].size() == 0) begin
      `uvm_error("SB_UNEXPECTED", {"nothing expected here: ", p.convert2string(), $sformatf(" tid=%0d", p.tid)})
      return;
    end
    x = expected[p.tid][p.port].pop_front();
    if (!x.same_payload(p))
      `uvm_error("SB_MISMATCH", {"expected ", x.convert2string(), " got ", p.convert2string()})
  endfunction

  function void flush();
    foreach (awaiting[i]) begin total_flushed += awaiting[i].size(); awaiting[i].delete(); end
    foreach (expected[i, j]) begin total_flushed += expected[i][j].size(); expected[i][j].delete(); end
    foreach (verdicts[i, j]) verdicts[i][j] = 0;
  endfunction

  function int pending();               // accepted, but no verdict yet
    pending = 0;
    foreach (awaiting[i]) pending += awaiting[i].size();
  endfunction

  function int outstanding();
    outstanding = 0;
    foreach (awaiting[i]) outstanding += awaiting[i].size();
    foreach (expected[i, j]) outstanding += expected[i][j].size();
  endfunction

  function void check_phase(uvm_phase phase);
    if (outstanding() != 0) `uvm_error("SB_LOST", $sformatf("%0d packets never delivered", outstanding()))
    if (total_in == 0) `uvm_error("SB_IDLE", "test sent no traffic")
    foreach (verdicts[i, j]) if (ctrl.stat_cnt[i][j] != verdicts[i][j])
      `uvm_error("SB_STATS", $sformatf("stat_cnt[%0d][%0d]=%0d expected %0d", i, j, ctrl.stat_cnt[i][j], verdicts[i][j]))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SB", $sformatf("in=%0d out=%0d bad_dest=%0d oversize=%0d full=%0d flushed_by_reset=%0d",
      total_in, total_out, total_drop[1], total_drop[2], total_drop[3], total_flushed), UVM_LOW)
  endfunction
endclass
