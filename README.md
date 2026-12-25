# AXI4-Lite Slave Verification (SystemVerilog)

A self-checking **SystemVerilog** project that implements and verifies a simple **AXI4-Lite Slave** with 4×32-bit registers using **Icarus Verilog (`iverilog -g2012`)**, **`vvp`**, and **GTKWave** on Windows.

## Overview
This project models a 5-channel AXI4-Lite slave (`AW`, `W`, `B`, `AR`, `R`) with:
- A 4-register memory bank (`0x00`, `0x04`, `0x08`, `0x0C`)
- Byte-strobe (`wstrb`) support for partial writes
- Independent `AW` and `W` arrival handling (same cycle or staggered)
- `VALID`/`READY` handshake and stall holding (`BVALID`/`BRESP` and `RVALID`/`RDATA`/`RRESP` stay stable when `READY = 0`)
- Error responses for invalid addresses (`SLVERR` for misaligned, `DECERR` for out-of-range)

## Folder Structure
```text
axi4-lite-slave-tb/
├── rtl/
│   └── axi4_lite_slave.sv   # AXI4-Lite slave design (5 channels, 4x32-bit regs)
├── tb/
│   ├── axi4_lite_if.sv      # SystemVerilog interface for AW, W, B, AR, R
│   └── tb_axi_slave.sv      # Self-checking testbench + watchdog + VCD dump
├── sim/
│   ├── run_sim.bat          # Windows script to compile, run, and open GTKWave
│   ├── axi_slave.vcd        # Simulation waveform file
│   └── waveform.png         # GTKWave screenshot
├── .gitignore
└── README.md
```

## Address Map & Responses
| Address | Alignment | Response | Behavior |
| :--- | :--- | :--- | :--- |
| `0x00` – `0x0C` | 4-byte aligned (`addr[1:0] == 2'b00`) | `OKAY` (`2'b00`) | Valid read/write (`wstrb` selects bytes to write) |
| `0x00` – `0x0F` | Misaligned (`addr[1:0] != 2'b00`, e.g. `0x02`) | `SLVERR` (`2'b10`) | Rejected; reads return `0xDEAD_BEEF` |
| `>= 0x10` | Any | `DECERR` (`2'b11`) | Out-of-range; reads return `0xDEAD_BEEF` |

## Tests Included (`tb/tb_axi_slave.sv`)
| # | Test | What It Checks | Result |
| :--- | :--- | :--- | :--- |
| 1 | Basic Write & Read | Full 32-bit write/read (`wstrb=1111`) and single-byte write (`wstrb=0001`) | PASS |
| 2 | Back-to-Back & Staggered | Sequential writes/reads across `0x00`–`0x0C`, including `W` arriving 1 cycle after `AW` | PASS |
| 3 | Stall & Hold | Holds `BREADY=0` for 3 cycles and `RREADY=0` for 3 cycles; checks signals stay stable | PASS |
| 4 | Error Responses | Misaligned (`0x02` → `SLVERR`) and out-of-range (`0x10` → `DECERR`) writes/reads | PASS |
| 5 | Timeout Watchdog | `fork...join_any` + `disable fork` stops simulation if a handshake hangs past 200 cycles | PASS |

## How to Run (Windows)
Run from the project folder:
```bat
sim\run_sim.bat
```
This compiles with `iverilog -g2012`, runs the testbench using `vvp`, saves `sim\axi_slave.vcd`, and opens **GTKWave**.

## Simulation Output
```text
============================================================
  SUMMARY REPORT
============================================================
  TOTAL_WRITES          = 9
  TOTAL_READS           = 9
  ERROR_RESPS           = 4
  STALL_CYCLES          = 6
  SCOREBOARD_MISMATCHES = 0
  STATUS                = PASS
============================================================
$finish called at 680000 (1ps)
```

## GTKWave Waveform
![AXI4-Lite Slave GTKWave Waveform](sim/waveform.png)

## Tool Notes & Next Steps
- Built and verified locally with **Icarus Verilog (`iverilog -g2012`)**, which covers SystemVerilog RTL, interfaces, procedural tasks, and `fork...join_any` watchdogs.
- **Planned improvements:** Add a UVM testbench, concurrent SystemVerilog Assertions (SVA), and functional coverage using EDA Playground or a commercial simulator (since `iverilog` does not support full UVM/SVA).
