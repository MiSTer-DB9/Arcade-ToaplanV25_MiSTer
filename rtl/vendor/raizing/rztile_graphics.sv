// SPDX-License-Identifier: GPL-3.0-or-later
// Computes the byte address of a graphics row within its ROM half.

// The unbanked group starts from all 16 code bits (sampled upper codes on Garegga PCB A33-P17).
// Batrider and Bakraid replace the high group bits with the selected bank value.

// The group wraps at half_bytes/16 before the row offset is added.
// The byte address is 16*group + 2*row.

// An unsupported profile uses a zero group mask.
module rztile_gfxaddr #(
  parameter int PROFILE = 2
) (
  input  logic [15:0] code,
  input  logic        qx,
  input  logic        qy,
  input  logic [2:0]  row,
  input  logic [31:0] banks,   // entry i at [4i+3:4i]
  output logic [22:0] addr     // row byte address within a half
);
  import rztile_pkg::*;
  localparam int HALF_BITS = (PROFILE == PROFILE_SORCER)   ? 20 :
                             (PROFILE == PROFILE_KINGDOM)  ? 21 :
                             (PROFILE == PROFILE_GAREGGA)  ? 22 :
                             (PROFILE == PROFILE_BATRIDER) ? 23 :
                             (PROFILE == PROFILE_BAKRAID)  ? 23 : 0;
  localparam bit BANKED     = (PROFILE == PROFILE_BATRIDER) || (PROFILE == PROFILE_BAKRAID);
  localparam int GROUP_BITS = (HALF_BITS > 4) ? (HALF_BITS - 4) : 0;
  localparam logic [18:0] WRAP_MASK = (GROUP_BITS >= 19) ? 19'h7ffff :
                                      ((19'd1 << GROUP_BITS) - 19'd1);

  logic [17:0] g18;
  logic [2:0]  bank_sel;
  logic [3:0]  bank;
  logic [18:0] g19, group;

  assign g18      = {code, qy, qx};
  assign bank_sel = g18[17:15];
  assign bank     = banks[4*bank_sel +: 4];
  assign g19      = BANKED ? {bank, g18[14:0]} : {1'b0, g18};
  assign group    = g19 & WRAP_MASK;
  assign addr     = {group, row, 1'b0};
endmodule

// SPDX-License-Identifier: GPL-3.0-or-later
// Decodes a packed graphics row into eight four-bit pens.

// raw[7:0]   = H0[a]     raw[15:8]  = H0[a+1]
// raw[23:16] = H1[a]     raw[31:24] = H1[a+1]      (packed by byte identity)

// Pixel k takes bit 7-k from each of the four ROM bytes.
// The pen bits from high to low come from H1[a+1], H1[a], H0[a+1], and H0[a].



module rztile_rowdec (
  input  logic [31:0] raw,
  output logic [31:0] pens   // pens[4k+3:4k] = pen of pixel k
);
  genvar k;
  generate
    for (k = 0; k < 8; k++) begin : g_pix
      assign pens[4*k+3] = raw[31-k];   // H1[a+1] bit 7-k -> pen bit 3
      assign pens[4*k+2] = raw[23-k];   // H1[a]   bit 7-k -> pen bit 2
      assign pens[4*k+1] = raw[15-k];   // H0[a+1] bit 7-k -> pen bit 1
      assign pens[4*k+0] = raw[7-k];    // H0[a]   bit 7-k -> pen bit 0
    end
  endgenerate
endmodule
