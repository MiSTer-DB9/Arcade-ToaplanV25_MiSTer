// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Byte-wide HPS download. Index 1 supplies the board before index 0 ROM data.
module toaplan_rom_loader (
    input  wire logic        clk, rst,
    input  wire logic        download, wr,
    input  wire logic [15:0] index,
    input  wire logic [26:0] address,
    input  wire logic [7:0]  data,
    output logic        wait_hps,
    output toaplan_profiles::board_t board_id,
    output logic        ready, fault, select_board,
    input  wire logic        mem_initialized, mem_busy,
    output logic        mem_preload, mem_write,
    output logic [25:0] mem_address,
    output logic [15:0] mem_data
);
    import toaplan_profiles::*;
    typedef enum logic [1:0] {EMPTY, PRIMARY, MIRROR, FINISH} state_t;
    state_t state;
    wire rom = download && index==16'd0;
    wire profile = download && index==16'd1;
    logic rom_d, profile_d, configured, complete, stream_error;
    board_t pending_id;
    logic [23:0] count;
    logic [7:0] byte_low;
    logic [25:0] primary_address;
    wire [25:0] mapped_address;
    wire mapped_valid;
    wire [23:0] image_bytes = toaplan_rom_pkg::image_size(board_id);
    // The TP-022 graphics dumps are word-swapped; program and samples
    // keep their original byte order in the shared SDRAM representation.
    features_t straps;
    assign straps = features(board_id);
    wire swap_graphics = straps.swap_graphics && address[23:0]>=24'h080000 && address[23:0]<oki_offset(board_id);

    toaplan_rom_layout map (.board_id(board_id),.byte_addr({address[23:1],1'b0}),
        .word_addr(mapped_address),.valid(mapped_valid));

    // A selector can be resent while playing. It belongs to the next ROM,
    // not the live game. Cold loads need the ID before auxiliary transfers.
    assign ready = !rst && !rom && complete && mem_initialized && state==EMPTY && !mem_busy;
    assign select_board = (profile && !complete) ||
                          (rom && !rom_d && configured && pending_id!=board_id);
    assign wait_hps = rom && (!mem_initialized || state!=EMPTY || mem_busy);
    assign mem_preload = !rst && (rom || state!=EMPTY || mem_busy);
    assign mem_write = !rst && mem_initialized && !mem_busy && (state==PRIMARY || state==MIRROR);
    assign mem_address = primary_address ^ (state==MIRROR ? toaplan_rom_pkg::MIRROR : 26'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            board_id <= BATSUGUN;
            pending_id <= BATSUGUN;
            rom_d <= 1'b0;
            profile_d <= 1'b0;
            configured <= 1'b0;
            complete <= 1'b0;
            stream_error <= 1'b0;
            fault <= 1'b0;
            count <= 24'd0;
            state <= EMPTY;
        end else begin
            rom_d <= rom;
            profile_d <= profile;
            if (profile) begin
                if (!profile_d) configured <= 1'b0;
                if (wr) begin
                    if (address==0 && data[7:3]==0 && supported(data[2:0])) begin
                        pending_id <= data[2:0];
                        if (!complete) board_id <= data[2:0];
                        configured <= 1'b1;
                        fault <= 1'b0;
                    end else begin
                        configured <= 1'b0;
                        fault <= 1'b1;
                    end
                end
            end
            if (rom) begin
                complete <= 1'b0;
                if (!rom_d) begin
                    if (configured) board_id <= pending_id;
                    count <= 24'd0;
                    stream_error <= !configured;
                    fault <= !configured;
                end
                if (wr) begin
                    if (wait_hps || !configured || address!={3'd0,rom_d ? count : 24'd0} || !mapped_valid) begin
                        stream_error <= 1'b1;
                        fault <= 1'b1;
                    end else begin
                        count <= address[23:0]+24'd1;
                        if (address[0]) begin
                            primary_address <= mapped_address;
                            mem_data <= swap_graphics ? {byte_low,data} : {data,byte_low};
                            state <= PRIMARY;
                        end else byte_low <= data;
                    end
                end
            end else if (rom_d) begin
                complete <= !stream_error && count==image_bytes;
                if (stream_error || count!=image_bytes) fault <= 1'b1;
            end
            if (mem_write) state <= state==PRIMARY ? MIRROR : FINISH;
            else if (state==FINISH && !mem_busy) state <= EMPTY;
        end
    end
endmodule
`default_nettype wire
