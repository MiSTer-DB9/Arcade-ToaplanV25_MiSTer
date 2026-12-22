// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_file #(
    parameter [28:0] BASE = 29'h07c00000, // 0x3e000000 in byte addresses
    parameter integer SLOT_BITS = 19, // log2 of 64-bit words in each slot
    parameter [31:0] SCHEMA = 32'd1
) (
    input  wire clk, reset,
    input  wire command, save,
    input  wire [1:0] slot,
    input  wire [31:0] game_id,
    input  wire [SLOT_BITS-1:0] payload_words,
    output wire busy, hold_request, load_active,
    input  wire held,
    output reg  done, rejected,

    output wire [SLOT_BITS-1:0] state_index,
    output wire capture_request,
    input  wire capture_valid,
    input  wire [63:0] capture_word,
    output wire restore_valid,
    output wire [63:0] restore_word,
    input  wire restore_ready,

    output wire mem_request, mem_write,
    output wire [28:0] mem_addr,
    output wire [63:0] mem_data,
    input  wire mem_ready, mem_response,
    input  wire [63:0] mem_result
);
    localparam [63:0] SIGNATURE = {SCHEMA,32'h53565054}; // "TPVS" on disk
    localparam [SLOT_BITS-1:0] FIRST_WORD = 3;
    localparam [SLOT_BITS-1:0] MAX_WORDS = {SLOT_BITS{1'b1}} - 2'd2;
    typedef enum logic [3:0] {
        IDLE, READ_WORD, RECEIVE, WAIT_HOLD, CAPTURE, WRITE_WORD,
        CRC_BYTES, APPLY_WORD, WRITE_SIGNATURE, WRITE_CHECK,
        INVALIDATE, PUBLISH
    } phase_t;
    phase_t phase;
    reg saving, applying;
    reg [28:0] slot_base;
    reg [SLOT_BITS-1:0] addr, words, index;
    reg [31:0] id, marker, crc, check_crc;
    reg [63:0] word_data;
    reg [2:0] byte_count;

    // DDR returns a read on a later cycle and preserves accepted write order.
    assign busy = phase != IDLE;
    assign hold_request = busy && (saving || applying);
    assign load_active = busy && applying;
    assign state_index = index;
    assign capture_request = phase == CAPTURE;
    assign restore_valid = phase == APPLY_WORD;
    assign restore_word = word_data;
    assign mem_write = phase == WRITE_WORD || phase == WRITE_SIGNATURE ||
                       phase == WRITE_CHECK || phase == INVALIDATE || phase == PUBLISH;
    assign mem_request = mem_write || phase == READ_WORD;
    assign mem_addr = slot_base | {{(29-SLOT_BITS){1'b0}},addr};
    wire [31:0] size32 = (32'(words) + 32'd2) << 1;
    assign mem_data = (phase == INVALIDATE) ? {32'd0,marker} :
                      (phase == PUBLISH) ? {size32,marker} :
                      (phase == WRITE_SIGNATURE) ? SIGNATURE :
                      (phase == WRITE_CHECK) ? {id,~crc} : word_data;

    function automatic [31:0] crc8(input [31:0] previous, input [7:0] data);
        reg [31:0] value;
        value = previous ^ {24'd0,data};
        for (integer b = 0; b < 8; b = b + 1)
            value = (value >> 1) ^ (value[0] ? 32'hedb88320 : 32'd0);
        return value;
    endfunction
    wire [31:0] crc_next = crc8(crc,word_data[7:0]);

    always @(posedge clk) begin
        done <= 0;
        rejected <= 0;
        if (reset) begin
            phase <= IDLE;
            saving <= 0;
            applying <= 0;
        end else case (phase)
            IDLE: if (command) begin
                if (payload_words == 0 || payload_words > MAX_WORDS) rejected <= 1;
                else begin
                    saving <= save;
                    applying <= 0;
                    slot_base <= BASE | (29'(slot) << SLOT_BITS);
                    id <= game_id;
                    words <= payload_words;
                    addr <= 0;
                    index <= 0;
                    crc <= '1;
                    phase <= READ_WORD;
                end
            end
            READ_WORD: if (mem_ready) phase <= RECEIVE;
            RECEIVE: if (mem_response) begin
                case (addr)
                    0: if (saving) begin
                        marker <= mem_result[31:0];
                        phase <= WAIT_HOLD;
                    end else if (mem_result[63:32] == size32) begin
                        addr <= 1;
                        phase <= READ_WORD;
                    end else begin
                        rejected <= 1;
                        phase <= IDLE;
                    end
                    1: if (mem_result == SIGNATURE) begin
                        addr <= 2;
                        phase <= READ_WORD;
                    end else begin
                        rejected <= 1;
                        phase <= IDLE;
                    end
                    2: if (mem_result[63:32] == id) begin
                        check_crc <= mem_result[31:0];
                        addr <= FIRST_WORD;
                        phase <= READ_WORD;
                    end else begin
                        rejected <= 1;
                        phase <= IDLE;
                    end
                    default: begin
                        word_data <= mem_result;
                        byte_count <= 0;
                        phase <= applying ? APPLY_WORD : CRC_BYTES;
                    end
                endcase
            end
            WAIT_HOLD: if (held) phase <= saving ? INVALIDATE : READ_WORD;
            // Hide the slot from Main before replacing any data; publish the new counter last.
            INVALIDATE: if (mem_ready) begin
                marker <= marker + 32'd1;
                addr <= FIRST_WORD;
                phase <= CAPTURE;
            end
            CAPTURE: if (capture_valid) begin
                word_data <= capture_word;
                byte_count <= 0;
                phase <= WRITE_WORD;
            end
            WRITE_WORD: if (mem_ready) phase <= CRC_BYTES;
            CRC_BYTES: begin
                crc <= crc_next;
                word_data <= word_data >> 8;
                byte_count <= byte_count + 1'd1;
                if (byte_count == 3'd7) begin
                    if (index != words - 1'd1) begin
                        index <= index + 1'd1;
                        addr <= addr + 1'd1;
                        phase <= saving ? CAPTURE : READ_WORD;
                    end else if (saving) begin
                        addr <= 1;
                        phase <= WRITE_SIGNATURE;
                    end else if (~crc_next == check_crc) begin
                        // Only the verified second pass may write live state.
                        applying <= 1;
                        index <= 0;
                        addr <= FIRST_WORD;
                        phase <= WAIT_HOLD;
                    end else begin
                        rejected <= 1;
                        phase <= IDLE;
                    end
                end
            end
            APPLY_WORD: if (restore_ready) begin
                if (index == words - 1'd1) begin
                    done <= 1;
                    phase <= IDLE;
                end else begin
                    index <= index + 1'd1;
                    addr <= addr + 1'd1;
                    phase <= READ_WORD;
                end
            end
            WRITE_SIGNATURE: if (mem_ready) begin
                addr <= 2;
                phase <= WRITE_CHECK;
            end
            WRITE_CHECK: if (mem_ready) begin
                addr <= 0;
                phase <= PUBLISH;
            end
            PUBLISH: if (mem_ready) begin
                done <= 1;
                phase <= IDLE;
            end
            default: phase <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
