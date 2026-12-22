// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// The CPU keeps its original RAM port and latency. The second port may read
// while the game runs, but restore writes require exclusive ownership.
module toaplan_work_ram (
    input  wire logic        clk, rst,
    input  wire logic        cpu_en, cpu_write,
    input  wire logic [14:0] cpu_addr,
    input  wire logic [15:0] cpu_data,
    input  wire logic [1:0]  cpu_lanes,
    output logic [15:0] cpu_q,
    input  wire logic        service_req, service_write, service_owns,
    input  wire logic [14:0] service_addr,
    input  wire logic [15:0] service_data,
    input  wire logic [1:0]  service_lanes,
    output logic        service_ready, service_done,
    output logic [15:0] service_q
);
    assign service_ready = !rst && (!service_write || (service_owns && !cpu_en));
    wire service_en = service_req && service_ready;
    always_ff @(posedge clk) service_done <= service_en;
`ifdef TOAPLAN_M10K
    altsyncram #(
        .intended_device_family("Cyclone V"),.ram_block_type("M10K"),.operation_mode("BIDIR_DUAL_PORT"),
        .width_a(16),.widthad_a(15),.numwords_a(32768),.width_byteena_a(2),
        .width_b(16),.widthad_b(15),.numwords_b(32768),.width_byteena_b(2),.byte_size(8),
        .address_reg_b("CLOCK0"),.rdcontrol_reg_b("CLOCK0"),
        .indata_reg_b("CLOCK0"),.wrcontrol_wraddress_reg_b("CLOCK0"),.byteena_reg_b("CLOCK0"),
        .outdata_reg_a("UNREGISTERED"),.outdata_reg_b("UNREGISTERED"),
        .power_up_uninitialized("FALSE"),.read_during_write_mode_mixed_ports("OLD_DATA"),
        .read_during_write_mode_port_a("DONT_CARE"),.read_during_write_mode_port_b("DONT_CARE")
    ) memory (
        .clock0(clk),.address_a(cpu_addr),.data_a(cpu_data),.byteena_a(cpu_lanes),
        .wren_a(cpu_en && cpu_write),.rden_a(cpu_en && !cpu_write),.q_a(cpu_q),
        .address_b(service_addr),.data_b(service_data),.byteena_b(service_lanes),
        .wren_b(service_en && service_write),.rden_b(service_en && !service_write),.q_b(service_q)
    );
`else
    logic [15:0] memory[0:32767];
    initial for (int i=0; i<32768; i++) memory[i]='0;
    always @(posedge clk) begin
        if (cpu_en) begin
            if (!cpu_write) cpu_q <= memory[cpu_addr];
            else for (int lane=0; lane<2; lane++)
                if (cpu_lanes[lane]) memory[cpu_addr][8*lane+:8] <= cpu_data[8*lane+:8];
        end
        if (service_en) begin
            if (!service_write) service_q <= memory[service_addr];
            else for (int lane=0; lane<2; lane++)
                if (service_lanes[lane]) memory[service_addr][8*lane+:8] <= service_data[8*lane+:8];
        end
    end
`endif
endmodule
`default_nettype wire
