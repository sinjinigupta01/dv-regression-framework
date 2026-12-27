class spi_env extends uvm_env;
    `uvm_component_utils(spi_env)
    spi_agent agent;
    spi_scoreboard scoreboard;
    spi_coverage coverage_collector;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        agent = spi_agent::type_id::create("agent", this);
        scoreboard = spi_scoreboard::type_id::create("scoreboard", this);
        coverage_collector = spi_coverage::type_id::create("coverage_collector", this);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        agent.driver.planned.connect(scoreboard.expected_imp);
        agent.bus_monitor.observed.connect(scoreboard.serial_imp);
        agent.host_monitor.observed.connect(scoreboard.host_imp);
        scoreboard.checked.connect(coverage_collector.analysis_export);
    endfunction
endclass

class spi_base_test extends uvm_test;
    `uvm_component_utils(spi_base_test)
    spi_env env;
    bit inject_mismatch, corrupt_first;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        uvm_config_db#(bit)::set(this, "env.scoreboard", "inject_mismatch", inject_mismatch);
        uvm_config_db#(bit)::set(this, "env.agent.driver", "corrupt_first", corrupt_first);
        env = spi_env::type_id::create("env", this);
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        super.end_of_elaboration_phase(phase);
        uvm_top.print_topology();
    endfunction

    task run_phase(uvm_phase phase);
        spi_directed_sequence directed;
        spi_random_sequence randomized;
        int seed;
        phase.raise_objection(this);
        if ($value$plusargs("reg_seed=%d", seed))
            $display("Regression seed: %0d", seed);
        directed = spi_directed_sequence::type_id::create("directed");
        randomized = spi_random_sequence::type_id::create("randomized");
        // Run directed then random.
        directed.start(env.agent.sequencer);
        randomized.start(env.agent.sequencer);
        phase.drop_objection(this);
    endtask
endclass

class spi_uvm_test extends spi_base_test;
    `uvm_component_utils(spi_uvm_test)
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
endclass

class spi_checker_fault_test extends spi_base_test;
    `uvm_component_utils(spi_checker_fault_test)
    function new(string name, uvm_component parent);
        super.new(name, parent);
        inject_mismatch = 1;
    endfunction
endclass

class spi_wire_fault_test extends spi_base_test;
    `uvm_component_utils(spi_wire_fault_test)
    function new(string name, uvm_component parent);
        super.new(name, parent);
        corrupt_first = 1;
    endfunction
endclass
