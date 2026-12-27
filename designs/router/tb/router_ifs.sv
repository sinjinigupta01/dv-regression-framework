interface axis_if (input logic clk, input logic rst_n);
  logic        tvalid, tready, tlast;
  logic [31:0] tdata;
  logic [3:0]  tkeep;
  logic [2:0]  tdest;
  logic [1:0]  tid, tuser;
endinterface

interface ctrl_if (input logic clk);
  logic                  rst_n;
  logic                  cfg_lossy;
  bit                    side_noise;   // ingress tdest/tuser may change after the first beat
  logic [3:0]            evt_valid;
  logic [3:0][1:0]       evt_code;
  logic [3:0][3:0][31:0] stat_cnt;
endinterface
