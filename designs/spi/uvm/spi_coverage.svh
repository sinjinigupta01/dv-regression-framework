class spi_coverage extends uvm_subscriber #(spi_frame);
    `uvm_component_utils(spi_coverage)

    // Cross mode with observed patterns.
    covergroup traffic_cg with function sample(bit [1:0] mode, bit [1:0] mosi_kind, miso_kind);
        option.per_instance = 1;
        mode_cp: coverpoint mode;
        mosi_cp: coverpoint mosi_kind;
        miso_cp: coverpoint miso_kind;
        mode_mosi: cross mode_cp, mosi_cp;
        mode_miso: cross mode_cp, miso_cp;
    endgroup

    function new(string name, uvm_component parent);
        super.new(name, parent);
        traffic_cg = new();
    endfunction

    function automatic int pattern(logic [7:0] value);
        case (value)
            8'h00: return 0;
            8'hff: return 1;
            8'h55, 8'haa: return 2;
            default: return 3;
        endcase
    endfunction

    function void write(spi_frame frame);
        int mosi_kind, miso_kind;
        mosi_kind = pattern(frame.mosi_word);
        miso_kind = pattern(frame.miso_word);
        traffic_cg.sample(frame.mode, 2'(mosi_kind), 2'(miso_kind));
    endfunction

    function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        `uvm_info("SPI_COVERAGE", $sformatf("Traffic covergroup %.1f%%",
                  traffic_cg.get_inst_coverage()), UVM_LOW)
    endfunction
endclass
