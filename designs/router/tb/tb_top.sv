module tb_top #(parameter bit VOQ = 1);
  import uvm_pkg::*;
  import router_pkg::*;

  logic clk = 0;
  always #5 clk = ~clk;

  ctrl_if ctrl (clk);
  axis_if s [4] (clk, ctrl.rst_n);
  axis_if m [4] (clk, ctrl.rst_n);

  logic [3:0]       s_tvalid, s_tready, s_tlast, m_tvalid, m_tready, m_tlast;
  logic [3:0][31:0] s_tdata, m_tdata;
  logic [3:0][3:0]  s_tkeep, m_tkeep;
  logic [3:0][2:0]  s_tdest;
  logic [3:0][1:0]  s_tuser, m_tuser, m_tid;

`ifdef GLS
  axis_router dut (              // synthesized netlist, no parameters
`else
  axis_router #(.VOQ(VOQ)) dut (
`endif
    .clk, .rst_n(ctrl.rst_n), .cfg_lossy(ctrl.cfg_lossy),
    .s_tvalid, .s_tready, .s_tdata, .s_tkeep, .s_tlast, .s_tdest, .s_tuser,
    .m_tvalid, .m_tready, .m_tdata, .m_tkeep, .m_tlast, .m_tid, .m_tuser,
    .evt_valid(ctrl.evt_valid), .evt_code(ctrl.evt_code), .stat_cnt(ctrl.stat_cnt)
  );

  for (genvar i = 0; i < 4; i++) begin : g_port
    assign s_tvalid[i] = s[i].tvalid;  assign s[i].tready = s_tready[i];
    assign s_tdata[i]  = s[i].tdata;   assign s_tkeep[i]  = s[i].tkeep;
    assign s_tlast[i]  = s[i].tlast;   assign s_tdest[i]  = s[i].tdest;
    assign s_tuser[i]  = s[i].tuser;   assign s[i].tid    = '0;
    assign m[i].tvalid = m_tvalid[i];  assign m_tready[i] = m[i].tready;
    assign m[i].tdata  = m_tdata[i];   assign m[i].tkeep  = m_tkeep[i];
    assign m[i].tlast  = m_tlast[i];   assign m[i].tid    = m_tid[i];
    assign m[i].tuser  = m_tuser[i];   assign m[i].tdest  = '0;

    axis_protocol_sva #(.NAME("ingress")) u_s_sva (.clk, .rst_n(ctrl.rst_n), .tvalid(s_tvalid[i]), .tready(s_tready[i]),
      .tlast(s_tlast[i]), .tdata(s_tdata[i]), .tkeep(s_tkeep[i]), .side(ctrl.side_noise ? 5'd0 : {s_tdest[i], s_tuser[i]}));
    axis_protocol_sva #(.NAME("egress")) u_m_sva (.clk, .rst_n(ctrl.rst_n), .tvalid(m_tvalid[i]), .tready(m_tready[i]),
      .tlast(m_tlast[i]), .tdata(m_tdata[i]), .tkeep(m_tkeep[i]), .side({1'b0, m_tid[i], m_tuser[i]}));

    initial begin
      uvm_config_db#(virtual axis_if)::set(null, $sformatf("uvm_test_top.env.src%0d", i), "vif", s[i]);
      uvm_config_db#(virtual axis_if)::set(null, $sformatf("uvm_test_top.env.snk%0d", i), "vif", m[i]);
    end
  end

`ifndef GLS                       // white-box checkers need the RTL hierarchy
  bind axis_ingress ingress_checker #(.N(N), .DEST_W(DEST_W), .QOS_W(QOS_W), .DEPTH(DEPTH),
                                      .DESC_DEPTH(DESC_DEPTH), .MAX_BEATS(MAX_BEATS), .VOQ(0)) u_chk (.*);
  bind axis_ingress_voq ingress_checker #(.N(N), .DEST_W(DEST_W), .QOS_W(QOS_W), .DEPTH(DEPTH),
                                          .MAX_BEATS(MAX_BEATS), .VOQ(1)) u_chk (.*);
  bind axis_ingress_voq voq_buffer_sva #(.N(N), .DEPTH(DEPTH)) u_buf (.*, .model_beats(u_chk.stored + u_chk.partial));
  bind qos_arbiter  arbiter_checker #(.N(N), .QOS_W(QOS_W), .STARVE_LIMIT(STARVE_LIMIT)) u_chk (.*);
`endif

  initial begin
    uvm_config_db#(int)::set(null, "uvm_test_top", "voq", int'(VOQ));
    uvm_config_db#(virtual ctrl_if)::set(null, "uvm_test_top.env*", "ctrl", ctrl);
    run_test();
  end
endmodule
