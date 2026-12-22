// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_main_ram (
    input  wire logic        clk, rst, owned,
    input  var toaplan_profiles::board_t board_id,
    output logic [13:0] word_count,
    input  wire logic [13:0] word_index,
    input  wire logic        capture_request, restore_valid,
    output logic        capture_valid, restore_ready,
    input  wire logic [63:0] restore_word,
    output logic [63:0] capture_word,

    output logic        state_req, state_write,
    output logic [1:0]  state_bank,
    output logic [14:0] state_addr,
    output logic [15:0] state_data,
    input  wire logic        state_ready, state_done,
    input  wire logic [15:0] state_q
);
    import toaplan_profiles::*;
    localparam logic [1:0] WORK=2'd0, SHARED=2'd1, PALETTE=2'd2, CONTROL=2'd3;
    // First restore the sound-release latch. Byte-wide shared RAM is packed
    // eight bytes per file word; word-wide RAM is packed four words per word.
    wire control_saved = !v25_bus_hold(board_id);
    wire [13:0] shared_start = 14'(work_bytes(board_id) >> 3) + 14'(control_saved);
    wire [13:0] palette_start = shared_start + 14'(shared_bytes(board_id) >> 3);
    assign word_count = supported(board_id) ? palette_start + 14'd512 : 14'd0;
    wire [13:0] work_index = word_index-14'(control_saved);
    wire [13:0] shared_index = word_index-shared_start;
    wire [13:0] palette_index = word_index-palette_start;

    typedef enum logic [1:0] {IDLE, ISSUE, RESPONSE, COMPLETE} phase_t;
    phase_t phase;
    logic [2:0] remaining;
    logic [63:0] packed_data;
    assign state_req = !rst && owned && phase==ISSUE;
    assign state_data = packed_data[15:0];
    assign capture_valid = !rst && owned && phase==COMPLETE && !state_write;
    assign restore_ready = !rst && owned && phase==COMPLETE && state_write;
    assign capture_word = packed_data;

    always_ff @(posedge clk) begin
        if (rst || !owned) phase <= IDLE;
        else case (phase)
            IDLE: if ((capture_request || restore_valid) && word_index<word_count) begin
                state_write <= restore_valid;
                packed_data <= restore_valid ? restore_word : 64'd0;
                if (word_index==0 && control_saved) begin
                    state_bank <= CONTROL;
                    state_addr <= 0;
                    remaining <= 0;
                end else if (word_index<shared_start) begin
                    state_bank <= WORK;
                    state_addr <= {work_index[12:0],2'b00};
                    remaining <= 3'd3;
                end else if (word_index<palette_start) begin
                    state_bank <= SHARED;
                    state_addr <= {shared_index[11:0],3'b000};
                    remaining <= 3'd7;
                end else begin
                    state_bank <= PALETTE;
                    state_addr <= {4'd0,palette_index[8:0],2'b00};
                    remaining <= 3'd3;
                end
                phase <= ISSUE;
            end
            ISSUE: if (state_ready) phase <= RESPONSE;
            RESPONSE: if (state_done) begin
                if (state_write) packed_data <= state_bank==SHARED ? packed_data >> 8 : packed_data >> 16;
                else case (state_bank)
                    CONTROL: packed_data <= {63'd0,state_q[0]};
                    SHARED: packed_data <= {state_q[7:0],packed_data[63:8]};
                    default: packed_data <= {state_q,packed_data[63:16]};
                endcase
                if (remaining==0) phase <= COMPLETE;
                else begin
                    remaining <= remaining - 1'b1;
                    state_addr <= state_addr + 1'b1;
                    phase <= ISSUE;
                end
            end
            COMPLETE: phase <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
