class router_env extends uvm_env;
  `uvm_component_utils(router_env)
  axis_source_agent  src [N];
  axis_sink_agent    snk [N];
  router_ctrl_agent  ctrl;
  router_scoreboard  sb;
  router_coverage    cov;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  function void build_phase(uvm_phase phase);
    for (int i = 0; i < N; i++) begin
      src[i] = axis_source_agent::type_id::create($sformatf("src%0d", i), this); src[i].port = i;
      snk[i] = axis_sink_agent::type_id::create($sformatf("snk%0d", i), this);   snk[i].port = i;
    end
    ctrl = router_ctrl_agent::type_id::create("ctrl", this);
    sb   = router_scoreboard::type_id::create("sb", this);
    cov  = router_coverage::type_id::create("cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    for (int i = 0; i < N; i++) begin
      src[i].mon.ap.connect(sb.in_imp);
      snk[i].mon.ap.connect(sb.out_imp);
    end
    ctrl.ap.connect(sb.ctrl_imp);
    sb.cov = cov;
    sb.ctrl = ctrl.vif;
  endfunction

  function void set_ready(int pct); foreach (snk[i]) snk[i].drv.ready_pct = pct; endfunction

  function void sample_reset();
    bit i_mid, o_mid;
    foreach (src[i]) i_mid |= src[i].mon.mid_packet;
    foreach (snk[i]) o_mid |= snk[i].mon.mid_packet;
    cov.cg_reset.sample(i_mid, o_mid);
  endfunction
endclass
