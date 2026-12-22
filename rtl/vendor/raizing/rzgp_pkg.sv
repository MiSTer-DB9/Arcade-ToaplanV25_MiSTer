// Defines GP command, storage, capture, and state-access constants.


// Source: RaizingGPControl-Handoff (manifest SHA-256 14d7a851f05703873f549acd85e66c60e3bf4acbaacc6addf3d0b4556fca02ed).
// Behavioral references: MAME gp9001.cpp/gp9001.h (BSD-3-Clause, Quench / David Haywood) and Garegga PCB measurements.
// SPDX-License-Identifier: GPL-3.0-or-later

`timescale 1ns/1ps
/* verilator lint_off UNUSEDPARAM */
package rzgp_pkg;


  // Selects the board profile at compile time.

  localparam int PROFILE_UNSUPPORTED = 0;
  localparam int PROFILE_GAREGGA     = 1;  // Battle Garegga (PCB-measured)
  localparam int PROFILE_BATRIDER    = 2;  // Armed Police Batrider (transfer)
  localparam int PROFILE_BAKRAID     = 3;  // Battle Bakraid (transfer)
  localparam int PROFILE_MAHOUDAI    = 4;  // Mahou Daisakusen / Sorcer Striker (transfer)
  localparam int PROFILE_KINGDMGP    = 5;  // Shippu Mahou Daisakusen / Kingdom Grandprix (transfer)

  // Selects the profile through a constant integer parameter.


  function automatic bit profile_is_supported(input int id);
    return (id >= PROFILE_GAREGGA) && (id <= PROFILE_KINGDMGP);
  endfunction

  // All supported profiles use the same capture age constants.


  function automatic bit profile_is_measured(input int id);
    return (id == PROFILE_GAREGGA);
  endfunction


  // Normalized GP command offsets (word_offset[2:1]; bit 0 is an alias)
  // Public model: gp9001.cpp read()/write() switch on (offset & 0xc/2).

  localparam logic [1:0] OFF_POINTER = 2'd0;  // write: voffs ; read: unhandled
  localparam logic [1:0] OFF_VRAM    = 2'd1;  // write/read: videoram16, +1
  localparam logic [1:0] OFF_SELECT  = 2'd2;  // write: scroll_reg_select ; read: unhandled
  localparam logic [1:0] OFF_DATA    = 2'd3;  // write: scroll_reg_data ; read: vdpstatus

  localparam logic [15:0] UNHANDLED_READ_DATA = 16'hFFFF; // public model return
  localparam logic [15:0] FAULT_READ_DATA     = 16'hFFFF; // FPGA policy

  // The raw selector retains bits 6:4 but the register switch ignores them.


  localparam int REG_TM0_X = 0;
  localparam int REG_TM0_Y = 1;
  localparam int REG_TM1_X = 2;
  localparam int REG_TM1_Y = 3;
  localparam int REG_TM2_X = 4;
  localparam int REG_TM2_Y = 5;
  localparam int REG_SP_X  = 6;
  localparam int REG_SP_Y  = 7;
  localparam int REG_CTRL_0E = 14; // public model: "initialise video controller?"; falls through to IRQ ack
  localparam int REG_CTRL_0F = 15; // public model: vint_out_cb(0) = interrupt acknowledge


  // Defines the canonical VRAM geometry.

  localparam int VRAM_WORDS_TOTAL   = 'h1C00;  // canonical words 0..0x1bff
  localparam int TILE_REGION_WORDS  = 'h0800;  // 1024 attribute/code pairs
  localparam int SPRITE_WORDS       = 'h0400;  // 256 entries x 4 words
  localparam int SPRITE_BASE_WORD   = 'h1800;
  localparam int SPRITE_MIRROR_WORD = 'h1C00;  // ..0x1fff mirrors 0x1800..0x1bff
  localparam int POINTER_DECODE_BITS = 13;       // pointer[12:0] reaches the modeled space


  // Defines descriptor and scroll ages and the physical generation slot count.


  localparam int POLICY_DESCRIPTOR_AGE   = 2;  // Uses two descriptor updates of delay (Garegga PCB A003 recovery P01-P03).
  localparam int POLICY_SPR_SCROLL_Y_AGE = 1;  // Uses one sprite Y-scroll update of delay (Garegga PCB A003 recovery P06).
  localparam int POLICY_SPR_SCROLL_X_AGE = 0;  // Uses live sprite X scroll (Garegga PCB A003 recovery P05).
  localparam int GEN_SLOTS               = 3;  // 2 retained generations + 1 landing slot
  localparam int GEN_ENTRIES             = 256;
  localparam int GEN_SLOT_ADDR_BITS      = 10; // {slot[1:0], entry[7:0]}


  // Defines the state-access regions and register indices.

  localparam logic [3:0] ST_REGION_REGS = 4'd0;
  localparam logic [3:0] ST_REGION_VRAM = 4'd1;
  localparam logic [3:0] ST_REGION_GEN  = 4'd2;

  localparam int ST_REG_POINTER   = 0;
  localparam int ST_REG_SELECT    = 1;
  localparam int ST_REG_YVIEW     = 2;  // [15:0] value, [16] valid
  localparam int ST_REG_GENBOOK   = 3;  // [1:0] prev, [3:2] latest, [5:4] free, [21:6] capture_seq
  localparam int ST_REG_SLOT0     = 4;  // [15:0] seq, [16] valid, [17] collided
  localparam int ST_REG_SLOT1     = 5;
  localparam int ST_REG_SLOT2     = 6;
  localparam int ST_REG_COUNTERS  = 7;  // read-only diagnostics
  localparam int ST_REG_SCROLL0   = 16; // 16..31: [15:0] value, [16] flip, [17] written

  localparam logic [1:0] ST_ERR_NONE      = 2'd0;
  localparam logic [1:0] ST_ERR_OWNERSHIP = 2'd1; // owner not quiesced
  localparam logic [1:0] ST_ERR_RANGE     = 2'd2; // bad region/index or read-only

endpackage
/* verilator lint_on UNUSEDPARAM */
