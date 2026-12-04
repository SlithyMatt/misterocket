derive_pll_clocks
derive_clock_uncertainty

# core specific constraints

# The ROCKET88 CPU runs on clk_sys with a clock enable (cpu_en) that is high
# at most once every 8 clocks, and the bus gives its inputs and outputs fixed
# settling times (see rtl/mr_core.sv):
#   - inside the CPU: 8 clocks between enabled edges
#   - CPU outputs (address, read, write, data) -> the latched request, the
#     SDRAM controller (accesses start from the CPU's outputs) and the
#     loader's registers (which yield to a CPU access): 2 clocks
#   - read data (rdata, or the SDRAM controller's capture register selected
#     by din_sd), reset, IRQ and NMI -> CPU: 3 clocks (the CPU's path from its
#     data input through the ALU to the flags is close to 20 ns)
#   - the same sources -> through the CPU's combinational logic (its internal
#     data bus passes dIn to dOut) -> the CPU output destinations: 2 clocks.
#     Those destinations only take CPU outputs at cnt 1, and every source
#     last changed at least 4 clocks before that (rdata and din_sd at cnt 2
#     or 5 of the previous step, the SDRAM read data when that step's read
#     completed, before cpu_en).
# cpu_en itself is an ordinary single-clock path.

set cpu_regs [get_registers {*|mr_core:core|Rocket88:cpu|*}]
set cpu_dest [get_registers {*|mr_core:core|rq_* *|mr_core:core|ld_* *|mr_sdram:sdram|*}]
set cpu_src  [get_registers {*|mr_core:core|rdata* *|mr_core:core|din_sd *|mr_core:core|cpu_reset_n *|mr_core:core|cpu_irq_n *|mr_core:core|cpu_nmi_n *|mr_sdram:sdram|dq_in* *|mr_sdram:sdram|rd_hi}]

set_multicycle_path -from $cpu_regs -to $cpu_regs -setup -end 8
set_multicycle_path -from $cpu_regs -to $cpu_regs -hold -end 7

set_multicycle_path -from $cpu_regs -to $cpu_dest -setup -end 2
set_multicycle_path -from $cpu_regs -to $cpu_dest -hold -end 1

set_multicycle_path -from $cpu_src -to $cpu_regs -setup -end 3
set_multicycle_path -from $cpu_src -to $cpu_regs -hold -end 2

set_multicycle_path -from $cpu_src -to $cpu_dest -setup -end 2
set_multicycle_path -from $cpu_src -to $cpu_dest -hold -end 1

# jt51 (the YM2151) runs on clk_sys with clock enables at 3.58 MHz and half
# that. Its phase generator's registers are all enabled by the slower one
# (every 56 clocks or so), and the registers feeding them change only on
# those enables too, so paths into it have 2 clocks.
set fm_pg [get_registers {*|jt51:fm|jt51_pg:u_pg|*}]
set_multicycle_path -to $fm_pg -setup -end 2
set_multicycle_path -to $fm_pg -hold -end 1
