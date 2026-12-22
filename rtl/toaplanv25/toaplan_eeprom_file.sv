// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_eeprom_file (
    input  wire logic        clk, cold_reset, select_board, enabled, held_in_reset,
    input  wire logic        download, upload, wr,
    input  wire logic [15:0] index,
    input  wire logic [26:0] address,
    input  wire logic [7:0]  data,
    output logic        ready, loading, wait_hps,
    output logic [7:0]  upload_data,
    output logic        store_write,
    output logic [5:0]  store_addr,
    output logic [15:0] store_data,
    input  wire logic        serial_busy,
    output wire             snapshot_done,
    output logic        inspect_read,
    output logic [5:0]  inspect_addr,
    input  wire logic [15:0] inspect_data
);
    localparam logic [15:0] NVRAM=16'd2, SEED=16'd3;
    wire rx_seed = enabled && download && index==SEED;
    wire rx = rx_seed || (enabled && ready && held_in_reset && download && index==NVRAM);
    logic rx_q, rx_bad, copying;
    logic [7:0] rx_count, high_byte;
    logic [6:0] copy_word;
    wire valid_byte = rx && wr && !rx_count[7] && address=={19'd0,rx_count};
    logic [15:0] staging[0:63];
    logic [15:0] copy_data;
    always @(posedge clk) begin
        if (valid_byte && address[0]) staging[address[6:1]] <= {high_byte,data};
        if (copying && !copy_word[6]) copy_data <= staging[copy_word[5:0]];
    end
    assign loading = rx || copying;
    assign store_write = copying && copy_word!=7'd0;
    assign store_addr = copy_word[5:0]-6'd1;
    assign store_data = copy_data;
    always_ff @(posedge clk) begin
        rx_q <= rx;
        if (cold_reset || select_board) begin
            rx_count <= 8'd0;
            rx_bad <= 1'b0;
            ready <= 1'b0;
            copying <= 1'b0;
            copy_word <= 7'd0;
        end else if (rx) begin
            if (rx_seed) ready <= 1'b0;
            // An index-2 file may carry a score tail after the EEPROM.
            if (wr && !valid_byte && (rx_seed || address<27'd128)) rx_bad <= 1'b1;
            if (valid_byte) begin
                rx_count <= rx_count+8'd1;
                if (!address[0]) high_byte <= data;
            end
        end else if (rx_q) begin
            copying <= rx_count==8'd128 && !rx_bad;
            copy_word <= 7'd0;
            rx_count <= 8'd0;
            rx_bad <= 1'b0;
        end else if (copying) begin
            if (copy_word==7'd64) begin
                copying <= 1'b0;
                ready <= 1'b1;
            end else copy_word <= copy_word+7'd1;
        end
    end

    wire tx = enabled && ready && upload && index==NVRAM;
    logic [6:0] snapshot_word;
    logic snapshot_ready;
    logic [15:0] snapshot[0:63];
    assign inspect_addr = snapshot_word[5:0];
    assign inspect_read = tx && !snapshot_ready && !serial_busy && !snapshot_word[6];
    assign snapshot_done = tx && !snapshot_ready && !serial_busy && snapshot_word==7'd64;
    assign wait_hps = copying || (tx && !snapshot_ready);
    logic [15:0] output_word;
    assign upload_data = tx && snapshot_ready && address<27'd128 ?
                         (address[0] ? output_word[7:0] : output_word[15:8]) : 8'hff;
    always @(posedge clk) begin
        if (tx && !snapshot_ready && !serial_busy && snapshot_word!=7'd0)
            snapshot[snapshot_word[5:0]-6'd1] <= inspect_data;
        output_word <= snapshot[address[6:1]];
    end
    always_ff @(posedge clk) begin
        if (cold_reset || !tx) begin
            snapshot_word <= 7'd0;
            snapshot_ready <= 1'b0;
        end else if (!snapshot_ready) begin
            // If programming begins mid-copy, retry after the whole write.
            if (serial_busy) snapshot_word <= 7'd0;
            else if (snapshot_word==7'd64) snapshot_ready <= 1'b1;
            else snapshot_word <= snapshot_word+7'd1;
        end
    end
endmodule
`default_nettype wire
