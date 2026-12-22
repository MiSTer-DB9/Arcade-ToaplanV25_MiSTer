// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// 81 MHz system clock and forwarded SDRAM clock; instance pll|pll_inst|altera_pll_i matches sys_top.sdc.
module toaplan_clock (
    input  wire refclk,
    output wire sys, sdram_pin, locked
);
    wire memory_phase;
    toaplan_clock_pll pll_inst (.refclk(refclk),.outclk_0(sys),.outclk_1(memory_phase),.locked(locked));
    altddio_out #(.width(1),.intended_device_family("Cyclone V"),.power_up_high("OFF")) memory_clock (
        .outclock(memory_phase),.datain_h(1'b0),.datain_l(1'b1),.dataout(sdram_pin),
        .oe(1'b1),.outclocken(1'b1),.aclr(1'b0),.aset(1'b0),.sclr(1'b0),.sset(1'b0),.oe_out()
    );
endmodule

// Two 81 MHz outputs: the system clock and the SDRAM clock phase.
module toaplan_clock_pll (
    input  wire refclk,
    output wire outclk_0, outclk_1, locked
);
    altera_pll #(
        .fractional_vco_multiplier("false"),.reference_clock_frequency("50.0 MHz"),
        .operation_mode("direct"),.number_of_clocks(2),
        .output_clock_frequency0("81.000000 MHz"),.phase_shift0("0 ps"),.duty_cycle0(50),
        .output_clock_frequency1("81.000000 MHz"),.phase_shift1("2469 ps"),.duty_cycle1(50),
        .pll_type("General"),.pll_subtype("General")
    ) altera_pll_i (
        .refclk(refclk),.rst(1'b0),.locked(locked),.outclk({outclk_1,outclk_0}),.fbclk(1'b0),.fboutclk()
    );
endmodule
`default_nettype wire
