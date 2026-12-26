class router_coverage extends uvm_component;
  `uvm_component_utils(router_coverage)

  covergroup cg_forward with function sample(int src, int dst, int qos, int len, bit [3:0] keep);
    option.per_instance = 1;
    cp_src:  coverpoint src { bins p[] = {[0:3]}; }
    cp_dst:  coverpoint dst { bins p[] = {[0:3]}; }
    cp_qos:  coverpoint qos { bins q[] = {[0:3]}; }
    cp_len:  coverpoint len { bins one = {1}; bins short_ = {[2:7]}; bins long_ = {[8:15]}; bins max = {16}; }
    cp_keep: coverpoint keep { bins b1 = {1}; bins b2 = {3}; bins b3 = {7}; bins b4 = {15}; }
    x_route:    cross cp_src, cp_dst, cp_qos;
    x_len_keep: cross cp_len, cp_keep;
  endgroup

  covergroup cg_drop_lossless with function sample(int src, int code);
    option.per_instance = 1;
    cp_src:  coverpoint src  { bins p[] = {[0:3]}; }
    cp_code: coverpoint code { bins ok = {0}; bins bad_dest = {1}; bins oversize = {2}; }
    x_src_code: cross cp_src, cp_code;
  endgroup

  covergroup cg_drop_lossy with function sample(int src, int code);
    option.per_instance = 1;
    cp_src:  coverpoint src  { bins p[] = {[0:3]}; }
    cp_code: coverpoint code { bins ok = {0}; bins bad_dest = {1}; bins oversize = {2}; bins full = {3}; }
    x_src_code: cross cp_src, cp_code;
  endgroup

  covergroup cg_reset with function sample(bit in_mid, bit out_mid);
    option.per_instance = 1;
    cp_in:  coverpoint in_mid  { bins idle = {0}; bins mid_packet = {1}; }
    cp_out: coverpoint out_mid { bins idle = {0}; bins mid_packet = {1}; }
    x_in_out: cross cp_in, cp_out;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_forward = new; cg_drop_lossless = new; cg_drop_lossy = new; cg_reset = new;
  endfunction

  function void sample_packet(axis_packet p);
    if (p.verdict == EVT_OK) cg_forward.sample(p.port, int'(p.dest), int'(p.qos), p.data.size(), p.last_keep);
    if (p.lossy) cg_drop_lossy.sample(p.port, int'(p.verdict));
    else         cg_drop_lossless.sample(p.port, int'(p.verdict));
  endfunction
endclass
