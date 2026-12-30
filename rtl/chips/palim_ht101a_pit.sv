// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit)
// The 8254 function of the Headland HT101A (G2 GC101): palim_pit8254 of
// palimPCPeripherals at 40h-43h, wired as on the PC AT. The GC101 data sheet
// names an MF8254 timer/counter clocked from the 14.318 MHz input through its
// MF8284 clock generator, with SPKR the output of channel 2 (GC101 p.2,
// p.10). Around the counter this module has the three CLK inputs, the GATE
// inputs and the bus handshake of the device fabric. No timescale.
// - CLK0-2: one common timer clock, `tick`, one clk wide per period
//   (1.19318 MHz, made by the board top from its system clock).
// - GATE0 and GATE1 are high; GATE2 is port 61h bit 0 (gate2).
// - OUT0 is IRQ0; OUT1 requests refresh and OUT2 drives the speaker gate and
//   port 61h bit 5 (palim_ht101a_misc).
// Not modelled: the CLK edges themselves (a tick is one whole CLK pulse) and
// the access timing of the 8254 bus (an access is answered one clock later).
module palim_ht101a_pit #(
 // 1: palim_pit8254 with COMPACT=1: OUT and done come some clocks later.
 parameter integer COMPACT=0
)(
 input wire clk,reset,tick,gate2,
 // Device fabric: one byte access to 40h-43h per access pulse, answered by
 // done one clock later. idle: a new access can be taken.
 input wire access,writing,input wire [1:0] address,input wire [7:0] wdata,
 output wire idle,output wire done,output wire [7:0] rdata,output wire [1:0] error,
 output wire [2:0] out
);
 wire ready,chip_error;
 /* verilator lint_off UNUSEDSIGNAL */
 wire [31:0] operations;wire [47:0] count_probe;wire [23:0] status_probe;
 /* verilator lint_on UNUSEDSIGNAL */
 palim_pit8254 #(.COMPACT(COMPACT)) pit(.clk(clk),.reset(reset),.valid(access),.ready(ready),.write(writing),
  .address(address),.wdata(wdata),.rsp_valid(done),.rsp_ready(1'b1),.rdata(rdata),.error(chip_error),
  .clk_tick({3{tick}}),.gate({gate2,2'b11}),.out(out),
  .operations(operations),.count_probe(count_probe),.status_probe(status_probe));
 // A refused read (43h, which floats) is error 1, like an unmapped port; a
 // refused write (read-back with D0 set, a count the data sheet does not
 // allow) is error 2. The chip carries the access out in both cases.
 reg writing_q;
 always @(posedge clk)if(reset)writing_q<=0;else if(access&&ready)writing_q<=writing;
 assign error=!chip_error?2'd0:writing_q?2'd2:2'd1;
 assign idle=ready&&!reset;
endmodule
