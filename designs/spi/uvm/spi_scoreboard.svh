`uvm_analysis_imp_decl(_expected)
`uvm_analysis_imp_decl(_serial)
`uvm_analysis_imp_decl(_host)

class spi_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(spi_scoreboard)
    uvm_analysis_imp_expected #(spi_item, spi_scoreboard) expected_imp;
    uvm_analysis_imp_serial #(spi_frame, spi_scoreboard) serial_imp;
    uvm_analysis_imp_host #(spi_host_result, spi_scoreboard) host_imp;
    uvm_analysis_port #(spi_frame) checked;
    spi_item expected_q[$];
    spi_frame serial_q[$];
    spi_host_result host_q[$];
    int unsigned compared = 0;
    int unsigned expected_count = 48;
    bit inject_mismatch;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        expected_imp = new("expected_imp", this);
        serial_imp = new("serial_imp", this);
        host_imp = new("host_imp", this);
        checked = new("checked", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        void'(uvm_config_db#(bit)::get(this, "", "inject_mismatch", inject_mismatch));
    endfunction

    function void write_expected(spi_item item);
        expected_q.push_back(item);
        reconcile();
    endfunction

    function void write_serial(spi_frame frame);
        serial_q.push_back(frame);
        reconcile();
    endfunction

    function void write_host(spi_host_result result);
        host_q.push_back(result);
        reconcile();
    endfunction

    function void reconcile();
        spi_item expected;
        spi_frame serial;
        spi_host_result host;
        // Match independent transaction streams.
        while (expected_q.size() && serial_q.size() && host_q.size()) begin
            expected = expected_q.pop_front();
            serial = serial_q.pop_front();
            host = host_q.pop_front();
            compared++;
            if (expected.frame_id != serial.frame_id ||
                expected.frame_id != host.frame_id ||
                expected.mode != serial.mode ||
                !serial.protocol_ok || host.received != 1 || !host.released) begin
                `uvm_error("SPI_PROTOCOL", $sformatf("frame=%0d serial=%0d host=%0d mode=%0d edges=%0d samples=%0d valid=%0d released=%0d protocol=%0d",
                    expected.frame_id, serial.frame_id, host.frame_id, serial.mode,
                    serial.edges, serial.samples, host.received, host.released, serial.protocol_ok))
            end else if (serial.mosi_word !== expected.mtx || host.srx !== expected.mtx ||
                         serial.miso_word !== expected.stx || host.mrx !== expected.stx) begin
                `uvm_error("SPI_DATA", $sformatf("frame=%0d expected_mosi=%02h wire_mosi=%02h slave_rx=%02h expected_miso=%02h wire_miso=%02h master_rx=%02h",
                    expected.frame_id, expected.mtx, serial.mosi_word, host.srx,
                    expected.stx, serial.miso_word, host.mrx))
            end else if (inject_mismatch && expected.frame_id == 0) begin
                // Inject checker-only control failure.
                `uvm_error("DEMO_MISMATCH", $sformatf("Scoreboard mismatch: expected 0x%02h actual 0x%02h",
                    expected.stx ^ 8'h01, host.mrx))
            end else begin
                checked.write(serial);
                `uvm_info("SPI_OK", $sformatf("frame=%0d mode=%0d mosi=%02h miso=%02h",
                    expected.frame_id, serial.mode, serial.mosi_word, serial.miso_word), UVM_LOW)
            end
        end
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        // Reject missing or extra transactions.
        if (compared != expected_count || expected_q.size() ||
            serial_q.size() || host_q.size())
            `uvm_error("SPI_COUNT", $sformatf("Compared %0d expected %0d pending planned=%0d bus=%0d host=%0d",
                compared, expected_count, expected_q.size(), serial_q.size(), host_q.size()))
    endfunction

    function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        $display("CHECKED: transfers=%0d", compared);
    endfunction
endclass
