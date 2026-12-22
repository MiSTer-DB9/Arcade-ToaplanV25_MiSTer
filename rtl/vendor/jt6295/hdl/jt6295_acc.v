// SPDX-License-Identifier: GPL-3.0-or-later
// From jotego/jt6295 7d76b0be hdl/jt6295_acc.v lines 1-91, Jose Tejada Gomez, GPL-3.0-or-later.
// Modified for Arcade-Toaplan2MD (Arcade-Toaplan2_MiSTer a11d2ef2, patches J1-J8); reset made synchronous for ToaplanV25.
/*  This file is part of JT6295.
    JT6295 program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    JT6295 program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with JT6295.  If not, see <http://www.gnu.org/licenses/>.

    Author: Jose Tejada Gomez. Twitter: @topapate
    Version: 1.0
    Date: 6-1-2020 */



module jt6295_acc(
    input                rst,
    input                clk,
    input                cen,
    input                cen4,
    input  signed [11:0] sound_in,
    output signed [13:0] sound_out,
    output               sample,
    // state access at device auto_ss_base_device_idx
    input                state_freeze,
    input                auto_ss_rd,
    input                auto_ss_wr,
    input         [31:0] auto_ss_data_in,
    input         [ 7:0] auto_ss_device_idx,
    input         [15:0] auto_ss_state_idx,
    input         [ 7:0] auto_ss_base_device_idx,
    output reg    [31:0] auto_ss_data_out,
    output reg           auto_ss_ack
);
wire device_match = auto_ss_device_idx == auto_ss_base_device_idx;
wire state_write = auto_ss_wr && device_match;
/* verilator lint_off WIDTH */
// Note that the interpolators remove aliasing much more
// aggressively than typical filters found on arcade PCBs
parameter INTERPOL=0; // 0 = no interpolator (recommended if there's already)
                      //     an antialising filter after JT6295
                      // 1 = 4x upsampling, LPF at 0.25*pi (too clean)
                      // 2 = 4x upsampling, LPF at 0.5*pi  (will let the 1st alias pass)

reg signed [13:0] acc, sum;

always @(posedge clk) begin
    if( rst ) begin
        acc <= 14'd0;
    end else if( state_write ) begin
        if( auto_ss_state_idx == 16'd0 ) acc <= auto_ss_data_in[29:16];
    end else if( cen4 && !state_freeze ) begin
        acc <= cen ? sound_in : acc + sound_in;
    end
end

always @(posedge clk) begin
    if( rst ) begin
        sum <= 14'd0;
    end else if( state_write ) begin
        if( auto_ss_state_idx == 16'd1 ) sum <= auto_ss_data_in[13:0];
    end else if( cen && !state_freeze ) begin
        sum <= acc;
    end
end

// state read (INTERPOL 0 only: the interpolator's registers have no state access)
always @(*) begin
    auto_ss_data_out = 32'd0;
    auto_ss_ack      = 1'b0;
    if( auto_ss_rd && device_match ) case( auto_ss_state_idx )
        16'd0: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 2'd0, acc, 16'd0 }; end
        16'd1: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 18'd0, sum }; end
        default: ;
    endcase
end
// synthesis translate_off
initial if( INTERPOL != 0 ) $fatal(1, "jt6295_acc: state access supports INTERPOL 0 only");
// synthesis translate_on

generate
    if( INTERPOL) begin
        // This module is in the JTFRAME repository https://github.com/jotego/jtframe

        // Zero padding
        reg  signed [15:0] fir_din;
        wire signed [15:0] fir_dout;

        assign sample    = cen4;
        assign sound_out = fir_dout[13:0]; // gain the signal back up

        always @(posedge clk) begin
            if( rst )
                fir_din <= 16'd0;
            else
                if( cen4 ) fir_din <= cen ? { {1{sum[13]}}, sum, 1'b0 } : 16'd0;
        end


        jtframe_fir_mono #(
            .COEFFS( INTERPOL == 1 ? "jt6295_up4.hex" : "jt6295_up4_soft.hex"),
            .KMAX(69))
        u_upfilter(
            .rst        ( rst       ),
            .clk        ( clk       ),
            .sample     ( cen4      ),
            .din        ( fir_din   ),
            .dout       ( fir_dout  )
        );
    end else begin
        assign sound_out = sum;
        assign sample    = cen;
    end
endgenerate
/* verilator lint_on WIDTH */
endmodule
