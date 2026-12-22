// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// TP-023 raster-port latch: takes {HSYNC, VSYNC, 11111, FBLANK, count} on the select's first clock (AS low at the port).
// Derived from t2_rasterport.sv in Arcade-Toaplan2_MiSTer.
module toaplan_raster_port (
    input  wire logic        clk, rst,
    input  wire logic        sel,
    input  wire logic [15:0] vdp_count,
    output logic      [15:0] word
);
    logic sel_q;
    always_ff @(posedge clk) begin
        sel_q <= !rst && sel;
        if (rst) word <= 16'hffff;
        else if (sel && !sel_q) word <= vdp_count;
    end
endmodule
`default_nettype wire
