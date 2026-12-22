// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// External palette-index mixer, after priority selection within each GP.
module toaplan_pixel_mix (
    input  wire logic        gp1_present, gp0_overlay,
    input  wire logic [10:0] gp0_index, gp1_index,
    output logic [10:0] index
);
    wire opaque0 = gp0_index[3:0]!=0;
    wire opaque1 = gp1_present && gp1_index[3:0]!=0;
    // Batsugun's external comparison uses LUT address bits 10:7, not
    // either chip's internal tile/sprite priority. GP0 wins a tie.
    // Dogyuun instead places opaque GP0 pixels over GP1.
    assign index = opaque1 && (!opaque0 || (!gp0_overlay && gp0_index[10:7]>gp1_index[10:7])) ? gp1_index :
                   opaque0 ? gp0_index : 11'd0;
endmodule
`default_nettype wire
