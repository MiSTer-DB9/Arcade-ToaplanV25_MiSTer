derive_pll_clocks

# Forwarded SDRAM clock: inverted DDIO copy of the 81 MHz PLL's second output.
set memory_phase [get_pins {emu|pll|pll_inst|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}]
if {[get_collection_size $memory_phase] != 1} {error "Missing unique SDRAM PLL output"}
create_generated_clock -name SDRAM_CLK -divide_by 1 -invert -source $memory_phase [get_ports SDRAM_CLK]
derive_clock_uncertainty

# SDRAM pad timing against the forwarded clock.
set_input_delay -clock SDRAM_CLK -max 8.0 [get_ports {SDRAM_DQ[*]}]
set_input_delay -clock SDRAM_CLK -min 2.5 [get_ports {SDRAM_DQ[*]}]
set sdram_outputs [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nCS SDRAM_nRAS SDRAM_nCAS SDRAM_nWE SDRAM_CKE}]
set_output_delay -clock SDRAM_CLK -max 2.5 $sdram_outputs
set_output_delay -clock SDRAM_CLK -min -1.8 $sdram_outputs
# CAP_DELAY=1 qualifies the next SYS capture edge; leave physical hold intact.
set captures [get_registers {*|storage|ram|rdata_reg[*]}]
if {[get_collection_size $captures] != 16} {error "Missing SDRAM capture registers"}
set_multicycle_path -setup -end -from [get_ports {SDRAM_DQ[*]}] -to $captures 2
set_multicycle_path -hold -end -from [get_ports {SDRAM_DQ[*]}] -to $captures 0
