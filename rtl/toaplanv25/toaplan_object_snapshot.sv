// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_object_snapshot (
    input  wire logic        clk, rst,
    input  wire logic        capture, publish,
    output logic        capture_ready, pending,
    output logic        source_read,
    output logic [7:0]  source_index,
    input  wire logic        source_valid,
    input  wire logic [63:0] source_entry,
    input  wire logic        object_read,
    input  wire logic [7:0]  object_index,
    output logic        object_valid,
    output logic [63:0] object_entry
);
    logic capturing, last_issued, active_bank, active_valid;
    logic [7:0] write_index;
    wire store_entry = !rst && capturing && source_valid;
    wire read_entry = !rst && active_valid && object_read;

    // The board chooses both edges. A read on the publish edge uses the
    // previous bank. Source replies must be ordered, one per issued index.
    assign capture_ready = !rst && !capturing && !pending;
    assign source_read = !rst && capturing && !last_issued;

    rzgp_sdp_ram #(.AW(9), .DW(64), .DEPTH(512)) u_tables (
        .clk(clk), .w_en(store_entry), .w_addr({!active_bank, write_index}), .w_data(source_entry),
        .r_en(read_entry), .r_addr({active_bank, object_index}), .r_q(object_entry)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            capturing <= 1'b0;
            last_issued <= 1'b0;
            active_bank <= 1'b0;
            active_valid <= 1'b0;
            source_index <= 8'd0;
            write_index <= 8'd0;
            pending <= 1'b0;
            object_valid <= 1'b0;
        end else begin
            object_valid <= read_entry;
            if (capture && capture_ready) begin
                capturing <= 1'b1;
                last_issued <= 1'b0;
                source_index <= 8'd0;
                write_index <= 8'd0;
            end
            if (source_read) begin
                if (&source_index) last_issued <= 1'b1;
                else source_index <= source_index + 8'd1;
            end
            if (store_entry) begin
                if (&write_index) begin
                    capturing <= 1'b0;
                    pending <= 1'b1;
                end else write_index <= write_index + 8'd1;
            end
            if (publish && pending) begin
                active_bank <= !active_bank;
                active_valid <= 1'b1;
                pending <= 1'b0;
            end
        end
    end
endmodule
`default_nettype wire
