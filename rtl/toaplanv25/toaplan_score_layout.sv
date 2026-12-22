// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Version, range count, board, reserved, 32-bit set/media ID, then six bytes
// per range: work-RAM offset, length, first/last initialization sentinels.
module toaplan_score_layout (
    input  wire logic        clk, reset, invalidate, download, wr,
    input  wire logic [2:0]  board_id,
    input  wire logic [26:0] address,
    input  wire logic [7:0]  data,
    input  wire logic [1:0]  query,
    output logic        valid,
    output logic [31:0] title_id,
    output logic [2:0]  range_count,
    output logic [8:0]  score_bytes,
    output logic [14:0] first_word, last_word,
    output logic [15:0] range_offset,
    output logic [8:0]  range_length,
    output logic [7:0]  range_first, range_last
);
    logic receiving, bad;
    logic [5:0] next_address;
    logic [2:0] field, records;
    logic [15:0] offset, length;
    logic [7:0] first;
    logic [3:0][15:0] offsets;
    logic [3:0][8:0] lengths;
    logic [3:0][7:0] firsts,lasts;
    wire [16:0] limit = toaplan_profiles::work_bytes(board_id);
    wire [16:0] limit_next = {1'b0,offset}+{1'b0,length};
    wire [16:0] final_byte = limit_next-17'd1;
    wire [16:0] bytes_next = {8'd0,score_bytes}+{1'b0,length};
    assign range_offset = offsets[query];
    assign range_length = lengths[query];
    assign range_first = firsts[query];
    assign range_last = lasts[query];

    always_ff @(posedge clk) begin
        if (reset || invalidate || (download && !receiving)) begin
            receiving <= download && !reset && !invalidate;
            valid <= 1'b0;
            bad <= wr && download;
            next_address <= '0;
            title_id <= '0;
            range_count <= '0;
            score_bytes <= '0;
            first_word <= '1;
            last_word <= '0;
            field <= '0;
            records <= '0;
        end else if (download && wr) begin
            if (address!={21'd0,next_address} || next_address>=6'd32) bad <= 1'b1;
            else begin
                next_address <= next_address+1'b1;
                case (next_address)
                    6'd0: if (data!=8'd1) bad <= 1'b1;
                    6'd1: if (data>=8'd1 && data<=8'd4) range_count <= data[2:0];
                          else bad <= 1'b1;
                    6'd2: if (data!={5'd0,board_id} || !toaplan_profiles::supported(board_id)) bad <= 1'b1;
                    6'd3: if (data!=0) bad <= 1'b1;
                    6'd4,6'd5,6'd6,6'd7: title_id <= {title_id[23:0],data};
                    default: begin
                        field <= field==3'd5 ? 3'd0 : field+1'b1;
                        case (field)
                            3'd0: offset[15:8] <= data;
                            3'd1: offset[7:0] <= data;
                            3'd2: length[15:8] <= data;
                            3'd3: length[7:0] <= data;
                            3'd4: first <= data;
                            3'd5: begin
                                if (records>=range_count || length==0 || limit_next>limit || bytes_next>17'd256)
                                    bad <= 1'b1;
                                else begin
                                    offsets[records[1:0]] <= offset;
                                    lengths[records[1:0]] <= length[8:0];
                                    firsts[records[1:0]] <= first;
                                    lasts[records[1:0]] <= data;
                                    score_bytes <= bytes_next[8:0];
                                    if (offset[15:1]<first_word) first_word <= offset[15:1];
                                    if (final_byte[15:1]>last_word) last_word <= final_byte[15:1];
                                end
                                records <= records+1'b1;
                            end
                            default: bad <= 1'b1;
                        endcase
                    end
                endcase
            end
        end else if (!download && receiving) begin
            receiving <= 1'b0;
            valid <= !bad && field==0 && records!=0 && records==range_count && title_id!=0 && score_bytes!=0;
        end
    end
endmodule
`default_nettype wire
