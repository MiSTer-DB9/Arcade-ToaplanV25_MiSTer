// SPDX-License-Identifier: GPL-3.0-or-later
// Independent Raizing sprite producer: shared constants.
// Profiles are static elaboration parameters; there is no runtime selector.
package rzspr_pkg;
  localparam int PROFILE_SORCER   = 0;
  localparam int PROFILE_KINGDOM  = 1;
  localparam int PROFILE_GAREGGA  = 2;
  localparam int PROFILE_BATRIDER = 3;
  localparam int PROFILE_BAKRAID  = 4;

  localparam int PIXELS_PER_LINE  = 320;   // FPGA contract: 320 accepted samples per job
  localparam int LINES_PER_FRAME  = 240;   // destination Y 0..239
  localparam int DESCRIPTORS      = 256;   // descriptor list length (public model)

  typedef enum logic [1:0] {
    ST_COMPLETE  = 2'd0,
    ST_CANCELLED = 2'd1,
    ST_REJECTED  = 2'd2,
    ST_FAULTED   = 2'd3
  } status_e;

  // Public-model graphics element count per profile: half_bytes / 16 elements,
  // expressed as the width of the element (code) counter. 0 = unsupported profile.
  function automatic int code_bits(input int profile);
    case (profile)
      PROFILE_SORCER:   return 16;   // 1 MiB halves
      PROFILE_KINGDOM:  return 17;   // 2 MiB halves
      PROFILE_GAREGGA:  return 18;   // 4 MiB halves
      PROFILE_BATRIDER: return 19;   // 8 MiB halves, banked
      PROFILE_BAKRAID:  return 19;   // 8 MiB halves, banked
      default:          return 0;
    endcase
  endfunction

  function automatic bit profile_banked(input int profile);
    return (profile == PROFILE_BATRIDER) || (profile == PROFILE_BAKRAID);
  endfunction

  function automatic bit profile_known(input int profile);
    return code_bits(profile) != 0;
  endfunction
endpackage
