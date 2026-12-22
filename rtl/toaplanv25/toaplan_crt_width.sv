// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_crt_width (
    input  wire logic        clk, rst, pixel_ce, apply_mode,
    input  wire logic [8:0]  x, y,
    input  wire logic [3:0]  width_step,
    input  wire logic [4:0]  v_setting,
    input  wire logic [23:0] native_rgb,
    input  wire logic        native_vblank,
    output logic [23:0] rgb,
    output logic        vblank
);
    logic [3:0] pending_step, active_step, pending_down, down;
    wire scaling = active_step!=0;
    wire [3:0] delay_lines = down + {3'd0,scaling};
    wire buffered = delay_lines!=0;

    // Map pixel centres about x=159.5 in units of 1/128 pixel.
    wire signed [16:0] delta = $signed({{13{active_step[3]}},active_step});
    wire signed [16:0] origin = (delta <<< 8) + (delta <<< 6) - delta;
    wire signed [16:0] stride = 17'sd128 - (delta <<< 1);
    logic signed [16:0] phase;

    // The oldest reader is 14 rows down plus one row for scaling, never the writer.
    (* ramstyle="M10K, no_rw_check" *) logic [14:0] lines [0:5119];
    function automatic logic [12:0] row_base(input logic [3:0] row);
        return {1'b0,row,8'd0} + {3'd0,row,6'd0};
    endfunction
    logic wr_en, first, second, valid_row, tap_valid;
    logic [12:0] wr_addr, rd_base;
    logic [14:0] tap, left_pixel;
    wire [14:0] right_pixel = tap_valid ? tap : 15'd0;
    wire [8:0] next_row = x==431 ? y+9'd1 : y;
    wire [9:0] column = phase[16:7] + {9'd0,second};
    wire in_bounds = valid_row && column<10'd320;

    // Fetch the two taps between pixel enables; off-screen taps contribute black.
    always_ff @(posedge clk) begin
        if (wr_en) lines[wr_addr] <= {native_rgb[23:19],native_rgb[15:11],native_rgb[7:3]};
        if ((first || second) && in_bounds) tap <= lines[rd_base + {4'd0,column[8:0]}];
        if (first || second) tap_valid <= in_bounds;
        if (second) left_pixel <= right_pixel;
    end

    logic [23:0] filtered, buffered_rgb;
    logic scaled_vblank;
    genvar i;
    generate for (i=0; i<3; i=i+1) begin : channel
        wire [4:0] a = left_pixel[i*5+:5];
        wire [4:0] b = right_pixel[i*5+:5];
        wire [7:0] lo = {a,a[4:2]};
        wire [7:0] hi = {b,b[4:2]};
        logic signed [8:0] difference;
        logic signed [16:0] adjustment, result;
        always_ff @(posedge clk) begin
            difference <= $signed({1'b0,hi}) - $signed({1'b0,lo});
            adjustment <= difference * $signed({1'b0,phase[6:0]});
            result <= $signed({2'd0,lo,7'd0}) + adjustment + 17'sd64;
        end
        assign filtered[i*8+:8] = result[14:7];
    end endgenerate

    always_ff @(posedge clk) begin
        if (rst) begin
            {pending_step,active_step,pending_down,down} <= '0;
            {wr_en,first,second,valid_row} <= '0;
            phase <= '0;
            scaled_vblank <= 1'b1;
            buffered_rgb <= '0;
        end else begin
            wr_en <= pixel_ce && buffered && x<320 && y<240;
            first <= pixel_ce && buffered && (x==431 || x<319);
            second <= first;
            if (pixel_ce) begin
                if (x==0 && y==220) begin
                    pending_step <= width_step;
                    pending_down <= v_setting>=15 && v_setting<=28 ? 4'(5'd29-v_setting) : 4'd0;
                end
                if (apply_mode) {active_step,down} <= {pending_step,pending_down};
                wr_addr <= row_base(y[3:0]) + {4'd0,x};
                rd_base <= row_base(next_row[3:0]-delay_lines);
                valid_row <= next_row>={5'd0,delay_lines} && next_row<(scaling ? 9'd241 : 9'd240);
                if (x==431) phase <= origin;
                else if (x<320) phase <= phase+stride;
                scaled_vblank <= y==0 || y>240;
                buffered_rgb <= x<320 ? filtered : 24'd0;
            end
        end
    end

    assign rgb = buffered ? buffered_rgb : native_rgb;
    assign vblank = scaling ? scaled_vblank : native_vblank;
endmodule
`default_nettype wire
