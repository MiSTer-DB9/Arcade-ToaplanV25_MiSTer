// SPDX-License-Identifier: GPL-3.0-or-later
// From jotego/jt6295 7d76b0be hdl/jt6295.v lines 1-178, Jose Tejada Gomez, GPL-3.0-or-later.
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

module jt6295(
    input                  rst,
    input                  clk,
    input                  cen /* direct_enable */,
    input                  ss,        // ss pin: selects sample rate
    // CPU interface
    input                  wrn,  // active low
    input         [ 7:0]   din,
    output        [ 7:0]   dout,
    // ROM interface
    output        [17:0]   rom_addr,
    input         [ 7:0]   rom_data,
    input                  rom_ok,
    // Sound output
    output signed [13:0]   sound,
    output                 sample,  // 48 kHz for a 1.000 MHz cen
    output        [15:0]   late_start, // starts whose phrase was not in when the status rose
    // state access: devices auto_ss_base_device_idx+1 to +11; the chip holds while state_freeze
    input                  state_freeze,
    output                 state_frozen,
    output                 rom_request,
    output                 resume_busy,
    input                  auto_ss_rd,
    input                  auto_ss_wr,
    input         [31:0]   auto_ss_data_in,
    input         [ 7:0]   auto_ss_device_idx,
    input         [15:0]   auto_ss_state_idx,
    input         [ 7:0]   auto_ss_base_device_idx,
    output        [31:0]   auto_ss_data_out,
    output                 auto_ss_ack
);

parameter INTERPOL=0; // 0 = no interpolator
                      // 1 = 4x upsampling, LPF at 0.25*pi
                      // 2 = 4x upsampling, LPF at 0.5*pi (use if there's already)
                      //     an antialising filter after JT6295
parameter SAMPLE=0;   // 0 = output 48 kHz at sample pin
                      // 1 = output actual sample rate (set by SS pin and internal interpolator)
parameter RST_ALL=1;  // 1 = reset clears every register
parameter PHRASE_END=2; // 0 = the stop byte's high nibble plays, 1 = both its nibbles play,
                        // 2 = it is not played, the last value is held two samples and busy falls at the next sample
parameter TRX_RESTART=1; // 1 = per-voice stops, a start to a busy voice ignored, a replaced voice restarts clean
parameter STATUS_SHEET=1; // 1 = status bits timed as the data sheet's start and stop figures
parameter TBL_ATOMIC=1; // 1 = a start is handed to the voices only with its whole table entry
// synthesis translate_off
initial if( PHRASE_END < 0 || PHRASE_END > 2 ) $fatal(1, "jt6295: PHRASE_END must be 0, 1 or 2");
// synthesis translate_on

wire        cen_sr;  // sampling rate
wire        cen_sr4, cen_sr4b; // 4x sampling rate
wire        cen_sr32, // 32x sampling rate
            cen_48k,  // 48 kHz
            cen_eff;  // effective sound sampling rate after optional interpolator

wire [ 3:0] busy, ack, start, stop, stop_ack;
wire [17:0] start_addr, stop_addr ,
            ch_addr;
wire [ 9:0] ctrl_addr;
wire [ 7:0] ch_data, ctrl_data;
wire [ 3:0] data0, data1, data2, data3, pipe_data;
wire [ 3:0] att, pipe_att;
wire        ctrl_ok, ctrl_cs, zero;
wire        pipe_en, pipe_hold;
wire signed [11:0] pipe_snd;
wire        wr_last, wr_cmd;
wire [ 3:0] sheet_status;
wire [31:0] state_timing, state_rom, state_ctrl, state_serial, state_adpcm, state_acc, state_status;
wire        ack_timing, ack_rom, ack_ctrl, ack_serial, ack_adpcm, ack_acc, ack_status;
wire        normal_freeze;
reg         freeze_seen, resume_pending;

assign dout   = { 4'hf, STATUS_SHEET ? sheet_status : (busy | start) };
assign sample = !normal_freeze && (SAMPLE==0 ? cen_48k : cen_eff);

// after state_freeze drops, the chip stays held until the ROM answers its held address
assign normal_freeze = state_freeze || (resume_pending && !rom_ok);
assign state_frozen  = state_freeze && freeze_seen;
assign rom_request   = !rst && !state_freeze;
assign resume_busy   = !state_freeze && resume_pending && !rom_ok;
always @(posedge clk) begin
    if( rst ) begin
        freeze_seen    <= 1'b0;
        resume_pending <= 1'b0;
    end else begin
        freeze_seen <= state_freeze;
        if( state_freeze ) resume_pending <= 1'b1;
        else if( rom_ok ) resume_pending <= 1'b0;
    end
end
assign auto_ss_data_out = state_timing | state_rom | state_ctrl | state_serial | state_adpcm | state_acc | state_status;
assign auto_ss_ack      = ack_timing | ack_rom | ack_ctrl | ack_serial | ack_adpcm | ack_acc | ack_status;

t2_oki_status #(.END_AT_SAMPLE(PHRASE_END == 2)) u_status(
    .clk                    ( clk           ),
    .rst                    ( rst           ),
    .state_freeze           ( normal_freeze ),
    .cen                    ( cen           ),
    .cen_sr                 ( cen_sr        ),
    .ss                     ( ss            ),
    .wrn                    ( wrn           ),
    .last_wrn               ( wr_last       ),
    .cmd                    ( wr_cmd        ),
    .din                    ( din           ),
    .eng                    ( busy | start  ),
    .stop_ack               ( stop_ack      ),
    .status                 ( sheet_status  ),
    .n_late_start           ( late_start    ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd11 ),
    .auto_ss_data_out       ( state_status  ),
    .auto_ss_ack            ( ack_status    )
);

jt6295_timing #(.RST_ALL(RST_ALL)) u_timing(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .cen        ( cen       ),
    .ss         ( ss        ),
    .cen_sr     ( cen_sr    ),
    .cen_sr4    ( cen_sr4   ),
    .cen_sr4b   ( cen_sr4b  ),
    .cen_sr32   ( cen_sr32  ),
    .cen_48k    ( cen_48k   ),
    .state_freeze           ( normal_freeze ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd1 ),
    .auto_ss_data_out       ( state_timing ),
    .auto_ss_ack            ( ack_timing )
);

// ROM interface

jt6295_rom #(.RST_ALL(RST_ALL)) u_rom(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .cen4       ( cen_sr4       ),
    .cen32      ( cen_sr32      ),
    // Each parallel accessing device
    .adpcm_addr ( ch_addr       ),
    .ctrl_addr  ( { 8'd0, ctrl_addr } ),
    // Data
    .adpcm_dout ( ch_data       ),
    .ctrl_dout  ( ctrl_data     ),
    // Ok
    .ctrl_ok    ( ctrl_ok       ),
    // ROM interface
    .rom_addr   ( rom_addr      ),
    .rom_data   ( rom_data      ),
    .rom_ok     ( rom_ok        ),
    .state_freeze           ( normal_freeze ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd2 ),
    .auto_ss_data_out       ( state_rom ),
    .auto_ss_ack            ( ack_rom )
);

// CPU interface

jt6295_ctrl #(.RST_ALL(RST_ALL), .TRX_RESTART(TRX_RESTART), .TBL_ATOMIC(TBL_ATOMIC)) u_ctrl(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .cen1       ( cen_sr        ),
    .cen4       ( cen_sr4       ),
    // CPU
    .wrn        ( wrn           ),
    .din        ( din           ),
    // Channel address
    .start_addr ( start_addr    ),
    .stop_addr  ( stop_addr     ),
    // Attenuation
    .att        ( att           ),
    // ROM interface
    .rom_addr   ( ctrl_addr     ),
    .rom_data   ( ctrl_data     ),
    .rom_ok     ( ctrl_ok       ),

    .start      ( start         ),
    .stop       ( stop          ),
    .busy       ( busy          ),
    .ack        ( ack           ),
    .stop_ack   ( stop_ack      ),
    .zero       ( zero          ),
    .wr_last    ( wr_last       ),
    .wr_cmd     ( wr_cmd        ),
    .state_freeze           ( normal_freeze ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd3 ),
    .auto_ss_data_out       ( state_ctrl ),
    .auto_ss_ack            ( ack_ctrl )
);

jt6295_serial #(.RST_ALL(RST_ALL), .PHRASE_END(PHRASE_END), .TRX_RESTART(TRX_RESTART)) u_serial(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .cen        ( cen_sr        ),
    .cen4       ( cen_sr4       ),
    // Flow
    .start_addr ( start_addr    ),
    .stop_addr  ( stop_addr     ),
    .att        ( att           ),
    .start      ( start         ),
    .stop       ( stop          ),
    .busy       ( busy          ),
    .ack        ( ack           ),
    .stop_ack   ( stop_ack      ),
    .zero       ( zero          ),
    // ADPCM data feed
    .rom_addr   ( ch_addr       ),
    .rom_data   ( ch_data       ),
    // serialized data
    .pipe_en    ( pipe_en       ),
    .pipe_att   ( pipe_att      ),
    .pipe_data  ( pipe_data     ),
    .pipe_hold  ( pipe_hold     ),
    .state_freeze           ( normal_freeze ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd4 ),
    .auto_ss_data_out       ( state_serial ),
    .auto_ss_ack            ( ack_serial )
);

jt6295_adpcm u_adpcm(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .cen        ( cen_sr4       ),
    // serialized data
    .en         ( pipe_en       ),
    .hold       ( pipe_hold     ),
    .att        ( pipe_att      ),
    .data       ( pipe_data     ),
    .sound      ( pipe_snd      ),
    .state_freeze           ( normal_freeze ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd6 ),
    .auto_ss_data_out       ( state_adpcm ),
    .auto_ss_ack            ( ack_adpcm )
);

jt6295_acc #(.INTERPOL(INTERPOL)) u_acc(
    .rst        ( rst           ),
    .clk        ( clk           ),
    .cen        ( cen_sr        ),
    .cen4       ( cen_sr4       ),
    // serialized data
    .sound_in   ( pipe_snd      ),
    .sound_out  ( sound         ),
    .sample     ( cen_eff       ),
    .state_freeze           ( normal_freeze ),
    .auto_ss_rd             ( auto_ss_rd    ),
    .auto_ss_wr             ( auto_ss_wr    ),
    .auto_ss_data_in        ( auto_ss_data_in ),
    .auto_ss_device_idx     ( auto_ss_device_idx ),
    .auto_ss_state_idx      ( auto_ss_state_idx ),
    .auto_ss_base_device_idx( auto_ss_base_device_idx + 8'd10 ),
    .auto_ss_data_out       ( state_acc ),
    .auto_ss_ack            ( ack_acc )
);

`ifdef SIMULATION
integer fsnd;
initial begin
    fsnd=$fopen("jt6295.raw","wb");
end
wire signed [15:0] snd_log = { sound, 2'b0 };
always @(posedge cen_sr) begin
    $fwrite(fsnd,"%u", {snd_log, snd_log});
end
`endif
endmodule
