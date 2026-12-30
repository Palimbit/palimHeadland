// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// The A20 gate of the Headland HT102 (G2 GC102) strapped as the data buffer
// (pin 73 to VSS; GC101/GC102 data sheet, February 1988, pp.11 and 13-14).
// Pin A20 (9) is CPUA20 (77) conditioned by A20G (6): with CPUHLDA (74) low,
// A20 follows CPUA20 while A20G is high and is driven low while A20G is low;
// with CPUHLDA high the pin is in high impedance and the bus holder (DMA or
// an I/O channel master) drives bit 20 (p.13).
//
// address_in: the address of the access; bit 20 is CPUA20 for a CPU access.
// requester:  0 the CPU (CPUHLDA low), 1 DMA, 2 an I/O channel master
//             (CPUHLDA high); 3 is treated as not the CPU.
// cpu_a20:    the A20G input (the 8042 output that gates A20).
// address:    the address after the gate.
module palim_ht102_a20_gate (
    input logic [23:0] address_in,
    input logic [1:0] requester,
    input logic cpu_a20,
    output logic [23:0] address
);
    wire cpu_cycle = requester == 2'd0;
    assign address = {address_in[23:21], cpu_cycle ? address_in[20] && cpu_a20 : address_in[20], address_in[19:0]};
endmodule
