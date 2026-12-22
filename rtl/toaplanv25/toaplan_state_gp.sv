// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_gp (
    input  wire logic                 clk, rst, owned,
    input  wire logic [1:0]           present,
    input  wire logic [11:0]          word_index,
    input  wire logic                 capture_request, restore_valid,
    input  wire logic [63:0]          restore_word,
    output logic                 capture_valid, restore_ready,
    output logic [63:0]          capture_word,
    output logic [11:0]          word_count,

    input  wire logic [1:0][15:0]     pointer, selector, flip, written, vram_q,
    input  wire logic [1:0][255:0]    registers,
    output logic                 chip, vram_read, vram_write, register_write,
    output logic [12:0]          vram_addr,
    output logic [4:0]           register_index,
    output logic [15:0]          data,
    output logic                 register_flip, register_written
);
    // From 0x1c00, the fourth GP9001 VRAM window aliases the sprite RAM.
    localparam [11:0] VRAM_WORDS = 12'd1792, CHIP_WORDS = VRAM_WORDS+12'd5;
    assign word_count = present[1] ? CHIP_WORDS+CHIP_WORDS : present[0] ? CHIP_WORDS : 12'd0;
    wire next_chip = word_index>=CHIP_WORDS;
    wire [11:0] chip_word = next_chip ? word_index-CHIP_WORDS : word_index;
    typedef enum logic [2:0] {IDLE, ISSUE, READ_VALUE, CONTROL_READ, COMPLETE} phase_t;
    phase_t phase;
    logic writing, vram_word;
    logic [2:0] section;
    logic [1:0] beat;
    logic [15:0] restore_flip, restore_written;
    wire active = !rst && owned && phase==ISSUE;
    assign vram_read = active && vram_word && !writing;
    assign vram_write = active && vram_word && writing;
    assign register_write = active && !vram_word;
    assign register_index = section==0 ? {4'd0,beat[0]} : {1'b1,vram_addr[3:0]};
    assign register_flip = section!=0 && restore_flip[vram_addr[3:0]];
    assign register_written = section!=0 && restore_written[vram_addr[3:0]];
    assign data = capture_word[15:0];
    assign capture_valid = owned && !rst && phase==COMPLETE && !writing;
    assign restore_ready = owned && !rst && phase==COMPLETE && writing;

    always_ff @(posedge clk) begin
        if (rst || !owned) begin
            phase <= IDLE;
            restore_flip <= '0;
            restore_written <= '0;
        end else case (phase)
            IDLE: if ((capture_request || restore_valid) && word_index<word_count) begin
                chip <= next_chip;
                writing <= restore_valid;
                vram_word <= chip_word<VRAM_WORDS;
                section <= chip_word[2:0];
                beat <= 0;
                capture_word <= restore_valid ? restore_word : 64'd0;
                if (chip_word<VRAM_WORDS) begin
                    vram_addr <= {chip_word[10:0],2'b00};
                    phase <= ISSUE;
                end else if (restore_valid) begin
                    if (chip_word[2:0]==0) {restore_written,restore_flip} <= restore_word[63:32];
                    vram_addr <= {9'd0,2'(chip_word[2:0]-3'd1),2'b00};
                    phase <= ISSUE;
                end else phase <= CONTROL_READ;
            end
            CONTROL_READ: begin
                if (section==0) capture_word <= {written[chip],flip[chip],selector[chip],pointer[chip]};
                else capture_word <= registers[chip][64*2'(section-3'd1)+:64];
                phase <= COMPLETE;
            end
            ISSUE: if (!writing) phase <= READ_VALUE;
            else begin
                capture_word <= capture_word >> 16;
                if (beat==3 || (!vram_word && section==0 && beat==1)) phase <= COMPLETE;
                else begin
                    beat <= beat+1'b1;
                    vram_addr <= vram_addr+1'b1;
                end
            end
            READ_VALUE: begin
                capture_word <= {vram_q[chip],capture_word[63:16]};
                if (beat==3) phase <= COMPLETE;
                else begin
                    beat <= beat+1'b1;
                    vram_addr <= vram_addr+1'b1;
                    phase <= ISSUE;
                end
            end
            COMPLETE: phase <= IDLE;
            default: phase <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
