// Egress port: arbitrates whole packets, then streams the winner through a
// registered output stage. tvalid never depends combinationally on tready.
module axis_egress #(
  parameter int N            = 4,
  parameter int DATA_W       = 32,
  parameter int QOS_W        = 2,
  parameter int STARVE_LIMIT = 8
) (
  input  logic                       clk,
  input  logic                       rst_n,
  input  logic [N-1:0]               req,
  input  logic [N-1:0][QOS_W-1:0]    qos,
  input  logic [N-1:0][DATA_W-1:0]   rd_data,
  input  logic [N-1:0][DATA_W/8-1:0] rd_keep,
  input  logic [N-1:0]               rd_last,
  output logic [N-1:0]               pop,

  output logic                       m_tvalid,
  input  logic                       m_tready,
  output logic [DATA_W-1:0]          m_tdata,
  output logic [DATA_W/8-1:0]        m_tkeep,
  output logic                       m_tlast,
  output logic [$clog2(N)-1:0]       m_tid,     // source port
  output logic [QOS_W-1:0]           m_tuser    // QoS
);
  logic                 busy, load, gnt_valid;
  logic [$clog2(N)-1:0] gnt_idx, src_q;
  logic [QOS_W-1:0]     qos_q;

  qos_arbiter #(.N(N), .QOS_W(QOS_W), .STARVE_LIMIT(STARVE_LIMIT)) u_arb (
    .clk, .rst_n, .en(!busy), .req, .qos, .gnt_valid, .gnt_idx
  );

  assign load = busy && (!m_tvalid || m_tready);

  always_comb begin
    pop = '0;
    pop[src_q] = load;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      busy     <= 1'b0;
      src_q    <= '0;
      qos_q    <= '0;
      m_tvalid <= 1'b0;
      m_tdata  <= '0;
      m_tkeep  <= '0;
      m_tlast  <= 1'b0;
      m_tid    <= '0;
      m_tuser  <= '0;
    end else begin
      if (gnt_valid) begin
        busy  <= 1'b1;
        src_q <= gnt_idx;
        qos_q <= qos[gnt_idx];
      end
      if (load) begin
        m_tvalid <= 1'b1;
        m_tdata  <= rd_data[src_q];
        m_tkeep  <= rd_keep[src_q];
        m_tlast  <= rd_last[src_q];
        m_tid    <= src_q;
        m_tuser  <= qos_q;
        if (rd_last[src_q]) busy <= 1'b0;
      end else if (m_tready) begin
        m_tvalid <= 1'b0;
      end
    end
  end
endmodule
