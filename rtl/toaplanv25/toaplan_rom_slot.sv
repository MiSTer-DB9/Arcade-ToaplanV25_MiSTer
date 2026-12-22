// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// IKA busy/completion to an ordered, backpressured one-word service.
module toaplan_rom_slot #(
    parameter int WIDTH=16,
    parameter int TAG_WIDTH=8
) (
    input  wire logic                 clk, rst,
    input  wire logic                 request,
    output logic                 ready,
    input  wire logic [TAG_WIDTH-1:0] req_tag,
    output logic                 response,
    input  wire logic                 consume,
    output logic [TAG_WIDTH-1:0] rsp_tag,
    output logic [WIDTH-1:0]     data,
    output logic                 slot_read,
    input  wire logic                 slot_busy, slot_done,
    input  wire logic [WIDTH-1:0]     slot_data
);
    logic pending, reply;
    assign ready = !rst && !slot_busy && !pending && !reply;
    assign slot_read = request && ready;
    assign response = !rst && reply;
    always_ff @(posedge clk) begin
        if (rst) begin
            pending <= 1'b0;
            reply <= 1'b0;
        end else if (slot_read) begin
            pending <= 1'b1;
            rsp_tag <= req_tag;
        end else if (pending && slot_done) begin
            pending <= 1'b0;
            reply <= 1'b1;
            data <= slot_data;
        end else if (response && consume) reply <= 1'b0;
    end
endmodule
`default_nettype wire
