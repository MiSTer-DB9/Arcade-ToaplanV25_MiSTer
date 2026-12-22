// SPDX-License-Identifier: GPL-3.0-or-later
// Defines the tile producer's profile, ROM half size, and completion codes.




package rztile_pkg;
  // The elaboration profile selects the ROM geometry and address banking.
  // Unsupported profiles reject a line without requesting data or emitting pixels.
  localparam int PROFILE_SORCER   = 0;   // Sorcer Striker,  half 0x100000
  localparam int PROFILE_KINGDOM  = 1;   // Kingdom Grandprix, half 0x200000
  localparam int PROFILE_GAREGGA  = 2;   // Battle Garegga,  half 0x400000
  localparam int PROFILE_BATRIDER = 3;   // Batrider, half 0x800000, banked
  localparam int PROFILE_BAKRAID  = 4;   // Battle Bakraid, half 0x800000, banked

  localparam int PIXELS_PER_PLANE = 320;

  // Job completion status (held valid/ready payload).
  typedef enum logic [1:0] {
    ST_COMPLETE  = 2'd0,  // all 960 samples accepted
    ST_CANCELLED = 2'd1,  // flushed; remaining samples suppressed
    ST_REJECTED  = 2'd2,  // unknown profile; no request, no sample
    ST_FAULTED   = 2'd3   // aborted after a same-edge response fault
  } status_e;
endpackage
