// SPDX-License-Identifier: GPL-3.0-or-later
// From jotego/jt6295 7d76b0be hdl/jt6295_serial.v lines 1-146, Jose Tejada Gomez, GPL-3.0-or-later.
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

module jt6295_serial #(parameter RST_ALL=1, PHRASE_END=2, TRX_RESTART=1)(
    input               rst,
    input               clk,
    input               cen,
    input               cen4,
    // Flow
    input      [17:0]   start_addr,
    input      [17:0]   stop_addr,
    input      [ 3:0]   att,
    input      [ 3:0]   start,
    input      [ 3:0]   stop,
    output reg [ 3:0]   busy,
    output reg [ 3:0]   ack,
    output reg [ 3:0]   stop_ack,
    output              zero,
    // ADPCM data feed    
    output     [17:0]   rom_addr,
    input      [ 7:0]   rom_data,
    // serialized data
    output reg          pipe_en,
    output reg [ 3:0]   pipe_att,
    output reg [ 3:0]   pipe_data,
    output reg          pipe_hold,
    // state access at device auto_ss_base_device_idx, the voice registers at +1
    input               state_freeze,
    input               auto_ss_rd,
    input               auto_ss_wr,
    input      [31:0]   auto_ss_data_in,
    input      [ 7:0]   auto_ss_device_idx,
    input      [15:0]   auto_ss_state_idx,
    input      [ 7:0]   auto_ss_base_device_idx,
    output     [31:0]   auto_ss_data_out,
    output              auto_ss_ack
);
wire device_match = auto_ss_device_idx == auto_ss_base_device_idx;
wire state_write = auto_ss_wr && device_match;
wire [31:0] state_cnt;
wire        ack_cnt;
reg  [31:0] local_state;
reg         local_ack;

localparam CSRW = 2+18+19+4+1;

reg  [ 3:0] ch;
wire [ 3:0] att_in, att_out;
wire [18:0] cnt, cnt_next, cnt_in, cnt_inc;
wire [17:0] ch_end, stop_in, stop_out;
wire [ 1:0] hold_in, hold_out;
wire        update, accept_start;
wire        over, busy_in, busy_out, cont, at_stop, last;
reg         up_start, up_stop;

// current channel
always @(posedge clk) begin
    if(rst)
        ch <= 4'b1;
    else if( state_write ) begin
        if( auto_ss_state_idx == 16'd0 ) ch <= auto_ss_data_in[3:0];
    end else if( !state_freeze ) begin
        // if(cen4) ch <= { ch[0], ch[3:1]  };
        if(cen4) ch <= { ch[2:0], ch[3]  };
    end
end

always @(*) begin
    case( ch )
        4'b0001: { up_start, up_stop } = { start[0], stop[0] };
        4'b0010: { up_start, up_stop } = { start[1], stop[1] };
        4'b0100: { up_start, up_stop } = { start[2], stop[2] };
        4'b1000: { up_start, up_stop } = { start[3], stop[3] };
        default: { up_start, up_stop } = 2'b00;
    endcase
end

reg [17:0] cnt0, cnt1, cnt2, cnt3;

always @(posedge clk) begin
    if( rst ) begin
        busy <= 4'd0;
        stop_ack <= 4'd0;
        if( RST_ALL ) ack <= 4'd0;
    end else if( state_write ) begin
        if( auto_ss_state_idx == 16'd0 ) begin
            ack <= auto_ss_data_in[7:4]; busy <= auto_ss_data_in[11:8]; stop_ack <= auto_ss_data_in[24:21];
        end
    end else if( !state_freeze ) begin
        // TRX_RESTART: busy changes on the edge that commits the voice
        if( !TRX_RESTART || cen4 ) begin
            case( ch )
                4'b0001: busy[0] <= busy_in;
                4'b0010: busy[1] <= busy_in;
                4'b0100: busy[2] <= busy_in;
                4'b1000: busy[3] <= busy_in;
                default: busy    <= 4'd0;
            endcase
        end
        stop_ack <= 4'd0;
        if( TRX_RESTART && cen4 && up_stop ) stop_ack <= ch;
        if( cen4 ) begin
            case( ch )
                4'b0001: ack <= up_start ? ch : 4'b0;
                4'b0010: ack <= up_start ? ch : 4'b0;
                4'b0100: ack <= up_start ? ch : 4'b0;
                4'b1000: ack <= up_start ? ch : 4'b0;
                default: ack <= 4'd0;
            endcase
        end
        `ifdef SIMULATION
        case( ch )
            4'b0001: cnt0 <= cnt[18:1];
            4'b0010: cnt1 <= cnt[18:1];
            4'b0100: cnt2 <= cnt[18:1];
            4'b1000: cnt3 <= cnt[18:1];
            default:;
        endcase        
        `endif
    end
end

assign zero     = ch[0];
// TRX_RESTART: a start to a busy voice is taken only with that voice's stop in the same slot
assign accept_start = TRX_RESTART ? (up_start & (~busy_out | up_stop)) : up_start;
assign update   = accept_start | up_stop;
// PHRASE_END: 0 the stop byte ends the phrase after its high nibble, 1 after its low nibble, 2 before it
assign cnt_inc  = cnt + 19'd1;
assign at_stop  = PHRASE_END == 2 && cnt[18:1] == stop_out;
assign last     = cnt[0] && cnt_inc[18:1] == stop_out;
assign cont     = PHRASE_END == 2 ? (busy_out & ~at_stop & ~last) :
                  PHRASE_END == 1 ? (busy_out & (cnt < {stop_out, 1'b1})) : (busy_out & ~over);
assign cnt_next = cont      ? cnt_inc : cnt;
assign stop_in  = accept_start ? stop_addr : stop_out;
assign cnt_in   = accept_start ? {start_addr, 1'b0} : cnt_next;
assign att_in   = accept_start ? att : att_out;
assign busy_in  = update    ? (TRX_RESTART ? accept_start : (up_start & ~up_stop)) : cont;
// PHRASE_END 2: the last value is held two more samples; a start or a stop taken ends the hold
assign hold_in  = (PHRASE_END != 2 || update) ? 2'd0 :
                  (hold_out != 2'd0) ? hold_out - 2'd1 :
                  (busy_out & last) ? 2'd2 : 2'd0;

wire [CSRW-1:0] csr_in, csr_out;
assign csr_in = { hold_in, stop_in, cnt_in, att_in, busy_in };
assign {hold_out, stop_out, cnt, att_out, busy_out } = csr_out;
assign rom_addr = cnt[18:1];
assign over     = rom_addr >= stop_out;

jt6295_sh_rst #(.WIDTH(CSRW), .STAGES(4) ) u_cnt(
    .rst    ( rst       ),
    .clk    ( clk       ),
    .clk_en ( cen4      ),
    .din    ( csr_in    ),
    .drop   ( csr_out   ),
    .state_freeze           ( state_freeze  ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd1 ),
    .auto_ss_data_out       ( state_cnt     ),
    .auto_ss_ack            ( ack_cnt       )
);

// Channel data is latched for a clock cycle to wait for ROM data

always @(posedge clk) begin
    if(rst) begin
        pipe_data<= 4'd0;
        pipe_en  <= 1'b0;
        pipe_att <= 4'd0;
        pipe_hold<= 1'b0;
    end else if( state_write ) begin
        if( auto_ss_state_idx == 16'd0 ) begin
            pipe_att <= auto_ss_data_in[15:12]; pipe_data <= auto_ss_data_in[19:16]; pipe_en <= auto_ss_data_in[20];
            pipe_hold <= auto_ss_data_in[25];
        end
    end else if( cen4 && !state_freeze ) begin
        // data
        pipe_data <= !cnt[0] ? rom_data[7:4] : rom_data[3:0];
        // attenuation
        pipe_att  <= att_out;
        // busy / enable; TRX_RESTART: one disabled slot clears a replaced voice's predictor
        // PHRASE_END 2: the stop byte's slot disabled, a holding voice enabled with its hold flag
        pipe_en   <= ((busy_out & ~at_stop) | (hold_out != 2'd0)) & ~(TRX_RESTART && accept_start);
        pipe_hold <= hold_out != 2'd0;
    end
end

// state read: the block's registers here, the voice registers from u_cnt
always @(*) begin
    local_state = 32'd0;
    local_ack   = 1'b0;
    if( auto_ss_rd && device_match && auto_ss_state_idx == 16'd0 ) begin
        local_ack   = 1'b1;
        local_state = { 6'd0, pipe_hold, stop_ack, pipe_en, pipe_data, pipe_att, busy, ack, ch };
    end
end
assign auto_ss_data_out = local_state | state_cnt;
assign auto_ss_ack      = local_ack | ack_cnt;

endmodule
