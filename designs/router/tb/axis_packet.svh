class axis_packet extends uvm_sequence_item;
  // Knobs
  int unsigned bad_pct = 0, over_pct = 0, gap_max = 0, len_max = MAX_BEATS;
  int          fix_dest = -1, fix_qos = -1, fix_len = -1;

  rand bit [2:0]    dest;
  rand bit [1:0]    qos;
  rand int unsigned len;
  rand bit [3:0]    last_keep;
  rand bit          is_bad, is_over;
  rand int unsigned gap;            // max idle cycles before each beat
  bit [31:0]        data[];

  // Filled in by monitors
  int  port;
  bit  lossy;
  int  tid;
  evt_e verdict;
  longint t_first, t_last;

  constraint c_err {
    is_bad  dist {1 := bad_pct,  0 := 100 - bad_pct};
    is_over dist {1 := over_pct, 0 := 100 - over_pct};
  }
  constraint c_dest {
    if (fix_dest >= 0) dest == fix_dest;
    else if (is_bad)   dest inside {[N:7]};
    else               dest inside {[0:N-1]};
  }
  constraint c_qos  { if (fix_qos >= 0) qos == fix_qos; }
  constraint c_len  {
    if (fix_len > 0)   len == fix_len;
    else if (is_over)  len inside {[MAX_BEATS+1 : MAX_BEATS+8]};
    else               len inside {[1 : len_max]};
  }
  constraint c_keep { last_keep inside {4'h1, 4'h3, 4'h7, 4'hF}; }
  constraint c_gap  { gap <= gap_max; }

  `uvm_object_utils(axis_packet)
  function new(string name = "axis_packet"); super.new(name); endfunction

  function void post_randomize();
    data = new[len];
    foreach (data[i]) data[i] = $urandom;
  endfunction

  virtual function string convert2string();
    return $sformatf("port=%0d dest=%0d qos=%0d len=%0d keep=%h first=%h", port, dest, qos, data.size(), last_keep,
                     data.size() ? data[0] : 0);
  endfunction

  function bit same_payload(axis_packet o);
    if (qos != o.qos || last_keep != o.last_keep || data.size() != o.data.size()) return 0;
    foreach (data[i]) if (data[i] != o.data[i]) return 0;
    return 1;
  endfunction
endclass
