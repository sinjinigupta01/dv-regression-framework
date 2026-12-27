class base_test extends uvm_test;
  `uvm_component_utils(base_test)
  router_env env;
  int        voq = 1;
  int        cdc = 0;                    // 1: every port has its own clock
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    env = router_env::type_id::create("env", this);
    void'(uvm_config_db#(int)::get(this, "", "voq", voq));
    void'(uvm_config_db#(int)::get(this, "", "cdc", cdc));
    uvm_root::get().set_timeout(2ms);      // a deadlock becomes a UVM_FATAL
  endfunction

  task run_phase(uvm_phase phase);
    int seed;
    if ($value$plusargs("reg_seed=%d", seed)) $display("Regression seed: %0d", seed);
    phase.raise_objection(this);
    env.ctrl.vif.cfg_lossy <= 0;
    env.ctrl.reset();
    main();
    drain();
    phase.drop_objection(this);
  endtask

  virtual task main(); endtask

  // With port FIFOs, an accepted packet reaches the core later. The mode it was sent
  // under must stay until the core has judged it.
  task set_lossy(bit v);
    if (cdc != 0) begin
      for (int i = 0; i < 5000 && env.sb.pending() != 0; i++) env.ctrl.clocks(1);
      env.ctrl.clocks(2);
    end
    env.ctrl.vif.cfg_lossy <= v;
  endtask

  task drain();
    env.set_ready(100);
    env.ctrl.clocks(5);
    for (int i = 0; i < 5000 && env.sb.outstanding() != 0; i++) env.ctrl.clocks(1);
    env.ctrl.clocks(10);
  endtask

  // Same shaping on all four ports, in parallel.
  task traffic(int count, int bad = 0, int over = 0, int gap = 0, int len_max = MAX_BEATS, int dest = -1);
    packet_seq s [N];
    foreach (s[i]) begin
      s[i] = packet_seq::type_id::create($sformatf("s%0d", i));
      s[i].count = count; s[i].bad_pct = bad; s[i].over_pct = over; s[i].gap_max = gap;
      s[i].len_max = len_max; s[i].fix_dest = dest;
    end
    fork
      s[0].start(env.src[0].sqr);
      s[1].start(env.src[1].sqr);
      s[2].start(env.src[2].sqr);
      s[3].start(env.src[3].sqr);
    join
  endtask

  task send(int port, int dest, int qos, int len);
    packet_seq s = packet_seq::type_id::create("one");
    s.fix_dest = dest; s.fix_qos = qos; s.fix_len = len;
    s.start(env.src[port].sqr);
  endtask
endclass

class smoke_test extends base_test;               // every source to every destination, one at a time
  `uvm_component_utils(smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    for (int s = 0; s < N; s++) for (int d = 0; d < N; d++) send(s, d, (s + d) % 4, 1 + s * N + d);
  endtask
endclass

class random_test extends base_test;              // lossless mode, legal traffic, random stalls
  `uvm_component_utils(random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    repeat (6) begin
      env.set_ready($urandom_range(100, 25));
      traffic(40, .gap($urandom_range(3)));
    end
  endtask
endclass

class error_test extends base_test;               // bad destinations and oversized packets
  `uvm_component_utils(error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    env.set_ready(70);
    traffic(120, .bad(25), .over(25), .gap(1));
  endtask
endclass

class lossy_test extends base_test;               // overload in drop mode
  `uvm_component_utils(lossy_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    set_lossy(1);
    env.ctrl.clocks(2);
    env.set_ready(15); traffic(80, .bad(10), .over(10));
    env.set_ready(15); traffic(80, .len_max(2));             // descriptor FIFO fills first
    env.set_ready(90); traffic(60, .gap(2));
    if (env.sb.total_drop[EVT_FULL] == 0) `uvm_error("STIMULUS", "overload never caused a drop")
  endtask
endclass

class mode_switch_test extends base_test;         // cfg_lossy changes at any time, also mid-packet
  `uvm_component_utils(mode_switch_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    bit done;
    env.set_ready(30);
    fork
      begin traffic(150, .bad(5), .over(10), .gap(1)); done = 1; end
      while (!done) begin
        env.ctrl.clocks($urandom_range(12, 1));
        env.ctrl.vif.cfg_lossy <= $urandom_range(1);
      end
    join
  endtask
endclass

class qos_order_test extends base_test;           // black-box priority check at the pins
  `uvm_component_utils(qos_order_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    int prio [4] = '{0, 1, 2, 3};
    env.sb.keep_log = 1;
    for (int round = 0; round < 24; round++) begin
      int d = round % N;
      prio.shuffle();
      env.snk[d].drv.ready_pct = 0;
      env.ctrl.clocks(3);
      send(round % N, d, 0, 4);                               // blocker occupies the output
      env.ctrl.clocks(6);
      env.sb.out_log[d].delete();
      for (int s = 0; s < N; s++) send(s, d, prio[s], 3);     // four contenders, all QoS levels
      env.ctrl.clocks(6);
      env.snk[d].drv.ready_pct = 100;
      env.ctrl.clocks(60);
      if (env.sb.out_log[d].size() != 5) `uvm_error("QOS_COUNT", $sformatf("got %0d packets", env.sb.out_log[d].size()))
      else for (int k = 1; k < 5; k++) if (int'(env.sb.out_log[d][k].qos) != 4 - k)
        `uvm_error("QOS_ORDER", $sformatf("round %0d place %0d has qos %0d", round, k, env.sb.out_log[d][k].qos))
    end
  endtask
endclass

class starvation_test extends base_test;          // one QoS 0 flow against three QoS 3 flows
  `uvm_component_utils(starvation_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    int worst = 0;
    for (int victim = 0; victim < N; victim++) begin
      packet_seq s [N];
      int run = 0, served = 0;
      env.sb.keep_log = 1;
      env.sb.out_log[victim].delete();
      foreach (s[i]) begin
        s[i] = packet_seq::type_id::create("s");
        s[i].fix_dest = victim; s[i].len_max = 3;
        s[i].fix_qos = (i == victim) ? 0 : 3;
        s[i].count   = (i == victim) ? 10 : 60;
      end
      fork
        s[0].start(env.src[0].sqr); s[1].start(env.src[1].sqr);
        s[2].start(env.src[2].sqr); s[3].start(env.src[3].sqr);
      join
      drain();
      foreach (env.sb.out_log[victim][k]) begin
        if (env.sb.out_log[victim][k].tid == victim) begin served++; run = 0; end
        else if (served > 0 && served < 10) begin
          run++;
          if (run > worst) worst = run;
        end
      end
    end
    // Two QoS 0 flows against two QoS 3 flows: both become urgent and must share.
    // The arbiter checker enforces the worst-case bound on every grant.
    begin
      packet_seq s [N];
      foreach (s[i]) begin
        s[i] = packet_seq::type_id::create("s");
        s[i].fix_dest = 2; s[i].len_max = 2; s[i].fix_qos = (i < 2) ? 0 : 3; s[i].count = (i < 2) ? 12 : 60;
      end
      fork
        s[0].start(env.src[0].sqr); s[1].start(env.src[1].sqr);
        s[2].start(env.src[2].sqr); s[3].start(env.src[3].sqr);
      join
    end
    `uvm_info("STARVE", $sformatf("longest wait of the QoS 0 flow: %0d packets", worst), UVM_LOW)
    if (worst > STARVE_LIMIT + N) `uvm_error("STARVE", "low priority flow waited too long")
    if (worst < STARVE_LIMIT)     `uvm_error("STIMULUS", "contention too weak to exercise the guard")
  endtask
endclass

class reset_test extends base_test;               // reset at random points, then full recovery
  `uvm_component_utils(reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    repeat (25) begin
      bit done = 0;
      set_lossy($urandom_range(1));
      env.set_ready($urandom_range(100, 20));
      fork
        begin traffic($urandom_range(12, 1), .bad(10), .over(20), .gap(1)); done = 1; end
        begin
          env.ctrl.clocks($urandom_range(150, 3));
          env.sample_reset();
          env.ctrl.reset($urandom_range(6, 2));
        end
      join
    end
    set_lossy(0);
    env.ctrl.clocks(5);
    traffic(20);
  endtask
endclass

class reset_order_test extends base_test;         // the first tie after a reset must always go to port 0
  `uvm_component_utils(reset_order_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    env.sb.keep_log = 1;
    for (int round = 0; round < 16; round++) begin
      int d = round % N;
      send((round / N) % N, d, 1, 1);             // moves the round-robin pointer of output d
      env.ctrl.clocks(12);
      env.ctrl.reset(2);
      env.sb.out_log[d].delete();
      fork
        send(0, d, 1, 2); send(1, d, 1, 2); send(2, d, 1, 2); send(3, d, 1, 2);
      join
      env.ctrl.clocks(40);
      if (env.sb.out_log[d].size() != N) `uvm_error("RESET_COUNT", $sformatf("got %0d packets", env.sb.out_log[d].size()))
      else foreach (env.sb.out_log[d][k]) if (env.sb.out_log[d][k].tid != k)
        `uvm_error("RESET_ORDER", $sformatf("output %0d: place %0d went to port %0d", d, k, env.sb.out_log[d][k].tid))
    end
  endtask
endclass

class sideband_test extends base_test;            // tdest and tuser count on the first beat only
  `uvm_component_utils(sideband_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    env.ctrl.vif.side_noise <= 1;
    foreach (env.src[i]) env.src[i].drv.side_noise = 1;
    env.set_ready(60); traffic(80, .bad(10), .over(10), .gap(1));
    set_lossy(1);
    env.ctrl.clocks(2);
    env.set_ready(20); traffic(80, .bad(10), .over(10));
  endtask
endclass

class perf_test extends base_test;                // four disjoint flows of full packets, no stalls
  `uvm_component_utils(perf_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    packet_seq s [N];
    longint first, last, beats, lat;
    env.sb.keep_log = 1;
    send(0, 1, 0, 1);
    env.ctrl.clocks(20);
    lat = env.sb.out_log[1][0].t_first;
    // Both monitors count the same clock, so the difference is the latency in cycles.
    `uvm_info("PERF", $sformatf("latency, last beat in to first beat out, idle router: %0d cycles", lat - env.src[0].mon.last_done), UVM_LOW)
    foreach (s[i]) begin
      s[i] = packet_seq::type_id::create("s");
      s[i].fix_dest = (i + 1) % N; s[i].fix_len = MAX_BEATS; s[i].count = 100;
      env.sb.out_log[i].delete();
    end
    fork
      s[0].start(env.src[0].sqr); s[1].start(env.src[1].sqr);
      s[2].start(env.src[2].sqr); s[3].start(env.src[3].sqr);
    join
    drain();
    for (int o = 0; o < N; o++) begin
      beats = 0;
      first = env.sb.out_log[o][0].t_first;
      foreach (env.sb.out_log[o][k]) begin beats += env.sb.out_log[o][k].data.size(); last = env.sb.out_log[o][k].t_last; end
      `uvm_info("PERF", $sformatf("output %0d: %0d beats in %0d cycles = %0.1f%% of line rate", o, beats, last - first + 1,
                100.0 * beats / (last - first + 1)), UVM_LOW)
      if (100 * beats < 93 * (last - first + 1)) `uvm_error("PERF", "throughput below 93% of line rate")
    end
  endtask
endclass

class hol_test extends base_test;                 // head-of-line blocking, directed
  `uvm_component_utils(hol_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    int before_, moved;
    for (int s = 0; s < N; s++) begin
      int stuck = (s + 1) % N;
      env.snk[stuck].drv.ready_pct = 0;           // one output stops
      env.ctrl.clocks(3);
      repeat (2) send(s, stuck, 3, 4);            // two packets wait for it
      before_ = env.sb.total_out;
      for (int d = 0; d < N; d++) if (d != stuck) send(s, d, 0, 4);
      env.ctrl.clocks(40);
      moved = env.sb.total_out - before_;
      if (moved != (voq ? 3 : 0))
        `uvm_error("HOL", $sformatf("source %0d: %0d of 3 packets passed the stalled output", s, moved))
      env.snk[stuck].drv.ready_pct = 100;
      env.ctrl.clocks(60);
    end
    `uvm_info("HOL", $sformatf("packets for free outputs that passed a stalled one: %0d of 3", moved), UVM_LOW)
  endtask
endclass

class load_test extends base_test;                // saturated inputs, uniform random destinations
  `uvm_component_utils(load_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task main();
    int lens [3] = '{2, 4, 16};
    foreach (lens[l]) begin
      packet_seq s [N];
      longint b0 = 0, b1 = 0;
      int window = 4000;
      foreach (s[i]) begin
        s[i] = packet_seq::type_id::create("s");
        s[i].count = 1000000; s[i].fix_len = lens[l];
      end
      fork
        s[0].start(env.src[0].sqr); s[1].start(env.src[1].sqr);
        s[2].start(env.src[2].sqr); s[3].start(env.src[3].sqr);
        begin
          env.ctrl.clocks(300);
          foreach (env.snk[i]) b0 += env.snk[i].mon.beats;
          env.ctrl.clocks(window);
          foreach (env.snk[i]) b1 += env.snk[i].mon.beats;
          foreach (s[i]) s[i].stop = 1;
        end
      join
      `uvm_info("LOAD", $sformatf("voq=%0d packet_beats=%0d throughput=%0.1f%% of line rate", voq, lens[l],
                100.0 * (b1 - b0) / (N * window)), UVM_LOW)
      drain();
    end
  endtask
endclass
