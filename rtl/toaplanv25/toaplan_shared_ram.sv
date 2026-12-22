// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_shared_ram (
    input  wire logic clk,
    input  wire logic main_read, main_write,
    input  wire logic [14:0] main_addr,
    input  wire logic [7:0] main_data,
    output logic [7:0] main_q,
    input  wire logic sound_en, sound_write,
    input  wire logic [14:0] sound_addr,
    input  wire logic [7:0] sound_wdata,
    output logic [7:0] sound_rdata
);
`ifdef TOAPLAN_M10K
    altsyncram #(
        .intended_device_family("Cyclone V"),.ram_block_type("M10K"),.operation_mode("BIDIR_DUAL_PORT"),
        .width_a(8),.widthad_a(15),.numwords_a(32768),
        .width_b(8),.widthad_b(15),.numwords_b(32768),
        .address_reg_b("CLOCK0"),.indata_reg_b("CLOCK0"),.wrcontrol_wraddress_reg_b("CLOCK0"),
        .rdcontrol_reg_b("CLOCK0"),.outdata_reg_a("UNREGISTERED"),.outdata_reg_b("UNREGISTERED"),
        .power_up_uninitialized("FALSE"),.read_during_write_mode_mixed_ports("DONT_CARE"),
        .read_during_write_mode_port_a("DONT_CARE"),.read_during_write_mode_port_b("DONT_CARE")
    ) shared_ram (
        .clock0(clk),.address_a(main_addr),.data_a(main_data),
        .wren_a(main_write),.rden_a(main_read),.q_a(main_q),
        .address_b(sound_addr),.data_b(sound_wdata),.wren_b(sound_en && sound_write),
        .rden_b(sound_en && !sound_write),.q_b(sound_rdata)
    );
`else
    logic [7:0] shared_ram [0:32767];
    initial for (int i=0; i<32768; i++) shared_ram[i]='0;
    always @(posedge clk) begin
        if (main_write) shared_ram[main_addr] <= main_data;
        else if (main_read) main_q <= shared_ram[main_addr];
    end
    always @(posedge clk) if (sound_en) begin
        if (sound_write) shared_ram[sound_addr] <= sound_wdata;
        else sound_rdata <= shared_ram[sound_addr];
    end
`endif
endmodule
`default_nettype wire
