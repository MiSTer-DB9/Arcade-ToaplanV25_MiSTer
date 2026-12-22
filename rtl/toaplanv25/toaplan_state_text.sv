// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_text (
    input  wire logic        clk, rst, owned,
    input  wire logic [13:0] word_index,
    input  wire logic        capture_request, restore_valid,
    input  wire logic [63:0] restore_word,
    output logic        capture_valid, restore_ready,
    output logic [63:0] capture_word,
    output logic        text_access, text_write,
    output logic [23:0] text_addr,
    output logic [15:0] text_data,
    input  wire logic [15:0] text_q
);
    localparam [13:0] SELECT=14'd1024, SCROLL=14'd1088, GLYPH=14'd1152, WORD_COUNT=14'd9344;
    typedef enum logic [1:0] {IDLE, ISSUE, RESPONSE, COMPLETE} phase_t;
    phase_t phase;
    logic [1:0] beat;
    wire [13:0] glyph_word = word_index-GLYPH;
    assign text_access = !rst && owned && phase==ISSUE;
    assign text_data = capture_word[15:0];
    assign capture_valid = !rst && owned && phase==COMPLETE && !text_write;
    assign restore_ready = !rst && owned && phase==COMPLETE && text_write;
    always_ff @(posedge clk) begin
        if (rst || !owned) phase <= IDLE;
        else case (phase)
            IDLE: if ((capture_request || restore_valid) && word_index<WORD_COUNT) begin
                text_write <= restore_valid;
                capture_word <= restore_valid ? restore_word : 64'd0;
                beat <= 0;
                if (word_index<SELECT) text_addr <= {11'h280,word_index[9:0],3'b000};
                else if (word_index<SCROLL) text_addr <= {15'h2810,word_index[5:0],3'b000};
                else if (word_index<GLYPH) text_addr <= {15'h2818,word_index[5:0],3'b000};
                else text_addr <= {8'h60,glyph_word[12:0],3'b000};
                phase <= ISSUE;
            end
            ISSUE: phase <= RESPONSE;
            RESPONSE: begin
                capture_word <= text_write ? capture_word>>16 : {text_q,capture_word[63:16]};
                if (beat==3) phase <= COMPLETE;
                else begin
                    beat <= beat+1'b1;
                    text_addr <= text_addr+24'd2;
                    phase <= ISSUE;
                end
            end
            COMPLETE: phase <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
