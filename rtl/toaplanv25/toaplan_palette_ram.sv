// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// One palette for all boards. The pixel port sees the old word on a collision.
module toaplan_palette_ram (
    input  wire logic clk, en, wr,
    input  wire logic [10:0] addr,
    input  wire logic [1:0] lanes,
    input  wire logic [15:0] data,
    output logic [15:0] q,
    input  wire logic pixel_read,
    input  wire logic [10:0] pixel_addr,
    output logic [15:0] pixel_q
);
`ifdef TOAPLAN_M10K
    altsyncram #(
        .intended_device_family("Cyclone V"),.ram_block_type("M10K"),.operation_mode("BIDIR_DUAL_PORT"),
        .width_a(16),.widthad_a(11),.numwords_a(2048),.width_byteena_a(2),.byte_size(8),
        .width_b(16),.widthad_b(11),.numwords_b(2048),.width_byteena_b(2),
        .address_reg_b("CLOCK0"),.rdcontrol_reg_b("CLOCK0"),
        .indata_reg_b("CLOCK0"),.wrcontrol_wraddress_reg_b("CLOCK0"),.byteena_reg_b("CLOCK0"),
        .outdata_reg_a("UNREGISTERED"),.outdata_reg_b("UNREGISTERED"),
        .power_up_uninitialized("FALSE"),.read_during_write_mode_mixed_ports("OLD_DATA"),
        .read_during_write_mode_port_a("DONT_CARE"),.read_during_write_mode_port_b("DONT_CARE")
    ) palette_ram (
        .clock0(clk),.address_a(addr),.data_a(data),.byteena_a(lanes),
        .wren_a(en && wr),
        .rden_a(en && !wr),.q_a(q),
        .address_b(pixel_addr),.data_b(16'd0),.byteena_b(2'b11),.wren_b(1'b0),
        .rden_b(pixel_read),.q_b(pixel_q)
    );
`else
    logic [15:0] palette_ram [0:2047];
    initial for (int i=0; i<2048; i++) palette_ram[i]='0;
    always @(posedge clk) if (en) begin
        if (wr) begin
            if (lanes[0]) palette_ram[addr][7:0] <= data[7:0];
            if (lanes[1]) palette_ram[addr][15:8] <= data[15:8];
        end else q <= palette_ram[addr];
    end
    always @(posedge clk) if (pixel_read) pixel_q <= palette_ram[pixel_addr];
`endif
endmodule
`default_nettype wire
