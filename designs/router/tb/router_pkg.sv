package router_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam int N = 4, MAX_BEATS = 16, STARVE_LIMIT = 8;
  typedef enum bit [1:0] {EVT_OK, EVT_BAD_DEST, EVT_OVERSIZE, EVT_FULL} evt_e;

  `include "axis_packet.svh"
  `include "axis_agents.svh"
  `include "router_ctrl_agent.svh"
  `include "router_coverage.svh"
  `include "router_scoreboard.svh"
  `include "router_env.svh"
  `include "router_sequences.svh"
  `include "router_tests.svh"
endpackage
