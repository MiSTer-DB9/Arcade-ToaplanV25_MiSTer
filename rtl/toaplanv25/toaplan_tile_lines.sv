// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// Owns publication only. The line producer may finish early but cannot replace
// the display bank mid-line. An incomplete row is invisible at its deadline.
module toaplan_tile_lines (
    input  wire logic        clk, rst,
    input  wire logic        launch,
    input  wire logic [8:0]  target_row,
    output logic        available,
    input  wire logic        boundary,
    output logic        cancel,
    output logic        missed,
    output logic        probe_finished,

    input  wire logic [2:0]  pix_valid,
    input  wire logic [26:0] pix_row, pix_x,
    input  wire logic [44:0] pix,
    input  wire logic        done,
    input  wire logic [8:0]  done_row,
    input  wire logic [1:0]  done_status,

    input  wire logic [8:0]  x, y,
    output logic        valid,
    output logic [44:0] pixels
);
    logic display_bank, display_valid, busy, complete, retired, expired;
    logic [8:0] display_row, build_row;
    logic [8:0] count[3];
    wire finished = done && busy && !expired && done_row==build_row && done_status==0 &&
                    count[0]==9'd320 && count[1]==9'd320 && count[2]==9'd320;
    assign available = !busy;
    assign cancel = expired;
    assign probe_finished = finished;

    always_ff @(posedge clk) begin
        missed <= 1'b0;
        if (rst) begin
            display_bank <= 1'b0;
            display_valid <= 1'b0;
            display_row <= '0;
            build_row <= '0;
            busy <= 1'b0;
            complete <= 1'b0;
            retired <= 1'b0;
            expired <= 1'b0;
        end else begin
            if (launch && available) begin
                build_row <= target_row;
                busy <= 1'b1;
                retired <= 1'b0;
            end
            if (finished) complete <= 1'b1;
            if (done && busy) retired <= 1'b1;
            if (boundary) begin
                display_valid <= busy && (complete || finished);
                complete <= 1'b0;
                if (busy && (complete || finished)) begin
                    display_bank <= !display_bank;
                    display_row <= build_row;
                    busy <= 1'b0;
                end else if (busy && !expired) begin
                    missed <= 1'b1;
                    if (done || retired) busy <= 1'b0;
                    else expired <= 1'b1;
                end
            end
            if (done && expired) begin
                expired <= 1'b0;
                busy <= 1'b0;
            end
        end
    end

    logic [44:0] read_q;
    always_ff @(posedge clk) valid <= !rst && display_valid && y==display_row && x<9'd320;
    assign pixels = valid ? read_q : '0;
    genvar p;
    generate for (p=0; p<3; p=p+1) begin : plane
        wire [8:0] pos = pix_x[9*p+:9];
        wire write_pixel = !rst && busy && !expired && !retired && pix_valid[p] &&
                           pix_row[9*p+:9]==build_row && pos==count[p] && pos<9'd320;
        always_ff @(posedge clk) begin
            if (rst || (launch && available)) count[p] <= '0;
            else if (write_pixel) count[p] <= count[p]+9'd1;
        end
`ifdef TOAPLAN_M10K
        // Display and producer always use opposite halves. Reading the old
        // display half on the publication edge matches the RTL model.
        altsyncram #(
            .intended_device_family("Cyclone V"),.ram_block_type("M10K"),.operation_mode("DUAL_PORT"),
            .width_a(15),.widthad_a(10),.numwords_a(1024),.width_b(15),.widthad_b(10),.numwords_b(1024),
            .address_reg_b("CLOCK0"),.rdcontrol_reg_b("CLOCK0"),.outdata_reg_b("UNREGISTERED"),
            .read_during_write_mode_mixed_ports("DONT_CARE")
        ) line (
            .clock0(clk),.wren_a(write_pixel),.address_a({!display_bank,pos}),.data_a(pix[15*p+:15]),
            .rden_b(1'b1),.address_b({display_bank,x}),.q_b(read_q[15*p+:15])
        );
`else
        logic [14:0] line[0:1023];
        always_ff @(posedge clk) begin
            if (write_pixel) line[{!display_bank,pos}] <= pix[15*p+:15];
            read_q[15*p+:15] <= line[{display_bank,x}];
        end
`endif
    end endgenerate
endmodule
`default_nettype wire
