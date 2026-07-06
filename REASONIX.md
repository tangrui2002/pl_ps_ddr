# REASONIX.md — PL Read/Write PS DDR

## Stack

- **Language** — Verilog (PL hardware) + C (PS bare-metal)
- **Target** — Xilinx Zynq UltraScale+ `xazu5ev-sfvc784-1-i` (ZCU104 board)
- **Toolchain** — Vivado 2025.1 + Vitis 2025.1
- **AXI Master IP** — Aquaxis `aq_axi_master.v` (64-bit AXI4, OSL-3.0 / commercial dual-license)
- **Debug** — ILA core (1024 depth, 13 probes) configured in `system.xdc`

## Layout

| Path | Contents |
|------|----------|
| `vivado/` | PL hardware: `top.v`, `mem_test.v`, `aq_axi_master.v`, block design, XDC constraints, `.xpr` project |
| `vitis/` | PS software: `helloworld.c` (KNN demo), auto-build TCL (`build_vitis.tcl`), `boot.bif`, exported `.xsa`, build artifacts |
| `bootimage/` | Deployable `BOOT.BIN` copy |

## Commands

```bash
# Synthesize + implement + bitstream (Vivado Tcl console)
launch_runs synth_1 -jobs 8
wait_on_run synth_1
launch_runs impl_1 -jobs 8
wait_on_run impl_1
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

# Export hardware platform for Vitis
write_hw_platform -fixed -include_bit -force -file vivado/top.xsa

# Auto-create platform + app + build (must source Xilinx env first)
source /home/tangrui/Xilinx/2025.1/Vitis/settings64.sh
cd vitis/auto_create_vitis && xsct build_vitis.tcl
```

## Conventions

- **Signal naming** — snake_case with burst/wr/rd/axim prefixes (`rd_burst_data_valid`, `M_AXI_AWADDR`)
- **FSM states** — `WAIT_GO`, `READ_QUERY`, `READ_INPUT`, `WRITE_RESULTS`, `WRITE_DONE` are `ALL_CAPS` localparams
- **DDR address map** — word addresses (×8 = AXI byte): CTRL=`0x02000000`, QUERY=`0x02000001`, INPUT=`0x02000002`, OUTPUT=`0x02000100`
- **Control protocol** — GO=`0xA5A5…` / DONE=`0x5A5A…` handshake via single-word AXI read/write to CTRL_ADDR
- **Debug attributes** — PL debug probes use `(*mark_debug="true"*)` on Verilog port declarations
- **Module parameterization** — `#(parameter MEM_DATA_BITS=64, ADDR_BITS=32)` style
- **Header format** — All `.v` sources share a Company/Engineer/Create Date/Revision block (ALINX黑金)
- **XDC dual role** — `system.xdc` combines pin constraints with ILA debug core creation

## Watch out for

- `aq_axi_master.v` retains an **Aquaxis dual-license header** — must be preserved on redistribution
- The Vivado project is `vivado/pl_read_write_ps_ddr.xpr`, **not** `design_1.xpr`
- Block design (`design_1.bd`) is **Vivado GUI-generated** — hand-editing the wrapper is error-prone
- `psu_init.c` / `psu_init.h` under `vitis/` are **auto-generated** by Vitis, not hand-edited
- The `.xsa` from `write_hw_platform` must be re-exported after any PL change before rebuilding Vitis
- All PL source `.v` files live under `vivado/pl_read_write_ps_ddr.srcs/sources_1/new/`
