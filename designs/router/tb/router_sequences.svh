// Sends count packets on one source port; all shaping goes through the knobs.
class packet_seq extends uvm_sequence #(axis_packet);
  `uvm_object_utils(packet_seq)
  int unsigned count = 1, bad_pct = 0, over_pct = 0, gap_max = 0, len_max = MAX_BEATS;
  int fix_dest = -1, fix_qos = -1, fix_len = -1;
  bit stop;
  function new(string name = "packet_seq"); super.new(name); endfunction
  task body();
    axis_packet p;
    for (int unsigned i = 0; i < count && !stop; i++) begin
      p = axis_packet::type_id::create("p");
      p.bad_pct = bad_pct; p.over_pct = over_pct; p.gap_max = gap_max; p.len_max = len_max;
      p.fix_dest = fix_dest; p.fix_qos = fix_qos; p.fix_len = fix_len;
      start_item(p);
      if (!p.randomize()) `uvm_fatal("RAND", "packet randomization failed")
      finish_item(p);
    end
  endtask
endclass
