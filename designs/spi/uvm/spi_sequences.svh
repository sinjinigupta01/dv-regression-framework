class spi_directed_sequence extends uvm_sequence #(spi_item);
    `uvm_object_utils(spi_directed_sequence)

    function new(string name = "spi_directed_sequence");
        super.new(name);
    endfunction

    task send(input bit [1:0] mode, input bit [7:0] mtx, stx);
        spi_item item;
        item = spi_item::type_id::create("directed_item");
        start_item(item);
        item.mode = mode;
        item.mtx = mtx;
        item.stx = stx;
        finish_item(item);
    endtask

    task body();
        // Cover patterns in each mode.
        for (int mode = 0; mode < 4; mode++) begin
            send(2'(mode), 8'h00, 8'hff);
            send(2'(mode), 8'hff, 8'h00);
            send(2'(mode), 8'haa, 8'h55);
            send(2'(mode), 8'h96, 8'h69);
        end
    endtask
endclass

class spi_random_sequence extends uvm_sequence #(spi_item);
    `uvm_object_utils(spi_random_sequence)

    function new(string name = "spi_random_sequence");
        super.new(name);
    endfunction

    task body();
        spi_item item;
        // Randomize payloads across modes.
        for (int mode = 0; mode < 4; mode++) begin
            for (int i = 0; i < 8; i++) begin
                item = spi_item::type_id::create($sformatf("random_%0d_%0d", mode, i));
                start_item(item);
                item.mode = 2'(mode);
                if (!item.randomize())
                    `uvm_fatal("RANDOMIZE", "SPI item randomization failed")
                finish_item(item);
            end
        end
    endtask
endclass
