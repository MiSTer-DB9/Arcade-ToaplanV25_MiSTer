// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Pixels with the same X modulo 8 share a lane. Each bank is either read
// for display or read/modified for the next row, never both.
module toaplan_object_pixels (
    input  wire logic               clk, rst, frame_clear,
    output wire logic               clearing,
    input  wire logic               display_bank,
    input  wire logic [5:0]         display_entry,
    input  wire logic [7:0]         display_row,
    output wire logic [7:0]         occupied,
    output wire logic [7:0][13:0]   sample,
    input  wire logic               cell_valid,
    input  wire logic [7:0]         cell_row,
    input  wire logic signed [9:0]  cell_x,
    input  wire logic               cell_flip,
    input  wire logic [3:0]         cell_rank,
    input  wire logic [5:0]         cell_palette,
    input  wire logic [31:0]        cell_pens
);
    // An entry belongs to the row written in its high byte. Invalidate
    // both banks over 40 clocks of vblank, before row numbers repeat.
    logic [5:0] scrub;
    assign clearing = scrub<6'd40;
    logic display_q;
    logic [7:0] row_q;
    always_ff @(posedge clk) begin
        if (rst || frame_clear) scrub <= 6'd0;
        else if (clearing) scrub <= scrub + 6'd1;
        display_q <= display_bank;
        row_q <= display_row;
    end

    genvar i,b;
    generate for (i=0; i<8; i=i+1) begin : lane
        localparam logic [2:0] LANE = 3'(i);
        // Lanes to the left of an unaligned origin land in the next group.
        wire [3:0] offset = {1'b0,LANE}-{1'b0,cell_x[2:0]};
        wire signed [6:0] group_x = $signed(cell_x[9:3]) + (offset[3] ? 7'sd1 : 7'sd0);
        wire [2:0] source = cell_flip ? ~offset[2:0] : offset[2:0];
        wire [3:0] pen = cell_pens[4*source+:4];

        logic valid, bank;
        logic [5:0] entry;
        logic [21:0] incoming;
        logic [21:0] q[2];
        logic bypass;
        logic [21:0] forwarded;
        wire [21:0] old = bypass ? forwarded : q[bank];
        wire replace_pixel = valid && (old[21:14]!=incoming[21:14] || old[13:10]<=incoming[13:10]);

        // Read at cell acceptance, commit one clock later. Forward a
        // winning write when the next cell reads the same RAM location.
        always_ff @(posedge clk) begin
            valid <= !rst && !frame_clear && !clearing && cell_valid &&
                     group_x>=0 && group_x<7'sd40 && pen!=0;
            bank <= !display_bank;
            entry <= group_x[5:0];
            incoming <= {cell_row,cell_rank,cell_palette,pen};
            bypass <= replace_pixel && bank!=display_bank && entry==group_x[5:0];
            forwarded <= incoming;
        end

        for (b=0; b<2; b=b+1) begin : page
            (* ramstyle = "M10K, no_rw_check" *) logic [21:0] pixels[0:63];
            wire [5:0] read_addr = display_bank==1'(b) ? display_entry : group_x[5:0];
            wire write = clearing || (replace_pixel && bank==1'(b));
            wire [5:0] write_addr = clearing ? scrub : entry;
            wire [21:0] write_data = clearing ? {8'hff,14'd0} : incoming;
            always_ff @(posedge clk) begin
                if (write) pixels[write_addr] <= write_data;
                q[b] <= pixels[read_addr];
            end
        end

        wire [21:0] shown = q[display_q];
        assign occupied[i] = shown[21:14]==row_q;
        assign sample[i] = shown[13:0];
    end endgenerate
endmodule
`default_nettype wire
