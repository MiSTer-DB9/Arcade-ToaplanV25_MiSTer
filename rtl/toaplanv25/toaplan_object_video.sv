// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_object_video (
    input  wire logic        clk, rst, pixel_ce,
    input  wire logic [1:0]  rom_high_mask,
    input  wire logic [8:0]  x, y,
    input  wire logic        capture_start,
    input  wire logic [15:0] scroll_x, scroll_y,
    input  wire logic        flip_x, flip_y,
    input  wire logic [8:0]  origin_x, origin_y,
    output logic        live_read,
    output logic [7:0]  live_index,
    input  wire logic        live_valid,
    input  wire logic [63:0] live_entry,
    output logic        gfx_valid,
    input  wire logic        gfx_ready,
    output logic [21:0] gfx_addr,
    output logic [7:0]  gfx_tag,
    input  wire logic        gfx_response,
    output logic        gfx_consume,
    input  wire logic [31:0] gfx_data,
    input  wire logic [7:0]  gfx_response_tag,
    output logic [14:0] pixel,
    output logic        missed, fault,
    output logic        probe_finished
);
    wire boundary = pixel_ce && x==9'd431;
    // Phase 3 ages: latest completed descriptor capture (1), live X/Y (0).
    // Publish in blanking before row zero; never queue another frame.
    wire publish = boundary && y==toaplan_profiles::RASTER_LAST_Y-9'd1;
    wire [8:0] next_row = y==toaplan_profiles::RASTER_LAST_Y ? 9'd0 : y+9'd1;
    wire draw_row = pixel_ce && x<=9'd15 && next_row<9'd240;
    wire pending, capture_ready;
    wire object_read, object_valid;
    wire [7:0] object_index;
    wire [63:0] object_entry;
    logic active, admitted, capture_fault, missed_start;
    wire available, missed_row, line_fault;
    wire launch = active && draw_row && available && !admitted;
    assign missed = missed_start || missed_row;
    assign fault = capture_fault || line_fault;

    always_ff @(posedge clk) begin
        if (rst) begin
            active <= 1'b0;
            admitted <= 1'b0;
            capture_fault <= 1'b0;
            missed_start <= 1'b0;
        end else begin
            if (publish) begin
                if (pending) active <= 1'b1;
                else if (!capture_ready) capture_fault <= 1'b1;
            end
            if (capture_start && !capture_ready) capture_fault <= 1'b1;
            if (boundary) admitted <= 1'b0;
            else if (launch) admitted <= 1'b1;
            missed_start <= active && draw_row && x==9'd15 && !launch && !admitted;
        end
    end

    toaplan_object_snapshot snapshots (
        .clk(clk),.rst(rst),.capture(capture_start),.publish(publish),
        .capture_ready(capture_ready),.pending(pending),
        .source_read(live_read),.source_index(live_index),.source_valid(live_valid),.source_entry(live_entry),
        .object_read(object_read),.object_index(object_index),.object_valid(object_valid),.object_entry(object_entry)
    );
    toaplan_object_line lines (
        .clk(clk),.rst(rst),.frame_clear(capture_start),.launch(launch),.boundary(boundary),.rom_high_mask(rom_high_mask),
        .row(next_row[7:0]),.scroll_x(scroll_x[8:0]-origin_x),.scroll_y(scroll_y[8:0]-origin_y),
        .flip_x(flip_x),.flip_y(flip_y),.available(available),.missed(missed_row),.fault(line_fault),
        .probe_finished(probe_finished),
        .object_read(object_read),.object_index(object_index),.object_valid(object_valid),.object_entry(object_entry),
        .gfx_valid(gfx_valid),.gfx_ready(gfx_ready),.gfx_addr(gfx_addr),.gfx_tag(gfx_tag),
        .gfx_response(gfx_response),.gfx_consume(gfx_consume),.gfx_data(gfx_data),.gfx_response_tag(gfx_response_tag),
        .x(x),.y(y),.pixel(pixel)
    );
endmodule
`default_nettype wire
