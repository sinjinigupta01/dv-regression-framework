// N-port AXI4-Stream packet router with QoS arbitration.
module axis_router #(
  parameter int N            = 4,   // power of two
  parameter int DATA_W       = 32,
  parameter int DEST_W       = 3,   // wider than $clog2(N) so bad destinations can be expressed
  parameter int QOS_W        = 2,
  parameter int DEPTH        = 32,
  parameter int DESC_DEPTH   = 8,
  parameter int MAX_BEATS    = 16,
  parameter int STARVE_LIMIT = 8,
  parameter bit VOQ          = 1    // 1: virtual output queues, 0: one queue per input
) (
  input  logic                       clk,
  input  logic                       rst_n,      // synchronous, active low
  input  logic                       cfg_lossy,

  input  logic [N-1:0]               s_tvalid,
  output logic [N-1:0]               s_tready,
  input  logic [N-1:0][DATA_W-1:0]   s_tdata,
  input  logic [N-1:0][DATA_W/8-1:0] s_tkeep,
  input  logic [N-1:0]               s_tlast,
  input  logic [N-1:0][DEST_W-1:0]   s_tdest,
  input  logic [N-1:0][QOS_W-1:0]    s_tuser,

  output logic [N-1:0]               m_tvalid,
  input  logic [N-1:0]               m_tready,
  output logic [N-1:0][DATA_W-1:0]   m_tdata,
  output logic [N-1:0][DATA_W/8-1:0] m_tkeep,
  output logic [N-1:0]               m_tlast,
  output logic [N-1:0][$clog2(N)-1:0] m_tid,
  output logic [N-1:0][QOS_W-1:0]    m_tuser,

  output logic [N-1:0]               evt_valid,
  output logic [N-1:0][1:0]          evt_code,   // 0 ok, 1 bad dest, 2 oversize, 3 full
  output logic [N-1:0][3:0][31:0]    stat_cnt    // per ingress port, indexed by evt_code
);
  // Ingress side is indexed [input][output], egress side [output][input].
  logic [N-1:0][N-1:0]               in_valid, in_last, in_pop, out_valid, out_last, out_pop;
  logic [N-1:0][N-1:0][QOS_W-1:0]    in_qos, out_qos;
  logic [N-1:0][N-1:0][DATA_W-1:0]   in_data, out_data;
  logic [N-1:0][N-1:0][DATA_W/8-1:0] in_keep, out_keep;

  for (genvar i = 0; i < N; i++) begin : g_in
    if (VOQ) begin : g_voq
      axis_ingress_voq #(
        .N(N), .DATA_W(DATA_W), .DEST_W(DEST_W), .QOS_W(QOS_W), .DEPTH(DEPTH), .MAX_BEATS(MAX_BEATS)
      ) u_ingress (
        .clk, .rst_n, .cfg_lossy,
        .s_tvalid(s_tvalid[i]), .s_tready(s_tready[i]), .s_tdata(s_tdata[i]),
        .s_tkeep(s_tkeep[i]), .s_tlast(s_tlast[i]), .s_tdest(s_tdest[i]), .s_tuser(s_tuser[i]),
        .head_valid(in_valid[i]), .head_qos(in_qos[i]),
        .rd_data(in_data[i]), .rd_keep(in_keep[i]), .rd_last(in_last[i]), .rd_pop(in_pop[i]),
        .evt_valid(evt_valid[i]), .evt_code(evt_code[i])
      );
    end else begin : g_single
      axis_ingress #(
        .N(N), .DATA_W(DATA_W), .DEST_W(DEST_W), .QOS_W(QOS_W),
        .DEPTH(DEPTH), .DESC_DEPTH(DESC_DEPTH), .MAX_BEATS(MAX_BEATS)
      ) u_ingress (
        .clk, .rst_n, .cfg_lossy,
        .s_tvalid(s_tvalid[i]), .s_tready(s_tready[i]), .s_tdata(s_tdata[i]),
        .s_tkeep(s_tkeep[i]), .s_tlast(s_tlast[i]), .s_tdest(s_tdest[i]), .s_tuser(s_tuser[i]),
        .head_valid(in_valid[i]), .head_qos(in_qos[i]),
        .rd_data(in_data[i]), .rd_keep(in_keep[i]), .rd_last(in_last[i]), .rd_pop(in_pop[i]),
        .evt_valid(evt_valid[i]), .evt_code(evt_code[i])
      );
    end

    // One counter per outcome. Written without a variable index on the left side:
    // Yosys turns that form into conflicting drivers and drops the counters.
    for (genvar c = 0; c < 4; c++) begin : g_cnt
      always_ff @(posedge clk) begin
        if (!rst_n) stat_cnt[i][c] <= '0;
        else if (evt_valid[i] && evt_code[i] == 2'(c)) stat_cnt[i][c] <= stat_cnt[i][c] + 1'b1;
      end
    end
  end

  always_comb begin
    for (int o = 0; o < N; o++) begin
      for (int i = 0; i < N; i++) begin
        out_valid[o][i] = in_valid[i][o];
        out_qos[o][i]   = in_qos[i][o];
        out_data[o][i]  = in_data[i][o];
        out_keep[o][i]  = in_keep[i][o];
        out_last[o][i]  = in_last[i][o];
        in_pop[i][o]    = out_pop[o][i];
      end
    end
  end

  for (genvar o = 0; o < N; o++) begin : g_out
    axis_egress #(.N(N), .DATA_W(DATA_W), .QOS_W(QOS_W), .STARVE_LIMIT(STARVE_LIMIT)) u_egress (
      .clk, .rst_n, .req(out_valid[o]), .qos(out_qos[o]), .rd_data(out_data[o]), .rd_keep(out_keep[o]),
      .rd_last(out_last[o]), .pop(out_pop[o]),
      .m_tvalid(m_tvalid[o]), .m_tready(m_tready[o]), .m_tdata(m_tdata[o]), .m_tkeep(m_tkeep[o]),
      .m_tlast(m_tlast[o]), .m_tid(m_tid[o]), .m_tuser(m_tuser[o])
    );
  end
endmodule
