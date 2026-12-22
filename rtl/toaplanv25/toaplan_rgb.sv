// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Palette word is available ahead of this dot's CE in the common clock domain.
module toaplan_rgb (
    input  wire logic        clk, rst, pixel_ce,
    input  wire logic        sync_rst,        // platform reset: syncs keep running while the board is held
    input  wire logic        visible, hsync_n, vsync_n,
    input  wire logic [15:0] color,
    output logic [23:0] rgb,
    output logic        de, hs, vs
);
    function automatic logic [7:0] expand(input logic [4:0] channel);
        return {channel,channel[4:2]};
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            rgb <= '0;
            de <= 1'b0;
        end else if (pixel_ce) begin
            rgb <= visible ? {expand(color[4:0]),expand(color[9:5]),expand(color[14:10])} : 24'd0;
            de <= visible;
        end
    end
    always_ff @(posedge clk) begin
        if (sync_rst) {hs,vs} <= 2'b00;
        else if (pixel_ce) {hs,vs} <= {!hsync_n,!vsync_n};
    end
endmodule
`default_nettype wire
