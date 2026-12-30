// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// NMI mask of the Headland HT101A (G2 GC101) peripheral controller.
//
// The GC101 drives the 80286 NMI input, active high (GC101/GC102 data sheet,
// February 1988, page 8, pin NMI 129/147), and strobes the real-time clock
// (RTCAS, /RTCRD, /RTCWR, page 9). As in the PC/AT it is compatible with,
// bit 7 of a write to port 70h sets the mask: 1 masks the NMI, 0 enables it,
// and the NMI is masked at power-on (IBM 6280070, pages 1-38 and 1-39). The
// mask is a D flip-flop that takes data bit 7 at the end of the write and is
// preset by the system reset (IBM 6280070, sheet 3, page 1-78). It cannot be
// read back; the same byte goes to the RTC as its address.
//
// write: one clock per accepted byte write to the NMI mask port.
// reset: the system reset; a CPU-only reset does not preset the mask.
module palim_ht101a_nmi_mask(input wire clk,reset,write,wdata,output reg mask=1);
 always @(posedge clk)
  if(reset)mask<=1'b1;
  else if(write)mask<=wdata;
endmodule
