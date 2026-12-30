// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// Processor and I/O clock speed of the Headland HT101A (G2 GC101) peripheral
// controller: the HISPEED and IOHALFSP inputs (GC101/GC102 data sheet,
// February 1988, pages 6, 7 and 21, and its application note "GC101/102
// Configuration Options").
//
// - HISPEED (pin 123/140, pull-up): high, the processor clock is half of
//   CLK2 (the oscillator); low, a quarter of it, so the CPU runs at half
//   speed (page 6). The controller synchronises the change-over, so that the
//   running program is not affected (application note).
// - IOHALFSP (pin 124/142, pull-up): with HISPEED high, SYSCLK runs at half
//   the CPU clock while an I/O instruction is executed and at full speed
//   otherwise; with HISPEED low, or IOHALFSP low, I/O runs at the CPU clock
//   (page 7, application note).
//
// Clocks are enables of one clock domain. ce_in is the processor clock at
// HISPEED high, one enable per processor clock; ce_out is the processor
// clock as the controller makes it: every enable, or every second one when
// the clock is halved. A halved clock takes every second ce_in counted from
// the change-over, so a change of HISPEED, IOHALFSP or io_cycle never gives
// two enables closer than at full speed.
//
// io_cycle: a CPU I/O bus cycle is in progress.
module palim_ht101a_speed(
 input wire clk,reset,ce_in,hispeed,iohalfsp,io_cycle,
 output wire ce_out
);
 wire half=!hispeed||(iohalfsp&&io_cycle);
 // Phase of the halved clock: set by an enable that is passed on, cleared by
 // the next one, which is held back.
 reg taken=0;
 assign ce_out=ce_in&&(!half||!taken);
 always @(posedge clk)
  if(reset)taken<=1'b0;
  else if(ce_in)taken<=half&&!taken;
endmodule
