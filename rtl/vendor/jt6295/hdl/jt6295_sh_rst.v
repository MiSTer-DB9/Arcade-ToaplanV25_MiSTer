// SPDX-License-Identifier: GPL-3.0-or-later
// From jotego/jt6295 7d76b0be hdl/jt6295_sh_rst.v lines 1-54, Jose Tejada Gomez, GPL-3.0-or-later.
// Modified for Arcade-Toaplan2MD (Arcade-Toaplan2_MiSTer a11d2ef2, patches J1-J8); reset made synchronous for ToaplanV25.
/*  This file is part of JT6295.

    JT6295 is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    JT6295 is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with JT6295.  If not, see <http://www.gnu.org/licenses/>.

	Author: Jose Tejada Gomez. Twitter: @topapate
	Version: 1.0
	Date: 6-1-2020
	*/

// STAGES must be greater than 2
module jt6295_sh_rst #(parameter WIDTH=5, STAGES=32, RSTVAL=1'b0 )
(
	input					rst,	
	input 					clk,
	input					clk_en /* synthesis direct_enable */,
	input		[WIDTH-1:0]	din,
   	output		[WIDTH-1:0]	drop,
    // state access: one word per bit lane at device auto_ss_base_device_idx
    input                   state_freeze,
    input                   auto_ss_rd,
    input                   auto_ss_wr,
    input        [31:0]     auto_ss_data_in,
    input        [ 7:0]     auto_ss_device_idx,
    input        [15:0]     auto_ss_state_idx,
    input        [ 7:0]     auto_ss_base_device_idx,
    output       [31:0]     auto_ss_data_out,
    output                  auto_ss_ack
);
wire device_match = auto_ss_device_idx == auto_ss_base_device_idx;
wire state_write = auto_ss_wr && device_match;

reg [STAGES-1:0] bits[WIDTH-1:0];

genvar i;
integer k;
generate
initial
	for (k=0; k < WIDTH; k=k+1) begin
		bits[k] = { STAGES{RSTVAL}};
	end
endgenerate

generate
	for (i=0; i < WIDTH; i=i+1) begin: bit_shifter
		always @(posedge clk)
			if( rst ) begin
				bits[i] <= {STAGES{RSTVAL}};
			end else if( state_write && auto_ss_state_idx == i ) begin
				bits[i] <= auto_ss_data_in[STAGES-1:0];
			end else if( clk_en && !state_freeze ) begin
				bits[i] <= {bits[i][STAGES-2:0], din[i]};
			end
		assign drop[i] = bits[i][STAGES-1];
	end
endgenerate

assign auto_ss_ack      = auto_ss_rd && device_match && auto_ss_state_idx < WIDTH;
assign auto_ss_data_out = auto_ss_ack ? {{(32-STAGES){1'b0}}, bits[auto_ss_state_idx]} : 32'd0;

endmodule
