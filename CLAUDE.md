# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a **Xilinx Zynq UltraScale+ MPSoC** project demonstrating **PL (Programmable Logic) reading/writing PS (Processing System) DDR memory** via the AXI HP0 interface. The PL AXI master (at 64-bit data width) writes test patterns to DDR, reads them back, and verifies correctness.

- **Target device**: `xazu5ev-sfvc784-1-i` (ZCU104 evaluation board)
- **Toolchain**: Vivado 2025.1, Vitis 2025.1
- **Board**: ALINX (黑金) / Xilinx ZCU104

## Repository Structure

```
vivado/                          # Hardware (PL) design
├── pl_read_write_ps_ddr.xpr    # Vivado project file
├── pl_read_write_ps_ddr.srcs/
│   ├── sources_1/new/
│   │   ├── top.v               # Top-level Verilog module
│   │   ├── mem_test.v           # Memory test pattern generator/checker
│   │   └── aq_axi_master.v      # AXI4 master IP (Aquaxis)
│   ├── sources_1/bd/design_1/  # Block Design (Zynq PS + reset)
│   └── constrs_1/new/system.xdc # Pin constraints & ILA debug cores
├── pl_read_write_ps_ddr.runs/  # Synthesis/implementation run artifacts
├── pl_read_write_ps_ddr.hw/    # Hardware manager data (ILA captures)
└── top.xsa                      # Exported hardware platform

vitis/                           # Software (PS) design
├── top.xsa                      # Hardware platform copy
├── hello/                       # Hello World application (bare-metal on A53)
│   └── src/
│       ├── helloworld.c         # Simple UART hello world
│       ├── platform.c/.h        # Platform init (caches, UART)
│       └── platform_config.h
├── auto_create_vitis/build_vitis.tcl  # Script to auto-create platform & app
├── boot.bif                     # Boot image definition
├── top.bit                      # PL bitstream
└── BOOT.BIN                     # Final boot image

bootimage/BOOT.BIN               # Deployable boot image copy
```

## Architecture

### PL (Programmable Logic) Hardware

Three modules instantiated in `top.v`:

1. **`mem_test`** (`mem_test.v`) — Test controller FSM:
   - State machine: `IDLE → MEM_WRITE → MEM_READ → (loop or IDLE)`
   - Writes 64-bit data words where each byte equals an incrementing counter value
   - Reads back and asserts `error` on mismatch (checked at `rd_burst_data_valid`)
   - Start address: `0x2000000` in DDR, tests 32MB total
   - Burst length: 128 transfers per AXI burst
   - Parameters: `MEM_DATA_BITS=64`, `ADDR_BITS=27`

2. **`aq_axi_master`** (`aq_axi_master.v`) — AXI4 Master IP:
   - Implements full AXI4 write and read channels
   - Data width: 64-bit, burst type: incremental, burst size: 8 bytes (2'b011)
   - Handles 4KB boundary crossing by splitting bursts at 2KB boundaries
   - Write FSM: IDLE → WA_WAIT → WA_START → WD_WAIT → WD_PROC → WR_WAIT → WR_DONE
   - Read FSM: IDLE → RA_WAIT → RA_START → RD_WAIT → RD_PROC → RD_DONE
   - Flow control: checks `WR_FIFO_EMPTY`/`RD_FIFO_FULL` signals before bursting
   - License: Aquaxis OSL-3.0 (non-commercial) / Aquaxis License 1.0 (commercial)

3. **`design_1_wrapper`** (`ps_block`) — Vivado Block Design wrapper:
   - Contains Zynq UltraScale+ PS IP (`zynq_ultra_ps_e`) with HP0 slave port enabled
   - Contains Processor System Reset IP (`proc_sys_reset`)
   - Clock: PL clock driven to AXI, `axim_rst_n` for reset

### Debug Infrastructure (`system.xdc`)

An ILA (Integrated Logic Analyzer) core `u_ila_0` is configured with 13 probes monitoring:
- `rd_burst_addr` (32-bit), `rd_burst_data` (64-bit), `rd_burst_len` (10-bit)
- `wr_burst_addr` (32-bit), `wr_burst_data` (64-bit), `wr_burst_len` (10-bit)
- Control signals: `rd_burst_req`, `wr_burst_req`, `rd_burst_data_valid`, `wr_burst_data_req`, `rd_burst_finish`, `wr_burst_finish`
- `error` output
- Sample depth: 1024, clock: PL clock from PS

Output pin `error` is assigned to **AE15** (LVCMOS33).

### PS (Processing System) Software

- **Bare-metal** application running on **Cortex-A53 core 0** (EL-2)
- Uses standalone BSP (no OS)
- Simple Hello World via UART (PS UART at 115200 baud)

## Build Flow

### Vivado (Hardware)

```bash
# 1. Open project in Vivado GUI
vivado vivado/pl_read_write_ps_ddr.xpr

# 2. In Vivado Tcl console, or via script:
# Generate block design
generate_target all [get_files vivado/pl_read_write_ps_ddr.srcs/sources_1/bd/design_1/design_1.bd]
# Run synthesis
launch_runs synth_1 -jobs 8
wait_on_run synth_1
# Run implementation
launch_runs impl_1 -jobs 8
wait_on_run impl_1
# Generate bitstream
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

# 3. Export hardware (XSA) for Vitis
write_hw_platform -fixed -include_bit -force -file vivado/top.xsa
```

Bitstream compression is enabled (`BITSTREAM.GENERAL.COMPRESS TRUE`).

### Vitis (Software)

```bash
# 1. Launch Vitis workspace
vitis -workspace vitis &

# 2. Or use the auto-build Tcl script from Vitis Tcl console:
cd vitis/auto_create_vitis
xsct build_vitis.tcl
# This script: creates platform from top.xsa → creates hello app → builds platform → builds app
```

### Boot Image

The `boot.bif` file defines the boot image partition order:
1. FSBL (`zynqmp_fsbl/fsbl_a53.elf`)
2. PMU firmware (`zynqmp_pmufw/pmufw.elf`)
3. PL bitstream (`top.bit`)
4. ARM Trusted Firmware BL31 (`bl31.elf` from Xilinx base platform)
5. Application (`hello.elf`)

Output: `vitis/BOOT.BIN` (also copied to `bootimage/BOOT.BIN`)

## Key Design Parameters

| Parameter | Value |
|-----------|-------|
| AXI data width | 64-bit |
| AXI burst size | 8 bytes (2'b011) |
| Burst length per transaction | 128 (0-127) |
| DDR test start address | 0x2000000 (32MB offset) |
| DDR test size | 0x2000000 (32MB) |
| Memory test granularity | 8-bit counter per byte |
| PL clock | From PS PL_CLK0 |

## Porting to Different Boards

If migrating to a different Zynq MPSoC board:
1. Update the target part in Vivado project settings
2. Update pin constraints in `system.xdc` (especially `error` output pin)
3. Regenerate the Block Design for the new PS DDR configuration
4. Update `boot.bif` paths for the correct board support package
5. Rebuild both Vivado and Vitis projects

## Notes

- The `mem_test.v` FSM loops continuously (WR→RD→WR→RD...) until the total write/read length reaches 32MB, then returns to IDLE. For a continuous test, modify the IDLE state transition.
- The `aq_axi_master` IP handles 4KB AXI boundary crossing internally by splitting bursts at 2KB (2048-byte) boundaries (`reg_wr_adrs + 32'd2048`).
- ILA debug probes are connected to the PS PL_CLK0. If the PS clock configuration changes, the ILA clock frequency property should be updated accordingly.
