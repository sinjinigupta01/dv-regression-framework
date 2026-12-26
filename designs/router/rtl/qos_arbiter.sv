// Packet arbiter: strict priority, round-robin among equals, starvation guard.
//
// A requester that loses STARVE_LIMIT grants becomes "urgent" and outranks every
// QoS level until served. Several urgent requesters share by round-robin.
// Worst case, a requester loses STARVE_LIMIT + N - 1 grants before it wins.
module qos_arbiter #(
  parameter int N            = 4,
  parameter int QOS_W        = 2,
  parameter int STARVE_LIMIT = 8    // >= N
) (
  input  logic                    clk,
  input  logic                    rst_n,
  input  logic                    en,       // output is free: a grant is taken this cycle
  input  logic [N-1:0]            req,
  input  logic [N-1:0][QOS_W-1:0] qos,
  output logic                    gnt_valid,
  output logic [$clog2(N)-1:0]    gnt_idx
);
  localparam int IW = $clog2(N);
  localparam int SW = $clog2(STARVE_LIMIT + 1);

  logic [N-1:0][SW-1:0]  lost;       // grants lost since last served
  logic [N-1:0][QOS_W:0] level;      // {urgent, qos}
  logic [QOS_W:0]        best;
  logic [IW-1:0]         rr_ptr;     // first index to consider
  logic [IW-1:0]         scan;

  always_comb begin
    best = '0;
    for (int i = 0; i < N; i++) begin
      level[i] = (lost[i] == SW'(STARVE_LIMIT)) ? {1'b1, {QOS_W{1'b0}}} : {1'b0, qos[i]};
      if (req[i] && level[i] > best) best = level[i];
    end
    gnt_valid = en && (|req);
    gnt_idx   = '0;
    scan      = '0;
    // Walk backwards so the candidate closest to rr_ptr is assigned last and wins.
    for (int k = N - 1; k >= 0; k--) begin
      scan = rr_ptr + IW'(k);
      if (req[scan] && level[scan] == best) gnt_idx = scan;
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rr_ptr <= '0;
      lost   <= '0;
    end else if (gnt_valid) begin
      rr_ptr <= gnt_idx + 1'b1;
      for (int i = 0; i < N; i++) begin
        if (IW'(i) == gnt_idx) lost[i] <= '0;
        else if (req[i] && lost[i] != SW'(STARVE_LIMIT)) lost[i] <= lost[i] + 1'b1;
      end
    end
  end
endmodule
