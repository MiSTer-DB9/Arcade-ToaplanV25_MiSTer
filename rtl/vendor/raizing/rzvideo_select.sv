package rzvideo_pkg;

  typedef enum logic [2:0] {
    WIN_BACKDROP = 3'd0,
    WIN_TILE_A   = 3'd1,
    WIN_TILE_B   = 3'd2,
    WIN_TILE_C   = 3'd3,
    WIN_SPRITE   = 3'd4,
    WIN_TEXT     = 3'd5
  } winner_e;

endpackage

module rzvideo_select (
  input  logic [2:0]  tile_opaque,
  input  logic [11:0] tile_rank,
  input  logic [32:0] tile_index,
  input  logic        sprite_opaque,
  input  logic [3:0]  sprite_rank,
  input  logic [10:0] sprite_index,
  input  logic        text_opaque,
  input  logic [10:0] text_index,
  output logic [10:0] palette_index,
  output logic [2:0]  winner
);
  import rzvideo_pkg::*;
  // The tile rank mask and tie order match nine measured overlaps on Garegga PCB A33-P23.
  localparam logic [3:0] TILE_RANK_MASK = 4'he;

  logic        part_a, part_b, part_c, part_s, part_t;
  logic [3:0]  eff_a, eff_b, eff_c;
  logic [10:0] idx_a, idx_b, idx_c;

  assign part_a = tile_opaque[0];
  assign part_b = tile_opaque[1];
  assign part_c = tile_opaque[2];
  assign part_s = sprite_opaque;
  assign part_t = text_opaque;

  assign eff_a = tile_rank[3:0]  & TILE_RANK_MASK;
  assign eff_b = tile_rank[7:4]  & TILE_RANK_MASK;
  assign eff_c = tile_rank[11:8] & TILE_RANK_MASK;
  assign idx_a = tile_index[10:0];
  assign idx_b = tile_index[21:11];
  assign idx_c = tile_index[32:22];

  logic        cb_part, cb_is_c;
  logic [3:0]  cb_rank;
  logic [10:0] cb_idx;

  assign cb_is_c = part_c && (!part_b || (eff_c >= eff_b));
  assign cb_part = part_c || part_b;
  assign cb_rank = cb_is_c ? eff_c : eff_b;
  assign cb_idx  = cb_is_c ? idx_c : idx_b;

  logic        tile_part, tile_is_cb;
  logic [3:0]  tile_rank_win;
  logic [10:0] tile_idx;
  logic [2:0]  tile_win;

  assign tile_is_cb    = cb_part && (!part_a || (cb_rank >= eff_a));
  assign tile_part     = cb_part || part_a;
  assign tile_rank_win = tile_is_cb ? cb_rank : eff_a;
  assign tile_idx      = tile_is_cb ? cb_idx : idx_a;

  always_comb begin
    if (!tile_is_cb)  tile_win = WIN_TILE_A;
    else if (cb_is_c) tile_win = WIN_TILE_C;
    else              tile_win = WIN_TILE_B;
  end

  logic sprite_wins;

  assign sprite_wins = part_s && (!tile_part || (sprite_rank >= tile_rank_win));

  always_comb begin
    palette_index = 11'd0;
    winner        = WIN_BACKDROP;
    if (part_t) begin
      palette_index = text_index;
      winner        = WIN_TEXT;
    end else if (sprite_wins) begin
      palette_index = sprite_index;
      winner        = WIN_SPRITE;
    end else if (tile_part) begin
      palette_index = tile_idx;
      winner        = tile_win;
    end
  end

endmodule
