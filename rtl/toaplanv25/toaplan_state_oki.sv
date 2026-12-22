// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// J8's frozen state port: two 32-bit registers per word, then sixteen
// four-channel bit planes per word. Device 11:2 is diagnostic only.
module toaplan_state_oki (
    input  wire logic clk, rst, owned, frozen,
    input  wire logic capture_request, restore_valid,
    input  wire logic [3:0] index,
    input  wire logic [63:0] restore_word,
    output logic capture_valid, restore_ready,
    output logic [63:0] capture_word,
    input  wire logic [10:0] fraction,
    output logic set_fraction,
    output logic [10:0] restored_fraction,
    output logic rd, wr,
    output logic [7:0] device,
    output logic [15:0] slot,
    output logic [31:0] wr_data,
    input  wire logic [31:0] rd_data,
    input  wire logic ack
);
    logic active, done;
    logic [3:0] beat;
    logic [63:0] shift;
    wire planes = index>=10;
    wire [5:0] plane = {index[1:0]-2'd2,beat};
    wire [5:0] sub;
    wire last = planes ? &beat : beat[0];
    wire access = !rst && owned && frozen;
    wire board_fraction = index==4 && beat[0];
    wire pad = planes && plane>=62;
    wire local_slot = board_fraction || pad;

    function automatic logic [9:0] address(input logic [3:0] word_no, input logic half,
                                            input logic [5:0] n);
        case (word_no)
            0: return {half ? 4'd4 : 4'd1,6'd0};  // clock, serializer
            1: return {4'd2,5'd0,half};          // ROM
            2,3: return {4'd3,4'd0,word_no[0],half};
            4: return {4'd3,6'd4};               // command, board divider
            5: return {4'd6,5'd0,half};
            6: return {4'd6,5'd1,half};
            7: return {4'd6,5'd2,half};          // ADPCM pipeline
            8: return {4'd10,5'd0,half};         // mixer
            9: return {4'd11,5'd0,half};         // busy flags and counters
            default: begin
                if (n<44) return {4'd5,n};       // address, count, attenuation
                if (n<48) return {4'd8,4'd0,n[1:0]};
                if (n<60) return {4'd9,2'd0,n[3:0]};
                return {4'd7,5'd0,n[0]};
            end
        endcase
    endfunction
    wire [3:0] id;
    assign {id,sub} = address(index,beat[0],plane);
    assign device = {4'b0,id};
    assign slot = {10'd0,sub};
    assign wr_data = shift[31:0];
    assign restored_fraction = shift[10:0];
    assign set_fraction = access && active && restore_valid && board_fraction;
    assign rd = access && active && capture_request && !local_slot;
    assign wr = access && active && restore_valid && !local_slot;
    assign capture_word = shift;
    assign capture_valid = access && done && capture_request;
    assign restore_ready = access && done && restore_valid;

    // The board holds each request through its reply. J8 acknowledges reads
    // combinationally; a write is consumed at the rising edge without an ACK.
    wire [31:0] value = restore_valid || pad ? 32'd0 :
                        board_fraction ? {21'b0,fraction} : rd_data;
    always_ff @(posedge clk) begin
        done <= 1'b0;
        if (!access || done) active <= 1'b0;
        else if (!active) begin
            active <= capture_request || restore_valid;
            beat <= 0;
            shift <= restore_word;
        end else if (restore_valid || local_slot || ack) begin
            shift <= planes ? {value[3:0],shift[63:4]} : {value,shift[63:32]};
            beat <= beat+1'b1;
            if (last) begin
                done <= 1'b1;
                active <= 1'b0;
            end
        end
    end
endmodule
`default_nettype wire
