# March C- SRAM BIST Controller & Verification Environment

An automated **Memory Built-In Self-Test (MBIST)** controller and self-checking **SystemVerilog** verification environment targeting a **256×32 SRAM** array, synthesized and timing-verified on a **Xilinx Artix-7 FPGA** at **200 MHz**.

---

## Key Implementation & Verification Metrics

| Metric | Value |
| :--- | :--- |
| **Algorithm** | March C- |
| **Memory Under Test** | 256 × 32-bit SRAM |
| **Target Device** | Xilinx Artix-7 (`xc7a12ticsg325-1L`) |
| **Clock Frequency** | 200 MHz |
| **LUT Utilization** | 108 LUTs |
| **Flip-Flop Utilization** | 77 FFs |
| **Functional Coverage** | **98.81%** |
| **Post-Implementation Timing Simulation** | **24 / 24 passing test runs** |
| **Toolchain** | AMD Vivado & XSim |

---

## Architecture Overview

The design integrates a finite-state machine (FSM) BIST controller with a 256×32 SRAM block to execute the full March C- read/write sequence automatically and flag faulty locations without external pattern generation.

* **RTL Design (`SystemVerilog`)**: Parameterized address/data generation, March C- FSM control, and comparator logic to detect memory faults.
* **Self-Checking Verification Environment**: Automated testbench featuring a scoreboard, SystemVerilog Assertions (SVA), and functional coverage bins to validate normal operation and fault-injection scenarios.

---

## Repository Structure

```text
sram-mbist-controller/
├── sram_mbist_verif.srcs/   # SystemVerilog RTL, testbench, and constraints
├── sram_mbist_verif.xpr     # AMD Vivado project file
├── .gitattributes
└── README.md
