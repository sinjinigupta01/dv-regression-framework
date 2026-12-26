// Watches reset and the per-port packet verdicts; drives reset and mode on request.
class ctrl_event extends uvm_object;
  bit   is_reset;
  int   port;
  evt_e code;
  `uvm_object_utils(ctrl_event)
  function new(string name = "ctrl_event"); super.new(name); endfunction
endclass

class router_ctrl_agent extends uvm_agent;
  `uvm_component_utils(router_ctrl_agent)
  virtual ctrl_if vif;
  uvm_analysis_port #(ctrl_event) ap;
  function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(virtual ctrl_if)::get(this, "", "ctrl", vif)) `uvm_fatal("NOVIF", "ctrl_if missing")
  endfunction

  task run_phase(uvm_phase phase);
    ctrl_event e;
    bit was_reset;
    forever begin
      @(posedge vif.clk);
      if (vif.rst_n !== 1'b1) begin
        if (!was_reset) begin
          e = ctrl_event::type_id::create("e"); e.is_reset = 1; ap.write(e);
        end
        was_reset = 1;
        continue;
      end
      was_reset = 0;
      for (int i = 0; i < N; i++) if (vif.evt_valid[i]) begin
        e = ctrl_event::type_id::create("e"); e.port = i; e.code = evt_e'(vif.evt_code[i]); ap.write(e);
      end
    end
  endtask

  task reset(int cycles = 5);
    vif.rst_n <= 0;
    repeat (cycles) @(posedge vif.clk);
    vif.rst_n <= 1;
    @(posedge vif.clk);
  endtask
  task clocks(int n); repeat (n) @(posedge vif.clk); endtask
endclass
