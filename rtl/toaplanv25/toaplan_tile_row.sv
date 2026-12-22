// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// One GP. The producer profile supplies ROM geometry only; Toaplan owns
// origin, job timing, publication, and how both chips are mixed.
module toaplan_tile_row (
    input  wire logic         clk, rst, flush, quiesce,
    input  wire logic [1:0]   rom_high_mask,
    input  wire logic         sample, job_valid,
    output logic         job_ready,
    input  wire logic [8:0]   job_row,
    input  wire logic [95:0]  scroll,
    input  wire logic [5:0]   flip,

    output logic [2:0]   desc_en,
    output logic [29:0]  desc_index,
    input  wire logic [2:0]   desc_valid,
    input  wire logic [95:0]  desc_pair, // GP pair order: {attribute, code}

    output logic         gfx_req_valid,
    input  wire logic         gfx_req_ready,
    output logic [21:0]  gfx_byte_addr,
    output logic [7:0]   gfx_req_tag,
    output wire [1:0]    gfx_req_plane,
    input  wire logic         gfx_rsp_valid,
    output logic         gfx_rsp_ready,
    input  wire logic [31:0]  gfx_rsp_data, // {high[a+1], high[a], low[a+1], low[a]}
    input  wire logic [7:0]   gfx_rsp_tag,

    output logic [2:0]   pixel_valid,
    input  wire logic [2:0]   pixel_ready,
    output logic [26:0]  pixel_row, pixel_x,
    output logic [44:0]  pixel,
    output logic         done_valid,
    input  wire logic         done_ready,
    output logic [8:0]   done_row,
    output logic [1:0]   done_status,
    output logic         idle,
    output logic [12:0]  fault
);
    import rztile_pkg::*;
    // Select the largest unbanked geometry; mask addresses for smaller halves.
    localparam int ROM_GEOMETRY = PROFILE_GAREGGA;
    logic [26:0] source_x, source_y;
    logic [2:0] direction;
    logic [8:0] sampled_row;
    wire [2:0] lookup;
    wire [29:0] lookup_index;
    logic [2:0] response_valid;
    wire [11:0] desc_tag;
    logic [11:0] response_tag;
    logic [95:0] producer_pair;
    wire [22:0] byte_addr;
    wire [2:0] opaque;
    wire [11:0] rank;
    wire [32:0] palette_index;
    assign gfx_byte_addr = {rom_high_mask & byte_addr[21:20],byte_addr[19:0]};

    // x=0 samples a pose independent of the preceding row's SDRAM drain.
    // 320 pixels span at most 21 map columns. All planes issue in parallel
    // at SYS +1..+21, receive at +2..+22 and can launch at pixel x=2.
    logic [4:0] offset;
    logic issuing, receiving, last, intact, prepared;
    wire producer_ready, producer_idle;
    assign desc_en = {3{issuing}};
    assign job_ready = prepared && !sample && producer_ready;
    assign idle = producer_idle && !issuing && !receiving;
    always_ff @(posedge clk) begin
        if (rst || sample) begin
            sampled_row <= job_row;
            offset <= 5'd0;
            issuing <= !rst;
            receiving <= 1'b0;
            last <= 1'b0;
            intact <= 1'b1;
            prepared <= 1'b0;
        end else begin
            receiving <= issuing;
            last <= issuing && offset==5'd20;
            if (issuing) begin
                offset <= offset + 5'd1;
                if (offset==5'd20) issuing <= 1'b0;
            end
            if (receiving && !(&desc_valid)) intact <= 1'b0;
            if (last) prepared <= intact && (&desc_valid);
            else if (job_valid && job_ready) prepared <= 1'b0;
        end
    end

    genvar p;
    generate for (p=0; p<3; p=p+1) begin : plane
        localparam logic [8:0] NORMAL_X = 9'h1d6 + 9'(2*p);
        localparam logic [8:0] REFLECT_X = 9'h029 - 9'(2*p);
        wire [8:0] sx = scroll[32*p +: 9];
        wire [8:0] sy = scroll[32*p+16 +: 9];
        wire [4:0] first = source_x[9*p+4+:5];
        wire [4:0] column = direction[p] ? first-offset : first+offset;
        assign desc_index[10*p+:10] = {source_y[9*p+4+:5],column};
        logic [4:0] returned_column;
        // Capture completes before any lookup. Address by wrapped map
        // column, so a reflected or unaligned start needs no replay counter.
        (* ramstyle = "MLAB, no_rw_check" *) logic [31:0] window[0:31];
        always_ff @(posedge clk) begin
            if (sample) begin
                direction[p] <= flip[2*p];
                source_x[9*p+:9] <= flip[2*p] ? sx-REFLECT_X-9'd1 : sx-NORMAL_X;
                source_y[9*p+:9] <= flip[2*p+1] ? sy-job_row-9'h011 : sy+job_row-9'h1ef;
            end
            returned_column <= column;
            if (receiving && desc_valid[p])
                window[returned_column] <= {desc_pair[32*p+:16],desc_pair[32*p+16+:16]};
            response_valid[p] <= !rst && lookup[p];
            if (lookup[p]) begin
                response_tag[4*p+:4] <= desc_tag[4*p+:4];
                producer_pair[32*p+:32] <= window[lookup_index[10*p+:5]];
            end
        end
        assign pixel[15*p+:15] = opaque[p] ? {rank[4*p+:4],palette_index[11*p+:11]} : 15'd0;
    end endgenerate

    rztile_producer #(.PROFILE(ROM_GEOMETRY),.TAGW(9)) producer (
        .clk(clk),.rst(rst),.job_valid(job_valid && prepared && !sample),.job_ready(producer_ready),.job_tag(sampled_row),
        .job_x0(source_x),.job_y(source_y),.job_dir(direction),.job_banks(32'd0),
        .desc_req_valid(lookup),.desc_req_ready(3'b111),.desc_req_index(lookup_index),.desc_req_tag(desc_tag),
        .desc_rsp_valid(response_valid),.desc_rsp_ready(),.desc_rsp_pair(producer_pair),.desc_rsp_tag(response_tag),
        .gfx_req_valid(gfx_req_valid),.gfx_req_ready(gfx_req_ready),.gfx_req_addr(byte_addr),
        .gfx_req_tag(gfx_req_tag),.gfx_req_plane(gfx_req_plane),.gfx_rsp_valid(gfx_rsp_valid),
        .gfx_rsp_ready(gfx_rsp_ready),.gfx_rsp_data(gfx_rsp_data),.gfx_rsp_tag(gfx_rsp_tag),
        .pix_valid(pixel_valid),.pix_ready(pixel_ready),.pix_tag(pixel_row),.pix_plane(),.pix_d(pixel_x),
        .pix_opaque(opaque),.pix_rank(rank),.pix_index(palette_index),
        .done_valid(done_valid),.done_ready(done_ready),.done_tag(done_row),.done_status(done_status),
        .done_accepted(),.done_any_accepted(),.done_fault_seen(),
        .flush(flush),.quiesce(quiesce),.idle(producer_idle),.busy(),.fault(fault),.fault_ack(1'b0)
    );
endmodule
`default_nettype wire
