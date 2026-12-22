// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Each slot has one outstanding read. A sprite slot uses stream 0; a tile
// slot retains one pair per plane so interleaving doesn't evict its neighbor.
module toaplan_gfx_slot (
    input  wire logic        clk, rst,
    input  wire logic        request,
    output wire logic        ready,
    input  wire logic [1:0]  stream,
    input  wire logic [21:0] address,
    input  wire logic [7:0]  req_tag,
    output wire logic        response,
    input  wire logic        consume,
    output logic [7:0]       rsp_tag,
    output logic [31:0]      data,
    output wire logic        slot_read,
    output wire logic [22:0] slot_address,
    input  wire logic        slot_busy, slot_done,
    input  wire logic [63:0] slot_data
);
    logic [2:0] valid;
    logic [19:0] key[0:2];
    logic [63:0] pair_data[0:2];
    logic [19:0] fill_key;
    logic [1:0] owner;
    logic pending, upper, reply;

    // Address is a byte offset into one plane half. Bit 4 chooses the
    // neighboring code, packed into the upper two beats by the ROM loader.
    wire [19:0] line = {address[21:5],address[3:1]};
    wire hit = valid[stream] && key[stream]==line;
    wire [63:0] cached = pair_data[stream];
    assign slot_address = {1'b0,line,2'b00};
    assign ready = !rst && !pending && !reply && !slot_busy;
    assign slot_read = request && ready && !hit;
    assign response = !rst && reply;

`ifdef TOAPLAN_PROTOCOL_CHECKS
    logic outstanding, stalled;
    logic [7:0] accepted_tag;
    logic [31:0] stalled_data;
    always_ff @(posedge clk) begin
        if (rst) begin
            outstanding <= 0;
            stalled <= 0;
        end else begin
            if (request && ready) begin
                if (outstanding || stream==3) $fatal(1,"Invalid graphics slot admission");
                outstanding <= 1;
                accepted_tag <= req_tag;
            end
            if (response && (!outstanding || rsp_tag!==accepted_tag)) $fatal(1,"Wrong graphics response owner");
            if (stalled && (!response || data!==stalled_data)) $fatal(1,"Graphics reply changed under stall");
            if (response && consume) outstanding <= 0;
            stalled <= response && !consume;
            stalled_data <= data;
        end
    end
`endif

    always_ff @(posedge clk) begin
        if (rst) begin
            valid <= '0;
            reply <= 1'b0;
            pending <= 1'b0;
        end else if (request && ready) begin
            rsp_tag <= req_tag;
            pending <= !hit;
            reply <= hit;
            if (hit) data <= address[4] ? cached[63:32] : cached[31:0];
            else begin
                fill_key <= line;
                upper <= address[4];
                owner <= stream;
            end
        end else if (pending && slot_done) begin
            pending <= 1'b0;
            reply <= 1'b1;
            data <= upper ? slot_data[63:32] : slot_data[31:0];
            valid[owner] <= 1'b1;
            key[owner] <= fill_key;
            pair_data[owner] <= slot_data;
        end else if (response && consume) reply <= 1'b0;
    end
endmodule
`default_nettype wire
