// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Build one row ahead in list order. At the deadline publish the merged
// prefix and drain any outstanding transfer without changing the display.
module toaplan_object_line (
    input  wire logic        clk, rst, frame_clear,
    input  wire logic        launch, boundary,
    input  wire logic [1:0]  rom_high_mask,
    input  wire logic [7:0]  row,
    input  wire logic [8:0]  scroll_x, scroll_y,
    input  wire logic        flip_x, flip_y,
    output logic        available, missed, fault, probe_finished,
    output logic        object_read,
    output logic [7:0]  object_index,
    input  wire logic        object_valid,
    input  wire logic [63:0] object_entry,
    output logic        gfx_valid,
    input  wire logic        gfx_ready,
    output logic [21:0] gfx_addr,
    output logic [7:0]  gfx_tag,
    input  wire logic        gfx_response,
    output logic        gfx_consume,
    input  wire logic [31:0] gfx_data,
    input  wire logic [7:0]  gfx_response_tag,
    input  wire logic [8:0]  x, y,
    output logic [14:0] pixel
);
    typedef enum logic [1:0] {IDLE, BUILD, SEALED, DRAIN} phase_t;
    phase_t phase;
    logic display_bank, display_valid;
    logic [7:0] display_row, build_row;
    logic [1:0] line_rom_mask;
    logic bad_line;
    logic [8:0] next_object;
    logic object_pending, object_held;
    logic [63:0] held_entry;
    logic gfx_pending;
    logic [20:0] placement;
    logic [7:0] active_tag;
    wire start = launch && available;
    wire cancel = phase==DRAIN;
    wire work_valid, work_ready, scanner_empty, cell_idle, placement_valid;
    wire [46:0] work;
    wire [20:0] next_placement;
    wire [22:0] full_addr;
    wire scanner_ready;
    wire object_offer = phase==BUILD && (object_held || (object_pending && object_valid));
    wire object_take = object_offer && scanner_ready;
    wire object_lost = phase==BUILD && object_pending && !object_valid;
    wire request = gfx_valid && gfx_ready;
    wire response_ok = gfx_pending && gfx_response_tag==active_tag;
    wire response_bad = gfx_response && !response_ok;
    wire finished = phase==BUILD && next_object[8] && !object_pending && !object_held &&
                    scanner_empty && cell_idle && !gfx_pending;

    wire clearing;
    assign available = !rst && !clearing && phase==IDLE;
    assign probe_finished = finished;
    assign object_read = phase==BUILD && !next_object[8] && !rst &&
                         ((!object_pending && !object_held) || object_take);
    assign object_index = next_object[7:0];
    assign gfx_addr = {line_rom_mask & full_addr[21:20],full_addr[19:0]};
    assign gfx_consume = !rst;

    toaplan_object_scan scan (
        .clk(clk),.rst(rst),.start(start),.cancel(cancel),.row(row),.scroll_x(scroll_x),.scroll_y(scroll_y),
        .flip_x(flip_x),.flip_y(flip_y),.descriptor_valid(object_offer),.descriptor_ready(scanner_ready),
        .descriptor(object_held ? held_entry : object_entry),.work_valid(work_valid),.work_ready(work_ready),
        .work(work),.empty(scanner_empty)
    );
    rzspr_cellgen #(.PROFILE(rzspr_pkg::PROFILE_GAREGGA),.DEPTH_LOG2(1)) cells (
        .clk(clk),.rst(rst),.cancel(cancel),.w_valid(work_valid),.w_ready(work_ready),.w_data(work),
        .g_valid(gfx_valid),.g_ready(gfx_ready),.g_addr(full_addr),.m_valid(placement_valid),
        .m_data(next_placement),.m_count({gfx_pending,1'b0}),.idle(cell_idle)
    );
    wire [31:0] pens;
    rztile_rowdec decode (.raw(gfx_data),.pens(pens));
    wire [7:0] line_occupied;
    wire [7:0][13:0] line_pixels;
    logic output_valid;
    logic [2:0] lane;
    // The last merge commits one clock after its response. A response on
    // the boundary itself would write into the newly displayed bank.
    wire merge_cell = phase==BUILD && !boundary && gfx_response && response_ok && !bad_line;
    toaplan_object_pixels lines (
        .clk(clk),.rst(rst),.frame_clear(frame_clear),.clearing(clearing),
        .display_bank(display_bank),.display_entry(x[8:3]),.display_row(display_row),
        .occupied(line_occupied),.sample(line_pixels),
        .cell_valid(merge_cell),
        .cell_row(build_row),.cell_x(placement[20:11]),.cell_flip(placement[10]),
        .cell_rank(placement[9:6]),.cell_palette(placement[5:0]),.cell_pens(pens)
    );
    wire [13:0] selected = line_pixels[lane];
    assign pixel = output_valid && line_occupied[lane] ? {selected[13:10],1'b0,selected[9:0]} : 15'd0;

    always_ff @(posedge clk) begin
        lane <= x[2:0];
        output_valid <= !rst && display_valid && y=={1'b0,display_row} && x<9'd320;
        missed <= 1'b0;
        if (rst) begin
            phase <= IDLE;
            display_bank <= 1'b0;
            display_valid <= 1'b0;
            bad_line <= 1'b0;
            fault <= 1'b0;
            gfx_pending <= 1'b0;
            gfx_tag <= 8'd0;
            object_pending <= 1'b0;
            object_held <= 1'b0;
            next_object <= 9'd0;
        end else begin
            if (request) begin
                gfx_pending <= 1'b1;
                active_tag <= gfx_tag;
                gfx_tag <= gfx_tag + 8'd1;
                placement <= next_placement;
            end else if (gfx_response && gfx_pending) gfx_pending <= 1'b0;
            if (response_bad || object_lost) begin
                fault <= 1'b1;
                bad_line <= 1'b1;
            end
            object_pending <= object_read;
            if (object_read) next_object <= next_object + 9'd1;
            if (cancel || object_take) object_held <= 1'b0;
            else if (object_pending && object_valid) begin
                held_entry <= object_entry;
                object_held <= 1'b1;
            end

            if (start) begin
                build_row <= row;
                line_rom_mask <= rom_high_mask;
                next_object <= 9'd0;
                bad_line <= 1'b0;
                phase <= BUILD;
            end else if (finished) phase <= SEALED;
            else if (cancel && cell_idle && !gfx_pending) phase <= IDLE;

            if (boundary) begin
                display_valid <= 1'b0;
                if (phase==SEALED || phase==BUILD) begin
                    if (phase==BUILD && !finished) begin
                        phase <= DRAIN;
                        missed <= 1'b1;
                    end else phase <= IDLE;
                    if (!bad_line && !response_bad && !object_lost) begin
                        display_valid <= 1'b1;
                        display_bank <= !display_bank;
                        display_row <= build_row;
                    end else missed <= 1'b1;
                end
            end
        end
    end
endmodule
`default_nettype wire
