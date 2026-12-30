// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// The system I/O decode, port 61h, the NMI sources, the refresh request and
// RESETCPU of the Headland HT101A (G2 GC101) peripheral controller. The
// GC101/GC102 data sheet (February 1988) gives the pins: SPKR, timer 2's output (p.10); /IOCHCK, an I/O
// channel error that interrupts the CPU through NMI when enabled (p.6);
// /MDPCKN, a memory parity failure (p.7); NMI, active high (p.8). The
// register follows the PC/AT it is compatible with (IBM 6280070, sheets 3,
// 10 and 17, pp.1-78, 1-85 and 1-92):
//
// Port 61h write, bits 3-0 kept, 0 after reset:
//   0  timer 2 gate          1  speaker data (SPKR = bit 1 AND timer 2 out)
//   2  1 disables the memory parity check and clears its latch
//   3  1 disables the I/O channel check and clears its latch
// Port 61h read:
//   7  memory parity check latched    6  I/O channel check
//   5  timer 2 output                 4  refresh detect toggle
//   3-0 as written
//
// Parity check: a parity failure reported for a memory read (parity_error,
// one clock per failing read) sets the latch while bit 2 is 0; the latch
// stays set until bit 2 is set to 1.
// I/O channel check: while bit 3 is 0 an active iochck sets the latch,
// which stays set until bit 3 is set to 1. While bit 3 is 1 the latch is
// clear, but an active iochck still reads as 1 on bit 6 and does not reach
// NMI.
// NMI = NMI mask clear AND (parity latch OR I/O channel check latch).
//
// The NMI mask is palim_ht101a_nmi_mask. Refresh request: set on each rising
// edge of timer 1's output, cleared by the acknowledge (the set wins in the
// same clock).
//
// RESETCPU (p.9) resets the 80286 during power-up, keyboard reset and a
// shutdown. Power-up is the system reset (/POWERGOOD, p.8). Keyboard reset is
// RC (p.8), the 8042's P21, active low (rc here is RC asserted); RESETCPU
// stays active while RC is asserted. The shutdown cycle is decoded from A1,
// M/IO, S0 and S1 (p.5): the 80286 halt/shutdown status (M/IO high, /S1 and
// /S0 low) with A1 low; with A1 high it is HLT, which does not reset.
// halt_status is that status on the bus, a1 its A1. The data sheet gives no
// length for RESETCPU after a shutdown.
// resetcpu_request: one clock when RC becomes asserted or a shutdown status
// begins; resetcpu_hold: RC asserted; resetcpu: the pin.
//
// System I/O decode. The GC101 is "PC/AT compatible" (p.1) and holds the
// peripheral select circuit (p.4) for its megacells and for the chips it
// selects: the 8042 (/CS8042, p.5), the real-time clock (RTCAS, /RTCRD,
// /RTCWR, p.9) and the 80287 (/NPCS, p.8). The data sheet gives no port
// table; the ports are those of the PC/AT system board (IBM 6280070, I/O
// address map p.1-37 and pp.1-38, 1-39), register addresses only, all 16
// address bits compared (XA1-16, p.10):
//   cs_dma         00h-0Fh, 80h-8Fh (74LS612 page registers), C0h-DEh even
//   cs_pic         20h, 21h, A0h, A1h
//   cs_pit         40h-43h
//   cs_8042        60h, 64h              (/CS8042)
//   cs_port61      61h
//   cs_rtc         70h, 71h              (RTCAS, /RTCRD, /RTCWR)
//   cs_npx_control F0h (clear busy), F1h (reset) of the 80287
//   cs_npx         F8h-FFh               (/NPCS)
module palim_ht101a_misc(input wire clk,reset,
 input wire nmi_mask_write,nmi_mask_wdata,
 output wire nmi_mask,
 input wire port61_write,input wire [3:0] port61_wdata,output wire [7:0] port61_rdata,
 input wire timer1_out,timer2_out,refdet,refresh_ack,
 input wire parity_error,iochck,
 input wire rc,halt_status,a1,
 input wire [15:0] port,
 output wire cs_dma,cs_pic,cs_pit,cs_8042,cs_port61,cs_rtc,cs_npx_control,cs_npx,
 output wire timer2_gate,pc_speaker,nmi,output reg refresh_pending=0,
 output wire resetcpu,resetcpu_request,resetcpu_hold);
 reg [3:0] port61=0;
 assign cs_dma=port[15:4]==12'h000||port[15:4]==12'h008||(port[15:5]==11'h006&&!port[0]);
 assign cs_pic=port==16'h0020||port==16'h0021||port==16'h00a0||port==16'h00a1;
 assign cs_pit=port[15:2]==14'h0010;
 assign cs_8042=port==16'h0060||port==16'h0064;
 assign cs_port61=port==16'h0061;
 assign cs_rtc=port==16'h0070||port==16'h0071;
 assign cs_npx_control=port==16'h00f0||port==16'h00f1;
 assign cs_npx=port[15:3]==13'h001f;
 reg old_out1=0;
 reg parity_latch,iochck_latch;
 reg previous_rc,previous_shutdown;
 wire shutdown=halt_status&&!a1;
 assign resetcpu_request=(rc&&!previous_rc)||(shutdown&&!previous_shutdown);
 assign resetcpu_hold=rc;
 assign resetcpu=reset||rc||shutdown;
 palim_ht101a_nmi_mask nmi_latch(.clk(clk),.reset(reset),.write(nmi_mask_write),.wdata(nmi_mask_wdata),.mask(nmi_mask));
 wire parity_enabled=!port61[2],iochck_enabled=!port61[3];
 assign timer2_gate=port61[0];
 assign pc_speaker=port61[1]&&timer2_out;
 assign port61_rdata={parity_latch,iochck_latch||(iochck&&!iochck_enabled),timer2_out,refdet,port61};
 assign nmi=!nmi_mask&&(parity_latch||iochck_latch);
 always @(posedge clk)
  if(reset)begin
   port61<=4'h0;parity_latch<=1'b0;iochck_latch<=1'b0;old_out1<=1'b0;refresh_pending<=1'b0;
   previous_rc<=1'b0;previous_shutdown<=1'b0;
  end else begin
   if(port61_write)port61<=port61_wdata;
   if(!parity_enabled)parity_latch<=1'b0;
   else if(parity_error)parity_latch<=1'b1;
   if(!iochck_enabled)iochck_latch<=1'b0;
   else if(iochck)iochck_latch<=1'b1;
   previous_rc<=rc;previous_shutdown<=shutdown;
   old_out1<=timer1_out;
   if(refresh_ack)refresh_pending<=1'b0;
   if(timer1_out&&!old_out1)refresh_pending<=1'b1;
  end
endmodule
