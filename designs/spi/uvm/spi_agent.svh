class spi_driver extends uvm_driver #(spi_item);
    `uvm_component_utils(spi_driver)
    virtual spi_if vif;
    uvm_analysis_port #(spi_item) planned;
    bit corrupt_first;
    int unsigned next_id = 0;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        planned = new("planned", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual spi_if)::get(this, "", "vif", vif))
            `uvm_fatal("NO_VIF", "SPI driver interface not configured")
        void'(uvm_config_db#(bit)::get(this, "", "corrupt_first", corrupt_first));
    endfunction

    task run_phase(uvm_phase phase);
        spi_item expected;
        vif.reset();
        forever begin
            seq_item_port.get_next_item(req);
            // Copy stable expected values.
            expected = spi_item::type_id::create("expected");
            expected.mode = req.mode;
            expected.mtx = req.mtx;
            expected.stx = req.stx;
            expected.frame_id = next_id;
            planned.write(expected);
            $display("STIMULUS: id=%0d mode=%0d mtx=%02h stx=%02h",
                     next_id, req.mode, req.mtx, req.stx);
            // Drive host requests only.
            vif.drive_frame(req.mode, req.mtx, req.stx, corrupt_first && next_id == 0);
            next_id++;
            seq_item_port.item_done();
        end
    endtask
endclass

class spi_bus_monitor extends uvm_monitor;
    `uvm_component_utils(spi_bus_monitor)
    virtual spi_if vif;
    uvm_analysis_port #(spi_frame) observed;
    int unsigned next_id = 0;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        observed = new("observed", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual spi_if)::get(this, "", "vif", vif))
            `uvm_fatal("NO_VIF", "SPI bus monitor interface not configured")
    endfunction

    task run_phase(uvm_phase phase);
        spi_frame frame;
        logic previous_sclk;
        int unsigned cycle = 0;
        int unsigned last_edge, last_release;
        bit have_release = 0;
        // Observe settled master outputs.
        forever begin
            @(negedge vif.m_clk);
            cycle++;
            if (!vif.rst_n) begin
                frame = null;
                have_release = 0;
                continue;
            end
            if (vif.cs_n === 1'b0) begin
                if (frame == null) begin
                    frame = spi_frame::type_id::create("wire_frame");
                    frame.frame_id = next_id;
                    frame.mode = {vif.cpol, vif.cpha};
                    frame.mosi_word = '0;
                    frame.miso_word = '0;
                    frame.edges = 0;
                    frame.samples = 0;
                    frame.protocol_ok = (vif.sclk === vif.cpol);
                    if (have_release && cycle-last_release < 4)
                        frame.protocol_ok = 0;
                    last_edge = cycle;
                    previous_sclk = vif.sclk;
                end else begin
                    // Check frame mode stability.
                    if ({vif.cpol, vif.cpha} !== frame.mode)
                        frame.protocol_ok = 0;
                    if (vif.sclk !== previous_sclk) begin
                        // Check setup and edge spacing.
                        if (cycle-last_edge != 4)
                            frame.protocol_ok = 0;
                        last_edge = cycle;
                        frame.edges++;
                        previous_sclk = vif.sclk;
                        // Decode CPOL and CPHA.
                        if ((vif.sclk != frame.mode[1]) ^ frame.mode[0]) begin
                            frame.samples++;
                            frame.mosi_word = {frame.mosi_word[6:0], vif.mosi};
                            frame.miso_word = {frame.miso_word[6:0], vif.miso};
                            if (vif.miso_oe !== 1'b1 ||
                                (^{vif.mosi, vif.miso}) === 1'bx)
                                frame.protocol_ok = 0;
                        end
                    end
                end
            end else if (frame != null) begin
                // Check frame termination.
                if (vif.cs_n !== 1'b1 || vif.sclk !== frame.mode[1] ||
                    frame.edges != 16 || frame.samples != 8 || cycle-last_edge != 4)
                    frame.protocol_ok = 0;
                observed.write(frame);
                last_release = cycle;
                have_release = 1;
                next_id++;
                frame = null;
            end
        end
    endtask
endclass

class spi_host_monitor extends uvm_monitor;
    `uvm_component_utils(spi_host_monitor)
    virtual spi_if vif;
    uvm_analysis_port #(spi_host_result) observed;
    int unsigned next_id = 0;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        observed = new("observed", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual spi_if)::get(this, "", "vif", vif))
            `uvm_fatal("NO_VIF", "SPI host monitor interface not configured")
    endfunction

    task run_phase(uvm_phase phase);
        spi_host_result result;
        int before_count;
        forever begin
            @(negedge vif.cs_n);
            if (!vif.rst_n) continue;
            before_count = vif.valid_count;
            // Observe completed host responses.
            @(posedge vif.done);
            repeat (4) @(negedge vif.s_clk);
            result = spi_host_result::type_id::create("host_result");
            result.frame_id = next_id;
            result.mrx = vif.m_rx;
            result.srx = vif.s_rx;
            result.received = vif.valid_count - before_count;
            result.released = (vif.miso_oe === 1'b0);
            observed.write(result);
            next_id++;
        end
    endtask
endclass

class spi_agent extends uvm_agent;
    `uvm_component_utils(spi_agent)
    uvm_sequencer #(spi_item) sequencer;
    spi_driver driver;
    spi_bus_monitor bus_monitor;
    spi_host_monitor host_monitor;

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        bus_monitor = spi_bus_monitor::type_id::create("bus_monitor", this);
        host_monitor = spi_host_monitor::type_id::create("host_monitor", this);
        if (get_is_active() == UVM_ACTIVE) begin
            sequencer = new("sequencer", this);
            driver = spi_driver::type_id::create("driver", this);
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        if (get_is_active() == UVM_ACTIVE)
            driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction
endclass
