typedef uvm_sequencer #(axis_packet) axis_sequencer;

// ---------------------------------------------------------------- monitor
class axis_monitor extends uvm_monitor;
  `uvm_component_utils(axis_monitor)
  virtual axis_if vif;
  virtual ctrl_if ctrl;
  uvm_analysis_port #(axis_packet) ap;
  int  port;
  bit  is_output;
  bit  mid_packet;
  longint cycle, last_done, beats;

  function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction

  task run_phase(uvm_phase phase);
    axis_packet p;
    bit [31:0] q[$];
    forever begin
      @(posedge vif.clk);
      cycle++;
      if (!vif.rst_n) begin
        p = null; q.delete(); mid_packet = 0;
        continue;
      end
      if (!(vif.tvalid && vif.tready)) continue;
      beats++;
      if (p == null) begin
        p = axis_packet::type_id::create("p");
        p.port    = port;
        p.dest    = is_output ? 3'(port) : vif.tdest;
        p.tid     = is_output ? int'(vif.tid) : port;
        p.qos     = vif.tuser;
        p.lossy   = ctrl.cfg_lossy;
        p.t_first = cycle;
      end
      q.push_back(vif.tdata);
      mid_packet = !vif.tlast;
      if (vif.tlast) begin
        p.last_keep = vif.tkeep;
        p.t_last    = cycle;
        last_done   = cycle;
        p.data = new[q.size()];
        foreach (p.data[i]) p.data[i] = q[i];
        q.delete();
        ap.write(p);
        p = null;
      end
    end
  endtask
endclass

// ---------------------------------------------------------------- source
class axis_source_driver extends uvm_driver #(axis_packet);
  `uvm_component_utils(axis_source_driver)
  virtual axis_if vif;
  bit side_noise;       // random tdest/tuser after the first beat
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  task run_phase(uvm_phase phase);
    idle();
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  task idle();
    vif.tvalid <= 0; vif.tlast <= 0; vif.tdata <= 0; vif.tkeep <= 0; vif.tdest <= 0; vif.tuser <= 0;
  endtask

  // A packet cut by reset is abandoned; the scoreboard forgets it as well.
  task drive(axis_packet p);
    while (vif.rst_n !== 1'b1) @(posedge vif.clk);
    foreach (p.data[i]) begin
      if (p.gap) repeat ($urandom_range(p.gap)) begin
        @(posedge vif.clk);
        if (!vif.rst_n) return;
      end
      vif.tvalid <= 1;
      vif.tdata  <= p.data[i];
      vif.tlast  <= (i == p.data.size() - 1);
      vif.tkeep  <= (i == p.data.size() - 1) ? p.last_keep : 4'hF;
      vif.tdest  <= (side_noise && i > 0) ? 3'($urandom) : p.dest;
      vif.tuser  <= (side_noise && i > 0) ? 2'($urandom) : p.qos;
      do @(posedge vif.clk); while (vif.rst_n && !vif.tready);
      vif.tvalid <= 0;
      if (!vif.rst_n) return;
    end
  endtask
endclass

class axis_source_agent extends uvm_agent;
  `uvm_component_utils(axis_source_agent)
  axis_source_driver drv;
  axis_sequencer     sqr;
  axis_monitor       mon;
  int                port;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    virtual axis_if vif;
    virtual ctrl_if ctrl;
    if (!uvm_config_db#(virtual axis_if)::get(this, "", "vif", vif))   `uvm_fatal("NOVIF", "axis_if missing")
    if (!uvm_config_db#(virtual ctrl_if)::get(this, "", "ctrl", ctrl)) `uvm_fatal("NOVIF", "ctrl_if missing")
    drv = axis_source_driver::type_id::create("drv", this);
    sqr = axis_sequencer::type_id::create("sqr", this);
    mon = axis_monitor::type_id::create("mon", this);
    drv.vif = vif; mon.vif = vif; mon.ctrl = ctrl; mon.port = port;
  endfunction
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// ---------------------------------------------------------------- sink
// Reactive: only drives tready. ready_pct can be changed while running.
class axis_sink_driver extends uvm_component;
  `uvm_component_utils(axis_sink_driver)
  virtual axis_if vif;
  int unsigned ready_pct = 100;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task run_phase(uvm_phase phase);
    vif.tready <= 0;
    forever begin
      @(posedge vif.clk);
      vif.tready <= ($urandom_range(99) < ready_pct);
    end
  endtask
endclass

class axis_sink_agent extends uvm_agent;
  `uvm_component_utils(axis_sink_agent)
  axis_sink_driver drv;
  axis_monitor     mon;
  int              port;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    virtual axis_if vif;
    virtual ctrl_if ctrl;
    if (!uvm_config_db#(virtual axis_if)::get(this, "", "vif", vif))   `uvm_fatal("NOVIF", "axis_if missing")
    if (!uvm_config_db#(virtual ctrl_if)::get(this, "", "ctrl", ctrl)) `uvm_fatal("NOVIF", "ctrl_if missing")
    drv = axis_sink_driver::type_id::create("drv", this);
    mon = axis_monitor::type_id::create("mon", this);
    drv.vif = vif; mon.vif = vif; mon.ctrl = ctrl; mon.port = port; mon.is_output = 1;
  endfunction
endclass
