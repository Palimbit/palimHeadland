// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). Hierarchy wrapper of the HT101A functions.
`timescale 1ns/1ps
// The peripheral functions of the Headland HT101A (G2 GC101) system
// controller, gathered under one instance:
// - pic: the two 8259A (palim_ht101a_pic: 2x palim_pic8259_core of
//   palimPCPeripherals);
// - pit: the 8254 (palim_ht101a_pit: palim_pit8254 of palimPCPeripherals);
// - dma: the two 8237A and the 74LS612 page registers (palim_ht101a_dma:
//   palim_at_dma of palimPCPeripherals);
// - misc: port 61h, the timer 2 and speaker gates, the refresh request, the
//   NMI mask and the NMI output from the parity and I/O channel checks
//   (palim_ht101a_misc), RESETCPU from RC and the shutdown status, and the
//   chip selects of the system I/O ports 000h-0FFh decoded from port.
// Timer 2's gate comes from port 61h inside the wrapper. The memory decode
// is palim_ht101a_rsel_decode. Not in this module: the arbiter and the
// 16->8 bit split, also HT101A functions, the moment the board applies
// RESETCPU to its CPU, and the decode of the ports of the board's other
// chips, which the board does.
// COMPACT=1 takes the variants with fewer registers of the 8259A pair, the 8254
// and the 8237A pair: they answer some clocks later (see each module).
module palim_ht101a #(parameter PIC_OPTIONAL_ICW4=0,GUEST_SAFE=0,COMPACT=0)(input wire clk,reset,pit_tick,
 // Byte register access, already decoded per function by the board.
 input wire pic_access,pit_access,dma_access,writing,input wire [15:0] port,input wire [7:0] wdata,
 // The 8259A pair, the 8254 and the 8237A pair answer an access later: done
 // with its byte and error; idle: it can take an access.
 output wire pit_idle,pit_done,output wire [7:0] pit_rdata,output wire [1:0] pit_error,
 output wire pic_idle,pic_done,output wire [7:0] pic_rdata,output wire [1:0] pic_error,
 output wire dma_idle,dma_done,output wire [7:0] dma_rdata,output wire [1:0] dma_error,
 // Interrupts.
 input wire [15:0] irq,output wire intr,input wire inta_strobe,inta_phase,output wire inta_ready,output wire [7:0] vector,
 // Timer outputs, port 61h, NMI mask and sources, NMI, refresh.
 output wire [2:0] pit_out,
 input wire nmi_mask_write,nmi_mask_wdata,output wire nmi_mask,
 input wire parity_error,iochck,output wire nmi,
 // RESETCPU: RC asserted, the 80286 halt/shutdown bus status and its A1.
 input wire rc,halt_status,a1,output wire resetcpu,resetcpu_request,resetcpu_hold,
 // System I/O chip selects decoded from port.
 output wire cs_dma,cs_pic,cs_pit,cs_8042,cs_port61,cs_rtc,cs_npx_control,cs_npx,
 input wire port61_write,input wire [3:0] port61_wdata,output wire [7:0] port61_rdata,
 input wire refdet,refresh_ack,output wire pc_speaker,refresh_pending,
 // DMA: DRQ0-7, the hold request and its grant, the DACK cycle of a
 // transfer on the device side and its end, the memory side.
 input wire [7:0] dreq,output wire dma_pending,input wire dma_grant,
 output wire cycle_valid,output wire [2:0] cycle_channel,output wire [1:0] cycle_type,output wire [15:0] cycle_wdata,
 input wire cycle_done,input wire [15:0] cycle_rdata,
 output wire end_valid,output wire [2:0] end_channel,output wire end_tc,output wire [2:0] end_error,
 output wire mem_valid,input wire mem_ready,output wire mem_word,mem_write,output wire [31:0] mem_address,output wire [15:0] mem_wdata,
 input wire mem_rsp_valid,output wire mem_rsp_ready,input wire [15:0] mem_rdata,input wire [2:0] mem_error,
 output wire dma1_enabled,dma1_to_memory);
 wire timer2_gate;
 palim_ht101a_pic #(.OPTIONAL_ICW4(PIC_OPTIONAL_ICW4),.GUEST_SAFE(GUEST_SAFE),.COMPACT(COMPACT)) pic(.clk(clk),.reset(reset),.access(pic_access),.writing(writing),
  .port(port),.wdata(wdata),.idle(pic_idle),.done(pic_done),.rdata(pic_rdata),.error(pic_error),.irq(irq),.intr(intr),
  .inta_strobe(inta_strobe),.inta_phase(inta_phase),.inta_ready(inta_ready),.vector(vector));
 palim_ht101a_pit #(.COMPACT(COMPACT)) pit(.clk(clk),.reset(reset),.tick(pit_tick),.gate2(timer2_gate),.access(pit_access),.writing(writing),
  .address(port[1:0]),.wdata(wdata),.idle(pit_idle),.done(pit_done),.rdata(pit_rdata),.error(pit_error),.out(pit_out));
 palim_ht101a_misc misc(.clk(clk),.reset(reset),
  .nmi_mask_write(nmi_mask_write),.nmi_mask_wdata(nmi_mask_wdata),.nmi_mask(nmi_mask),
  .port61_write(port61_write),.port61_wdata(port61_wdata),.port61_rdata(port61_rdata),
  .timer1_out(pit_out[1]),.timer2_out(pit_out[2]),.refdet(refdet),.refresh_ack(refresh_ack),.parity_error(parity_error),.iochck(iochck),
  .rc(rc),.halt_status(halt_status),.a1(a1),.resetcpu(resetcpu),.resetcpu_request(resetcpu_request),.resetcpu_hold(resetcpu_hold),
  .port(port),.cs_dma(cs_dma),.cs_pic(cs_pic),.cs_pit(cs_pit),.cs_8042(cs_8042),.cs_port61(cs_port61),.cs_rtc(cs_rtc),
  .cs_npx_control(cs_npx_control),.cs_npx(cs_npx),
  .timer2_gate(timer2_gate),.pc_speaker(pc_speaker),.nmi(nmi),.refresh_pending(refresh_pending));
 palim_ht101a_dma #(.GUEST_SAFE(GUEST_SAFE),.COMPACT(COMPACT)) dma(.clk(clk),.reset(reset),.access(dma_access),.writing(writing),
  .port(port),.wdata(wdata),.idle(dma_idle),.done(dma_done),.rdata(dma_rdata),.error(dma_error),
  .dreq(dreq),.hrq(dma_pending),.hlda(dma_grant),
  .cycle_valid(cycle_valid),.cycle_channel(cycle_channel),.cycle_type(cycle_type),.cycle_wdata(cycle_wdata),
  .cycle_done(cycle_done),.cycle_rdata(cycle_rdata),
  .end_valid(end_valid),.end_channel(end_channel),.end_tc(end_tc),.end_error(end_error),
  .mem_valid(mem_valid),.mem_ready(mem_ready),.mem_word(mem_word),.mem_write(mem_write),
  .mem_address(mem_address),.mem_wdata(mem_wdata),.mem_rsp_valid(mem_rsp_valid),.mem_rsp_ready(mem_rsp_ready),.mem_rdata(mem_rdata),.mem_error(mem_error),
  .dma1_enabled(dma1_enabled),.dma1_to_memory(dma1_to_memory));
endmodule
