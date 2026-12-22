// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Keep the extra GP clocks in the frame without sending a second sync to the display.
module toaplan_crt_sync (
    input  wire logic       clk, rst, pixel_ce,
    input  wire logic [8:0] x, y,
    input  wire logic       stub, long_frame, direct_video,
    input  wire logic [4:0] h_setting, v_setting,
    input  wire logic [3:0] width_step,
    input  wire logic       want_double,
    output logic            doubling, hs, vs, new_vmode,
    output wire             apply_mode
);
    function automatic logic signed [5:0] offset(input logic [4:0] code);
        if (code<=5'd14) return $signed({1'b0,code});
        if (code<=5'd28) return $signed({1'b0,code})-6'sd29;
        return 6'sd0;
    endfunction

    wire signed [5:0] h = offset(h_setting);
    wire signed [5:0] v = offset(v_setting);
    // An early HS moves the long interval one line closer to VS.
    wire early_h = long_frame && h[5];
    wire late_v = long_frame || direct_video;
    // Negative offsets move RGB down inside the active window, not VS into the picture.
    wire signed [5:0] maximum = direct_video && early_h && !want_double ? 6'sd13 : 6'sd14;
    wire signed [5:0] safe_v = v < 0 ? 6'sd0 : v > maximum ? maximum : v;
    wire [8:0] next_h = 9'd346 + {{3{h[5]}},h};
    wire [8:0] next_v = 9'd241 + {{3{safe_v[5]}},safe_v} + {8'd0,late_v}
                          + {8'd0,early_h} + {8'd0,|width_step};
    logic [8:0] h_start, v_start;
    logic [5:0] remaining;
    logic [3:0] width_q;
    logic long_q, dv_q, pending_double;
    // Switch in blanking after both paths drain, outside the buffered and native VS pulses.
    assign apply_mode = x==431 && y==(v_start>=9'd250 ? 9'd246 : 9'd256);
    always_ff @(posedge clk) begin
        if (rst) begin
            h_start <= 9'd346;
            v_start <= 9'd241;
            {remaining,width_q,long_q,dv_q,pending_double,doubling,hs,vs,new_vmode} <= '0;
        end else if (pixel_ce) begin
            if (x==0 && y==220) begin
                if (long_q!=long_frame || dv_q!=direct_video ||
                    (direct_video && {h_start,v_start,width_q,pending_double}!=
                                     {next_h,next_v,width_step,want_double}))
                    new_vmode <= ~new_vmode;
                {long_q,dv_q,width_q,pending_double} <= {long_frame,direct_video,width_step,want_double};
                {h_start,v_start} <= {next_h,next_v};
            end
            if (apply_mode) doubling <= pending_double;
            // Count real pixel periods even when the raster coordinates stop.
            if (!stub && x==h_start) begin
                hs <= 1'b1;
                remaining <= 6'd32;
                if (y==v_start) vs <= 1'b1;
                else if (y==v_start+9'd4) vs <= 1'b0;
            end else begin
                hs <= remaining!=0;
                if (remaining!=0) remaining <= remaining-1'b1;
            end
        end
    end
endmodule
`default_nettype wire
