// Ingress port with virtual output queues (VOQ).
//
// One shared buffer of DEPTH beats holds N linked lists, one per output, so a
// packet waiting for a busy output does not block packets for other outputs.
//   used     : one bit per beat slot; the lowest free slot is allocated next
//   nxt      : link from each beat to the following beat of the same queue,
//              also across packet boundaries
//   cur_mask : slots taken by the packet being received; a drop frees them all
//              in one cycle, so no partial packet is ever forwarded
// Every output has its own read port, so one input can feed several outputs at
// the same time.
module axis_ingress_voq #(
  parameter int N         = 4,
  parameter int DATA_W    = 32,
  parameter int DEST_W    = 3,
  parameter int QOS_W     = 2,
  parameter int DEPTH     = 32,   // beats, power of two, >= MAX_BEATS
  parameter int MAX_BEATS = 16
) (
  input  logic                       clk,
  input  logic                       rst_n,
  input  logic                       cfg_lossy,

  input  logic                       s_tvalid,
  output logic                       s_tready,
  input  logic [DATA_W-1:0]          s_tdata,
  input  logic [DATA_W/8-1:0]        s_tkeep,
  input  logic                       s_tlast,
  input  logic [DEST_W-1:0]          s_tdest,
  input  logic [QOS_W-1:0]           s_tuser,

  output logic [N-1:0]               head_valid,
  output logic [N-1:0][QOS_W-1:0]    head_qos,
  output logic [N-1:0][DATA_W-1:0]   rd_data,
  output logic [N-1:0][DATA_W/8-1:0] rd_keep,
  output logic [N-1:0]               rd_last,
  input  logic [N-1:0]               rd_pop,

  output logic                       evt_valid,
  output logic [1:0]                 evt_code
);
  localparam logic [1:0] EVT_OK = 2'd0, EVT_BAD_DEST = 2'd1, EVT_OVERSIZE = 2'd2, EVT_FULL = 2'd3;
  localparam int AW = $clog2(DEPTH);
  localparam int IW = $clog2(N);
  localparam int CW = $clog2(MAX_BEATS + 1);
  localparam int KW = DATA_W / 8;

  logic [QOS_W+DATA_W+KW:0] mem [DEPTH];
  logic [AW-1:0]            nxt [DEPTH];
  logic [DEPTH-1:0]         used, cur_mask, used_next, freed;
  logic [N-1:0][AW-1:0]     head, tail;     // first and last beat of each queue
  logic [N-1:0][AW:0]       pkts;           // complete packets in each queue

  logic              ready_en, in_pkt, dropping, lossy_q;
  logic [CW-1:0]     beat_cnt;
  logic [IW-1:0]     dest_q, dest;
  logic [QOS_W-1:0]  qos_q;
  logic [1:0]        reason_q, reason;
  logic [AW-1:0]     alloc, first_q, prev_q, first;
  logic              lossy, blocked, beat, bad_dest, oversize, new_drop, wr_en, commit;
  logic [N-1:0]      push, pop_last;

  // ------------------------------------------------------------ write side
  always_comb begin
    alloc = '0;
    for (int i = DEPTH - 1; i >= 0; i--) if (!used[i]) alloc = AW'(i);

    lossy    = in_pkt ? lossy_q : cfg_lossy;
    blocked  = &used;
    s_tready = ready_en && (dropping || lossy || !blocked);
    beat     = s_tvalid && s_tready;
    bad_dest = !in_pkt && (s_tdest >= DEST_W'(N));
    oversize = (beat_cnt == CW'(MAX_BEATS - 1)) && !s_tlast;
    new_drop = beat && !dropping && (bad_dest || oversize || blocked);
    reason   = bad_dest ? EVT_BAD_DEST : oversize ? EVT_OVERSIZE : EVT_FULL;
    wr_en    = beat && !dropping && !new_drop;
    commit   = wr_en && s_tlast;
    dest     = in_pkt ? dest_q : s_tdest[IW-1:0];
    first    = in_pkt ? first_q : alloc;

    push = '0;
    push[dest] = commit;
    freed = '0;
    for (int o = 0; o < N; o++) if (rd_pop[o]) freed[head[o]] = 1'b1;

    used_next = used & ~freed;
    if (new_drop) used_next = used_next & ~cur_mask;
    if (wr_en)    used_next[alloc] = 1'b1;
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
      first_q   <= '0;
      prev_q    <= '0;
      used      <= '0;
      cur_mask  <= '0;
      evt_valid <= 1'b0;
      evt_code  <= EVT_OK;
    end else begin
      ready_en  <= 1'b1;
      used      <= used_next;
      evt_valid <= beat && s_tlast;
      evt_code  <= commit ? EVT_OK : new_drop ? reason : reason_q;
      if (beat) begin
        in_pkt   <= !s_tlast;
        beat_cnt <= s_tlast ? '0 : beat_cnt + 1'b1;
        if (!in_pkt) begin
          lossy_q <= cfg_lossy;
          dest_q  <= s_tdest[IW-1:0];
          qos_q   <= s_tuser;
        end
        if (s_tlast) dropping <= 1'b0;
      end
      if (new_drop) begin
        cur_mask <= '0;
        dropping <= !s_tlast;
        reason_q <= reason;
      end
      if (wr_en) begin
        prev_q  <= alloc;
        first_q <= first;
        if (commit) cur_mask <= '0;
        else        cur_mask[alloc] <= 1'b1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (wr_en)           mem[alloc]  <= {in_pkt ? qos_q : s_tuser, s_tlast, s_tkeep, s_tdata};
    if (wr_en && in_pkt) nxt[prev_q] <= alloc;
    // Append the new packet to its queue. An empty queue has no tail to link from.
    if (commit && pkts[dest] != '0) nxt[tail[dest]] <= first;
  end

  // ------------------------------------------------------------ read side
  for (genvar o = 0; o < N; o++) begin : g_q
    assign head_valid[o] = (pkts[o] != '0);
    assign {head_qos[o], rd_last[o], rd_keep[o], rd_data[o]} = mem[head[o]];
    assign pop_last[o] = rd_pop[o] && rd_last[o];

    always_ff @(posedge clk) begin
      if (!rst_n) begin
        head[o] <= '0;
        tail[o] <= '0;
        pkts[o] <= '0;
      end else begin
        pkts[o] <= pkts[o] + (AW+1)'(push[o]) - (AW+1)'(pop_last[o]);
        if (push[o]) tail[o] <= alloc;
        // The queue is empty, or empties in this very cycle: the new packet is the head.
        if (push[o] && (pkts[o] == '0 || (pkts[o] == (AW+1)'(1) && pop_last[o]))) head[o] <= first;
        else if (rd_pop[o]) head[o] <= nxt[head[o]];
      end
    end
  end
endmodule
