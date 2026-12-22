// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Walk only the declared score bytes. Probe every initialization sentinel
// before publishing a capture or allowing any restore write.
module toaplan_score_walk (
    input  wire logic        clk, reset, start, restore, layout_valid, check_guards,
    input  wire logic [2:0]  range_count,
    output logic [1:0]  range_query,
    input  wire logic [15:0] range_offset,
    input  wire logic [8:0]  range_length,
    input  wire logic [7:0]  range_first, range_last,
    output logic        busy, done, matched,
    output logic        ram_req, ram_write,
    output logic [14:0] ram_addr,
    output logic [1:0]  ram_lanes,
    output logic [15:0] ram_data,
    input  wire logic        ram_ready, ram_done,
    input  wire logic [15:0] ram_q,
    output logic [7:0]  file_offset,
    input  wire logic [7:0]  file_data,
    output logic        capture,
    output logic [7:0]  capture_data
);
    typedef enum logic [2:0] {IDLE, ISSUE, WAIT_RAM, FETCH_BYTE} state_t;
    state_t state;
    logic writing, guard, last_guard;
    logic [8:0] byte_in_range;
    wire [15:0] addr = range_offset+
                       (guard ? (last_guard ? {7'd0,range_length}-16'd1 : 16'd0)
                              : {7'd0,byte_in_range});
    wire [7:0] read_byte = addr[0] ? ram_q[7:0] : ram_q[15:8];
    wire [7:0] expected = last_guard ? range_last : range_first;
    wire final_range = {1'b0,range_query}==range_count-3'd1;
    assign busy = state!=IDLE;
    assign ram_req = state==ISSUE;
    assign ram_write = writing && !guard;
    assign ram_addr = addr[15:1];
    assign ram_lanes = addr[0] ? 2'b01 : 2'b10;
    assign ram_data = {file_data,file_data};
    assign capture = state==WAIT_RAM && ram_done && !guard && !writing;
    assign capture_data = read_byte;

    always_ff @(posedge clk) begin
        done <= 1'b0;
        if (reset) begin
            state <= IDLE;
            matched <= 1'b0;
            writing <= 1'b0;
            guard <= 1'b1;
            last_guard <= 1'b0;
            range_query <= '0;
            byte_in_range <= '0;
            file_offset <= '0;
        end else begin
            case (state)
                IDLE: if (start) begin
                    writing <= restore;
                    matched <= 1'b0;
                    guard <= restore || check_guards;
                    last_guard <= 1'b0;
                    range_query <= '0;
                    byte_in_range <= '0;
                    file_offset <= '0;
                    if (layout_valid) state <= ISSUE;
                    else done <= 1'b1;
                end
                FETCH_BYTE: state <= ISSUE; // Allow one clock for the file RAM read.
                ISSUE: if (ram_ready) state <= WAIT_RAM;
                WAIT_RAM: if (ram_done) begin
                    if (guard) begin
                        if (read_byte!=expected) begin
                            state <= IDLE;
                            done <= 1'b1;
                        end else if (!last_guard) begin
                            last_guard <= 1'b1;
                            state <= ISSUE;
                        end else if (!final_range) begin
                            range_query <= range_query+1'b1;
                            last_guard <= 1'b0;
                            state <= ISSUE;
                        end else begin
                            guard <= 1'b0;
                            range_query <= '0;
                            state <= writing ? FETCH_BYTE : ISSUE;
                        end
                    end else if (byte_in_range==range_length-9'd1 && final_range) begin
                        matched <= 1'b1;
                        done <= 1'b1;
                        state <= IDLE;
                    end else begin
                        if (byte_in_range==range_length-9'd1) begin
                            range_query <= range_query+1'b1;
                            byte_in_range <= '0;
                        end else byte_in_range <= byte_in_range+1'b1;
                        file_offset <= file_offset+1'b1;
                        state <= writing ? FETCH_BYTE : ISSUE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
