// SPDX-License-Identifier: GPL-3.0-or-later
// From jotego/jt6295 7d76b0be hdl/jt6295_ctrl.v lines 1-165, Jose Tejada Gomez, GPL-3.0-or-later.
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

module jt6295_ctrl #(parameter RST_ALL=1, TRX_RESTART=1, TBL_ATOMIC=1)(
    input                  rst,
    input                  clk,
    input                  cen4,
    input                  cen1,
    // CPU
    input                  wrn,
    input      [ 7:0]      din,
    // Channel address
    output reg [17:0]      start_addr,
    output reg [17:0]      stop_addr,
    // Attenuation
    output reg [ 3:0]      att,
    // ROM interface
    output     [ 9:0]      rom_addr,
    input      [ 7:0]      rom_data,
    input                  rom_ok,
    // flow control
    output reg [ 3:0]      start,
    output reg [ 3:0]      stop,
    input      [ 3:0]      busy,
    input      [ 3:0]      ack,
    input      [ 3:0]      stop_ack,
    input                  zero,
    // the write-edge register and the second-byte flag, for the status timing
    output                 wr_last,
    output                 wr_cmd,
    // state access at device auto_ss_base_device_idx
    input                  state_freeze,
    input                  auto_ss_rd,
    input                  auto_ss_wr,
    input      [31:0]      auto_ss_data_in,
    input      [ 7:0]      auto_ss_device_idx,
    input      [15:0]      auto_ss_state_idx,
    input      [ 7:0]      auto_ss_base_device_idx,
    output reg [31:0]      auto_ss_data_out,
    output reg             auto_ss_ack
);
wire device_match = auto_ss_device_idx == auto_ss_base_device_idx;
wire state_write = auto_ss_wr && device_match;

reg  last_wrn;
wire negedge_wrn  = !wrn && last_wrn;

// new request
reg [6:0] phrase;
reg       push, pull;
reg [3:0] ch, new_att;
reg       cmd;

assign wr_last = last_wrn;
assign wr_cmd  = cmd;

always @(posedge clk) begin
    if( state_write ) begin
        if( auto_ss_state_idx == 16'd4 ) last_wrn <= auto_ss_data_in[3];
    end else if( !state_freeze ) begin
        last_wrn <= wrn;
    end
    if( rst && RST_ALL ) last_wrn <= 1'b1;
end

reg stop_clr;

`ifdef JT6295_DUMP
integer fdump;
integer ticks=0;
initial begin
    fdump=$fopen("jt6295.log");
end
always @(posedge zero) ticks<=ticks+1;
always @(posedge clk ) begin
    if( negedge_wrn ) begin
        if( !cmd && !din[7] ) begin
            $fwrite(fdump,"@%0d - Mute %1X\n", ticks, din[6:3]);
        end
        if( cmd ) begin
            $fwrite(fdump,"@%0d - Start %1X, phrase %X, Att %X\n",
                ticks, din[7:4], phrase, din[3:0] );
        end
    end
end
`endif


// Bus interface
always @(posedge clk) begin
    if( rst ) begin
        cmd      <= 1'b0;
        stop     <= 4'd0;
        ch       <= 4'd0;
        pull     <= 1'b1;
        phrase   <= 7'd0;
        new_att  <= 0;
    end else if( state_write ) begin
        case( auto_ss_state_idx )
            16'd3: begin
                phrase <= auto_ss_data_in[6:0]; ch <= auto_ss_data_in[10:7];
                new_att <= auto_ss_data_in[14:11]; stop <= auto_ss_data_in[18:15];
            end
            16'd4: begin cmd <= auto_ss_data_in[4]; pull <= auto_ss_data_in[5]; end
            default: ;
        endcase
    end else if( !state_freeze ) begin
        // TRX_RESTART: a stop stays pending until its own voice takes it
        if( TRX_RESTART ) begin
            stop <= stop & ~stop_ack;
        end else if( cen4 ) begin
            stop <= stop & busy;
        end
        if( push ) pull <= 1'b0;
        if( negedge_wrn  ) begin // new write
            if( cmd ) begin // 2nd byte
                ch      <= din[7:4];
                new_att <= din[3:0];
                cmd     <= 1'b0;
                pull    <= 1'b1;
            end
            else if( din[7] ) begin // channel start
                phrase <= din[6:0];
                cmd    <= 1'b1; // wait for second byte
                if( !TRX_RESTART ) stop <= 4'd0;
            end else begin // stop data
                stop   <= TRX_RESTART ? ((stop & ~stop_ack) | din[6:3]) : din[6:3];
            end
        end
    end
end

reg [17:0] new_start;
reg [17:8] new_stop;
reg [ 2:0] st, addr_lsb;
reg        wrom;

assign rom_addr = { phrase, addr_lsb };

// Request phrase address
always @(posedge clk) begin
    if( rst ) begin
        st         <= 7;
        att        <= 0;
        start_addr <= 0;
        stop_addr  <= 0;
        start      <= 0;
        push       <= 0;
        addr_lsb   <= 0;
        if( RST_ALL ) begin
            wrom      <= 0;
            new_start <= 0;
            new_stop  <= 0;
        end
    end else if( state_write ) begin
        case( auto_ss_state_idx )
            16'd0: new_start <= auto_ss_data_in[17:0];
            16'd1: start_addr <= auto_ss_data_in[17:0];
            16'd2: begin stop_addr <= auto_ss_data_in[17:0]; new_stop <= auto_ss_data_in[27:18]; end
            16'd3: begin
                att <= auto_ss_data_in[22:19]; start <= auto_ss_data_in[26:23]; addr_lsb <= auto_ss_data_in[29:27];
            end
            16'd4: begin st <= auto_ss_data_in[2:0]; push <= auto_ss_data_in[6]; wrom <= auto_ss_data_in[7]; end
            default: ;
        endcase
    end else if( !state_freeze ) begin
        if( st!=7 ) begin
            wrom <= 0;
            if( !wrom && rom_ok ) begin
                st       <= st+3'd1;
                addr_lsb <= st;
                wrom     <= 1;
            end
        end
        case( st )
            7: begin
                start    <= start & ~ack;
                addr_lsb <= 0;
                if(pull) begin
                    st       <= 0;
                    wrom     <= 1;
                    push     <= 1;
                end
            end
            0:;
            1: new_start[17:16] <= rom_data[1:0];
            2: new_start[15: 8] <= rom_data;
            3: new_start[ 7: 0] <= rom_data;
            4: new_stop [17:16] <= rom_data[1:0];
            5: new_stop [15: 8] <= rom_data;
            6: begin
                // TBL_ATOMIC: the start and its entry are published on the clock the last byte is taken
                if( !TBL_ATOMIC || (!wrom && rom_ok) ) begin
                    start       <= ch;
                    start_addr  <= new_start;
                    stop_addr   <= {new_stop[17:8], rom_data} ;
                    att         <= new_att;
                end
                push        <= 0;
            end
        endcase
    end
end

// state read
always @(*) begin
    auto_ss_data_out = 32'd0;
    auto_ss_ack      = 1'b0;
    if( auto_ss_rd && device_match ) case( auto_ss_state_idx )
        16'd0: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 14'd0, new_start }; end
        16'd1: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 14'd0, start_addr }; end
        16'd2: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 4'd0, new_stop, stop_addr }; end
        16'd3: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 2'd0, addr_lsb, start, att, stop, new_att, ch, phrase }; end
        16'd4: begin auto_ss_ack = 1'b1; auto_ss_data_out = { 24'd0, wrom, push, pull, cmd, last_wrn, st }; end
        default: ;
    endcase
end

endmodule
