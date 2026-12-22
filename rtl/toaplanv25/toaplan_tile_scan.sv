// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// One GP's tile-only scanout. Jobs target the next raster row, not the current
// row. Coordinates and the displayed winner are aligned by one host edge.
module toaplan_tile_scan (
    input  wire logic        clk, rst, enabled, pixel_ce,
    input  wire logic [1:0]  rom_high_mask,
    input  wire logic [8:0]  x, y,
    input  wire logic [95:0] scroll,
    input  wire logic [5:0]  flip,
    output logic [2:0]  desc_en,
    output logic [29:0] desc_index,
    input  wire logic [2:0]  desc_valid,
    input  wire logic [95:0] desc_pair,
    output logic        gfx_req_valid,
    input  wire logic        gfx_req_ready,
    output logic [21:0] gfx_byte_addr,
    output logic [7:0]  gfx_req_tag,
    output wire [1:0]   gfx_req_plane,
    input  wire logic        gfx_rsp_valid,
    output logic        gfx_rsp_ready,
    input  wire logic [31:0] gfx_rsp_data,
    input  wire logic [7:0]  gfx_rsp_tag,
    output logic [14:0] pixel,
    output logic [1:0]  source_id,
    output logic        missed,
    output logic [12:0] fault,
    output logic        probe_finished
);
    wire [8:0] next_row = y==toaplan_profiles::RASTER_LAST_Y ? 9'd0 : y+9'd1;
    wire boundary = pixel_ce && x==9'd431;
    // A cancelled row can still have a memory reply to drain at x=0.
    localparam logic [8:0] LAST_LAUNCH_DOT = 9'd15;
    wire try_launch = enabled && pixel_ce && x<=LAST_LAUNCH_DOT && next_row<9'd240;
    wire sample = try_launch && x==9'd0;
    wire job_ready, buffer_available;
    wire job_valid = try_launch && buffer_available && job_ready;
    wire launch = job_valid && job_ready;
    wire cancel, done, deadline_miss;
    wire [8:0] done_row;
    wire [1:0] done_status;
    wire [2:0] pix_valid;
    wire [26:0] pix_row, pix_x;
    wire [44:0] pix, layers;
    logic missed_launch;
    logic admitted;
    always_ff @(posedge clk) begin
        if (rst || boundary) admitted <= 1'b0;
        else if (launch) admitted <= 1'b1;
        missed_launch <= !rst && try_launch && x==LAST_LAUNCH_DOT && !launch && !admitted;
    end
    assign missed = missed_launch || deadline_miss;

    toaplan_tile_row renderer (
        .clk(clk),.rst(rst),.flush(cancel),.quiesce(1'b0),
        .rom_high_mask(rom_high_mask),
        .sample(sample),.job_valid(job_valid),.job_ready(job_ready),.job_row(next_row),.scroll(scroll),.flip(flip),
        .desc_en(desc_en),.desc_index(desc_index),.desc_valid(desc_valid),.desc_pair(desc_pair),
        .gfx_req_valid(gfx_req_valid),.gfx_req_ready(gfx_req_ready),.gfx_byte_addr(gfx_byte_addr),
        .gfx_req_tag(gfx_req_tag),.gfx_req_plane(gfx_req_plane),.gfx_rsp_valid(gfx_rsp_valid),.gfx_rsp_ready(gfx_rsp_ready),
        .gfx_rsp_data(gfx_rsp_data),.gfx_rsp_tag(gfx_rsp_tag),
        .pixel_valid(pix_valid),.pixel_ready(3'b111),.pixel_row(pix_row),.pixel_x(pix_x),.pixel(pix),
        .done_valid(done),.done_ready(1'b1),.done_row(done_row),.done_status(done_status),
        .idle(),.fault(fault)
    );

    toaplan_tile_lines buffer (
        .clk(clk),.rst(rst),.launch(launch),.target_row(next_row),.available(buffer_available),
        .boundary(boundary),.cancel(cancel),.missed(deadline_miss),.probe_finished(probe_finished),
        .pix_valid(pix_valid),.pix_row(pix_row),.pix_x(pix_x),.pix(pix),
        .done(done),.done_row(done_row),.done_status(done_status),
        .x(x),.y(y),.valid(),.pixels(layers)
    );

    toaplan_tile_winner winner (
        .a(layers[14:0]),.b(layers[29:15]),.c(layers[44:30]),.pixel(pixel),.source_id(source_id)
    );
endmodule
`default_nettype wire
