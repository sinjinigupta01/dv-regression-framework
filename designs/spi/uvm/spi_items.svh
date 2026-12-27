class spi_item extends uvm_sequence_item;
    `uvm_object_utils(spi_item)
    bit [1:0] mode;
    rand bit [7:0] mtx, stx;
    int unsigned frame_id;

    function new(string name = "spi_item");
        super.new(name);
    endfunction
endclass

class spi_frame extends uvm_sequence_item;
    `uvm_object_utils(spi_frame)
    bit [1:0] mode;
    logic [7:0] mosi_word, miso_word;
    int unsigned frame_id, edges, samples;
    bit protocol_ok;

    function new(string name = "spi_frame");
        super.new(name);
    endfunction
endclass

class spi_host_result extends uvm_sequence_item;
    `uvm_object_utils(spi_host_result)
    logic [7:0] mrx, srx;
    int unsigned frame_id, received;
    bit released;

    function new(string name = "spi_host_result");
        super.new(name);
    endfunction
endclass
