// SPDX-License-Identifier: GPL-3.0-or-later
// From jotego/jt6295 7d76b0be hdl/jt6295_rom.v lines 1-81, Jose Tejada Gomez, GPL-3.0-or-later.
// Modified for Arcade-Toaplan2MD (Arcade-Toaplan2_MiSTer a11d2ef2, patches J1-J8).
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

// Each sampling period is divided into 4 regions, one per channel
// each region is further divided into 8 time slots for memory access
// of those, 2 are used for ADPCM data. Those 2 are in the middle of
// the region, so data will be ready for next cen4 pulse. No adpcm_ok
// signal is generated. Data is assumed to be right after two cen32 pulses
// 
// The other 6 regions are used for control data. Ok signals are generated
// and use to gate the progress of the control state machine

module jt6295_rom #(parameter RST_ALL=1)(
    input             rst,
    input             clk,
    input             cen4,
    input             cen32,

    input      [17:0] adpcm_addr,
    input      [17:0] ctrl_addr,

    output reg [ 7:0] adpcm_dout,
    output reg [ 7:0] ctrl_dout,

    output reg        ctrl_ok,
    // ROM interface
    output reg [17:0] rom_addr,
    input      [ 7:0] rom_data,
    input             rom_ok,
    // state access at device auto_ss_base_device_idx
    input             state_freeze,
    input             auto_ss_rd,
    input             auto_ss_wr,
    input      [31:0] auto_ss_data_in,
    input      [ 7:0] auto_ss_device_idx,
    input      [15:0] auto_ss_state_idx,
    input      [ 7:0] auto_ss_base_device_idx,
    output reg [31:0] auto_ss_data_out,
    output reg        auto_ss_ack
);
wire device_match = auto_ss_device_idx == auto_ss_base_device_idx;
wire state_write = auto_ss_wr && device_match;

reg [7:0] st;
reg [1:0] wait2;

always @(posedge clk) begin
    if( state_write ) begin
        if( auto_ss_state_idx == 16'd0 ) st <= auto_ss_data_in[25:18];
    end else if( !state_freeze ) begin
        if(cen4 ) st <= 8'h80;
        else if(cen32) st <= { st[6:0], st[7] };
    end
    if( rst && RST_ALL ) st <= 8'h80;
end

wire new_addr = rom_addr != ctrl_addr;

always @(posedge clk) begin
    if( state_write ) begin
        case( auto_ss_state_idx )
            16'd0: rom_addr <= auto_ss_data_in[17:0];
            16'd1: begin
                adpcm_dout <= auto_ss_data_in[7:0]; ctrl_dout <= auto_ss_data_in[15:8];
                wait2 <= auto_ss_data_in[17:16]; ctrl_ok <= auto_ss_data_in[18];
            end
            default: ;
        endcase
    end else if( !state_freeze ) case(st)
        8'b1,8'b10: begin
            rom_addr   <= adpcm_addr;
            adpcm_dout <= rom_data;
            ctrl_ok    <= 1'b0;
            wait2      <= 2'b0;
        end
        default: begin
            rom_addr   <= ctrl_addr;
            // right after coming in rom_ok will still
            // represent the status for adpcm data
            if(wait2==2'b11 && !new_addr) begin
                ctrl_ok   <= rom_ok;
                ctrl_dout <= rom_data;
            end else ctrl_ok <= 1'b0;
            if( new_addr )
                wait2 <= 2'b0;
            else
                wait2 <= {wait2[0],1'b1};
        end
    endcase
    if( rst && RST_ALL ) begin
        rom_addr   <= 0;
        adpcm_dout <= 0;
        ctrl_dout  <= 0;
        ctrl_ok    <= 0;
        wait2      <= 0;
    end
end

// state read
always @(*) begin
    auto_ss_data_out = 32'd0;
    auto_ss_ack      = 1'b0;
    if( auto_ss_rd && device_match ) case( auto_ss_state_idx )
        16'd0: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 6'd0, st, rom_addr }; end
        16'd1: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 13'd0, ctrl_ok, wait2, ctrl_dout, adpcm_dout }; end
        default: ;
    endcase
end

endmodule
