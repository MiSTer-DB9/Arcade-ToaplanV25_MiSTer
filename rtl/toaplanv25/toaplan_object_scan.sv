// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Ordered descriptor-to-row conversion. The caller supplies effective scroll,
// including any board origin, and starts a fresh chain for each line.
module toaplan_object_scan #(
    // High ranks are hidden on Garegga in a different GP control mode.
    parameter bit SHOW_HIGH_RANKS = 1'b1
) (
    input  wire logic        clk, rst, start, cancel,
    input  wire logic [7:0]  row,
    input  wire logic [8:0]  scroll_x, scroll_y,
    input  wire logic        flip_x, flip_y,
    input  wire logic        descriptor_valid,
    output logic        descriptor_ready,
    input  wire logic [63:0] descriptor,
    output logic        work_valid,
    input  wire logic        work_ready,
    output logic [46:0] work, // {code[18:0], source_y[2:0], x[9:0], flip_x, width_minus_1, priority, palette}
    output logic        empty
);
    typedef struct packed {
        logic [17:0] code;
        logic [3:0] width_m1, height_m1, rank;
        logic [5:0] palette;
    } shape_t;
    shape_t shape1, shape2;
    logic [8:0] history_x[0:15], history_y[0:15];
    logic [15:0] history_valid;
    logic [8:0] scx, scy, anchor_x, anchor_y;
    logic [7:0] target_y;
    logic global_x, global_y, local_x, local_y, draw_x, draw_y, valid1, valid2;
    logic signed [9:0] cell_x, cell_y;
    logic candidate_valid, have_work;
    logic [46:0] candidate;

    wire advance = !work_valid || work_ready;
    assign descriptor_ready = advance && !rst && !start && !cancel;
    assign empty = !valid1 && !valid2 && !candidate_valid && !work_valid;
    wire [3:0] rank = descriptor[11:8];
    wire chained = descriptor[14] && history_valid[rank];
    wire [8:0] new_x = descriptor[47:39] + (chained ? history_x[rank] : 9'd0);
    wire [8:0] new_y = descriptor[63:55] + (chained ? history_y[rank] : 9'd0);
    wire signed [10:0] delta_y = $signed({3'b0,target_y}) - $signed({cell_y[9],cell_y});
    wire signed [10:0] image_y = draw_y ? 11'sd7-delta_y : delta_y;
    wire row_hit = image_y[10:7]==0 && image_y[6:3]<=shape2.height_m1;
    wire [7:0] row_offset = image_y[6:3] * ({4'd0,shape2.width_m1}+8'd1);
    wire [18:0] row_code = {1'b0,shape2.code} + {11'd0,row_offset};
    // Applying the same row twice is idempotent. Keep descriptor history
    // independent, and never skip across a different visible row job.
    wire emit_work = candidate_valid && (!have_work || candidate!=work);

    function automatic logic signed [9:0] position(
        input logic [8:0] anchor, scroll,
        input logic local_flip, global_flip,
        input logic signed [10:0] span
    );
        logic [8:0] coordinate;
        logic signed [10:0] edge_pos;
        begin
            coordinate = anchor-scroll;
            edge_pos = $signed({2'b0,coordinate});
            if (local_flip) begin
                edge_pos = edge_pos-11'sd7;
                if (edge_pos>=11'sd448) edge_pos=edge_pos-11'sd512;
            end else if (edge_pos>=11'sd384) edge_pos=edge_pos-11'sd512;
            if (global_flip) edge_pos=span-edge_pos;
            return edge_pos[9:0];
        end
    endfunction

    always_ff @(posedge clk) begin
        if (rst || start || cancel) begin
            valid1 <= 1'b0;
            valid2 <= 1'b0;
            candidate_valid <= 1'b0;
            work_valid <= 1'b0;
            have_work <= 1'b0;
            history_valid <= '0;
            if (rst || start) begin
                scx <= scroll_x;
                scy <= scroll_y;
                global_x <= flip_x;
                global_y <= flip_y;
                target_y <= row;
            end
        end else if (advance) begin
            // Chaining precedes visibility. Disabled and transparent entries
            // still move their own rank's origin (Garegga A33 P05).
            valid1 <= descriptor_valid && descriptor[15] && (SHOW_HIGH_RANKS || !rank[3]);
            if (descriptor_valid) begin
                history_x[rank] <= new_x;
                history_y[rank] <= new_y;
                history_valid[rank] <= 1'b1;
                anchor_x <= new_x;
                anchor_y <= new_y;
                local_x <= descriptor[12];
                local_y <= descriptor[13];
                shape1 <= {{descriptor[1:0],descriptor[31:16]},descriptor[35:32],
                           descriptor[51:48],rank,descriptor[7:2]};
            end
            valid2 <= valid1;
            cell_x <= position(anchor_x,scx,local_x,global_x,11'sd320);
            cell_y <= position(anchor_y,scy,local_y,global_y,11'sd240);
            draw_x <= local_x ^ global_x;
            draw_y <= local_y ^ global_y;
            shape2 <= shape1;
            candidate_valid <= valid2 && row_hit;
            candidate <= {row_code,image_y[2:0],cell_x,draw_x,shape2.width_m1,shape2.rank,shape2.palette};
            work_valid <= emit_work;
            if (emit_work) begin
                work <= candidate;
                have_work <= 1'b1;
            end
        end
    end
endmodule
`default_nettype wire
