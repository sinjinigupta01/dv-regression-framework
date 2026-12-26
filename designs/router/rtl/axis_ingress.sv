// Ingress port with a single queue: store-and-forward FIFO with commit/rollback.
// Kept as the baseline for the head-of-line blocking comparison (VOQ = 0).
//
// Beats are written speculatively at wr_spec. A packet becomes visible to the
// egress side only when its last beat is accepted without error; then wr_commit
// catches up with wr_spec and a descriptor {dest, qos} is pushed. A dropped
// packet rewinds wr_spec to wr_commit, so no partial packet is ever forwarded.
module axis_ingress #(
  parameter int N          = 4,
  parameter int DATA_W     = 32,
  parameter int DEST_W     = 3,
  parameter int QOS_W      = 2,
  parameter int DEPTH      = 32,  // beats, power of two, >= MAX_BEATS
  parameter int DESC_DEPTH = 8,   // packets, power of two
  parameter int MAX_BEATS  = 16
) (
  input  logic                clk,
  input  logic                rst_n,
  input  logic                cfg_lossy,   // 0: backpressure when full, 1: drop when full

  input  logic                s_tvalid,
  output logic                s_tready,
  input  logic [DATA_W-1:0]   s_tdata,
  input  logic [DATA_W/8-1:0] s_tkeep,
  input  logic                s_tlast,
  input  logic [DEST_W-1:0]   s_tdest,     // sampled on the first beat
  input  logic [QOS_W-1:0]    s_tuser,     // sampled on the first beat

  // Per output: a complete packet is waiting, and its current beat.
  output logic [N-1:0]               head_valid,
  output logic [N-1:0][QOS_W-1:0]    head_qos,
  output logic [N-1:0][DATA_W-1:0]   rd_data,
  output logic [N-1:0][DATA_W/8-1:0] rd_keep,
  output logic [N-1:0]               rd_last,
  input  logic [N-1:0]               rd_pop,

  output logic                evt_valid,   // one pulse per packet, after its last beat
  output logic [1:0]          evt_code
);
  localparam logic [1:0] EVT_OK = 2'd0, EVT_BAD_DEST = 2'd1, EVT_OVERSIZE = 2'd2, EVT_FULL = 2'd3;
  localparam int AW = $clog2(DEPTH);
  localparam int PW = $clog2(DESC_DEPTH);
  localparam int CW = $clog2(MAX_BEATS + 1);
  localparam int KW = DATA_W / 8;

  logic [DATA_W+KW:0]       mem  [DEPTH];
  logic [DEST_W+QOS_W-1:0]  desc [DESC_DEPTH];
  logic [AW:0] wr_spec, wr_commit, rd_ptr;
  logic [PW:0] desc_wr, desc_rd;

  logic              ready_en, in_pkt, dropping, lossy_q;
  logic [CW-1:0]     beat_cnt;
  logic [DEST_W-1:0] dest_q;
  logic [QOS_W-1:0]  qos_q;
  logic [1:0]        reason_q;

  logic [AW:0] occ;
  logic [PW:0] desc_occ;
  logic        lossy, blocked, beat, bad_dest, oversize, new_drop, wr_en, commit;
  logic [1:0]  reason;

  always_comb begin
    occ      = wr_spec - rd_ptr;
    desc_occ = desc_wr - desc_rd;
    // The drop/backpressure mode is fixed for the whole packet at its first beat.
    lossy    = in_pkt ? lossy_q : cfg_lossy;
    blocked  = (occ == (AW+1)'(DEPTH)) || (!in_pkt && desc_occ == (PW+1)'(DESC_DEPTH));
    s_tready = ready_en && (dropping || lossy || !blocked);
    beat     = s_tvalid && s_tready;
    bad_dest = !in_pkt && (s_tdest >= DEST_W'(N));
    oversize = (beat_cnt == CW'(MAX_BEATS - 1)) && !s_tlast;
    new_drop = beat && !dropping && (bad_dest || oversize || blocked);
    reason   = bad_dest ? EVT_BAD_DEST : oversize ? EVT_OVERSIZE : EVT_FULL;
    wr_en    = beat && !dropping && !new_drop;
    commit   = wr_en && s_tlast;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ready_en  <= 1'b0;
      in_pkt    <= 1'b0;
      dropping  <= 1'b0;
      lossy_q   <= 1'b0;
      beat_cnt  <= '0;
      dest_q    <= '0;
      qos_q     <= '0;
      reason_q  <= EVT_OK;
      wr_spec   <= '0;
      wr_commit <= '0;
      desc_wr   <= '0;
      evt_valid <= 1'b0;
      evt_code  <= EVT_OK;
    end else begin
      ready_en  <= 1'b1;
      evt_valid <= beat && s_tlast;
      evt_code  <= commit ? EVT_OK : new_drop ? reason : reason_q;
      if (beat) begin
        in_pkt   <= !s_tlast;
        beat_cnt <= s_tlast ? '0 : beat_cnt + 1'b1;
        if (!in_pkt) begin
          lossy_q <= cfg_lossy;
          dest_q  <= s_tdest;
          qos_q   <= s_tuser;
        end
        if (s_tlast) dropping <= 1'b0;
      end
      if (new_drop) begin
        wr_spec  <= wr_commit;
        dropping <= !s_tlast;
        reason_q <= reason;
      end
      if (wr_en)  wr_spec <= wr_spec + 1'b1;
      if (commit) begin
        wr_commit <= wr_spec + 1'b1;
        desc_wr   <= desc_wr + 1'b1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (wr_en)  mem[wr_spec[AW-1:0]]  <= {s_tlast, s_tkeep, s_tdata};
    if (commit) desc[desc_wr[PW-1:0]] <= in_pkt ? {dest_q, qos_q} : {s_tdest, s_tuser};
  end

  logic [DEST_W-1:0] head_dest;
  logic [QOS_W-1:0]  qos_out;
  logic [DATA_W+KW:0] rd_word;
  assign {head_dest, qos_out} = desc[desc_rd[PW-1:0]];
  assign rd_word              = mem[rd_ptr[AW-1:0]];

  // One queue: only the output named by the oldest packet sees a request.
  always_comb begin
    for (int o = 0; o < N; o++) begin
      head_valid[o] = (desc_occ != '0) && (head_dest == DEST_W'(o));
      head_qos[o]   = qos_out;
      {rd_last[o], rd_keep[o], rd_data[o]} = rd_word;
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rd_ptr  <= '0;
      desc_rd <= '0;
    end else if (|rd_pop) begin
      rd_ptr <= rd_ptr + 1'b1;
      if (rd_word[DATA_W+KW]) desc_rd <= desc_rd + 1'b1;
    end
  end
endmodule
