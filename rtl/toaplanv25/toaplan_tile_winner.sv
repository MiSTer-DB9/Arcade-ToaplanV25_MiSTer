// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_tile_winner (
    input  wire logic [14:0] a, b, c, // {raw priority, palette index}
    output logic [14:0] pixel,
    output logic [1:0]  source_id
);
    import rzvideo_pkg::*;
    wire [2:0] winner;
    wire [10:0] index;

    rzvideo_select u_select (
        .tile_opaque({c[3:0]!=0, b[3:0]!=0, a[3:0]!=0}),
        .tile_rank({c[14:11], b[14:11], a[14:11]}),
        .tile_index({c[10:0], b[10:0], a[10:0]}),
        .sprite_opaque(1'b0), .sprite_rank(4'd0), .sprite_index(11'd0),
        .text_opaque(1'b0), .text_index(11'd0),
        .palette_index(index), .winner(winner)
    );

    always_comb begin
        case (winner)
            WIN_TILE_A: begin pixel={a[14:12],1'b0,index}; source_id=2'd0; end
            WIN_TILE_B: begin pixel={b[14:12],1'b0,index}; source_id=2'd1; end
            WIN_TILE_C: begin pixel={c[14:12],1'b0,index}; source_id=2'd2; end
            default:    begin pixel=15'd0; source_id=2'd3; end
        endcase
    end
endmodule
`default_nettype wire
