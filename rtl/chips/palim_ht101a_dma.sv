// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit)
// The DMA function of the Headland HT101A (G2 GC101): two 8237A and the
// 74LS612 page registers wired as the PC AT pair (palim_at_dma of
// palimPCPeripherals), and the bus side of a DMA cycle. GC101 p.2: "Two
// MF8237s support Direct Memory Access, transferring 8-bit and 16-bit data";
// p.4: two 8237 with their address latches and the 74612 memory mapping
// logic; p.5-6: DRQ0-3 and DRQ5-7 (8-bit and 16-bit transfers), DACK0-3 and
// DACK5-7 active low, CPUHRQ for DMA and refresh, CPUHLDA; p.10: T/C. No
// timescale.
// - I/O: one byte access per access pulse to the ports the board decodes for
//   the pair (00h-0Fh, 80h-8Fh, the even ports C0h-DEh), answered by done.
// - The DMA clock is clk divided by CLOCK_DIVIDER.
// - hrq is CPUHRQ for DMA, hlda the grant of the bus arbiter.
// - A transfer is one bus cycle with the DACK of its channel: a write
//   transfer (type 01) moves the device's data to memory, a read (10) memory
//   to the device, a verify (00) acknowledges the device without data or
//   memory (8237A data sheet p.6). The device side is the cycle port: the
//   cycle of the DACK'd channel and its type, answered by cycle_done (with
//   the device's data for a write transfer); the memory side is the mem
//   port. Channels 0-3 move bytes (data in bits 7-0), 5-7 words.
// - The end of each cycle, with T/C, goes to every device as end_valid.
// - dma1_enabled and dma1_to_memory are not chip pins: they describe channel
//   1 for a device that follows its state: unmasked, both controllers
//   enabled, channel 4 in cascade, and its mode a write or read transfer.
//   The mode bytes are taken from the CPU's writes.
// Memory-to-memory transfers are not supported.
module palim_ht101a_dma #(
 // 8: a 6 MHz DMA clock from a 48 MHz clk.
 parameter integer CLOCK_DIVIDER=8,
 // Production profile: a register access the chip answers with an error
 // (a read of a write-only register, a software request outside block mode)
 // is not reported on the bus.
 parameter integer GUEST_SAFE=0,
 // 1: palim_at_dma with COMPACT=1.
 parameter integer COMPACT=0
)(
 input wire clk,reset,
 input wire access,writing,input wire [15:0] port,input wire [7:0] wdata,
 output wire idle,output reg done,output reg [7:0] rdata,output reg [1:0] error,
 input wire [7:0] dreq,
 output wire hrq,input wire hlda,
 output wire cycle_valid,output wire [2:0] cycle_channel,output wire [1:0] cycle_type,output wire [15:0] cycle_wdata,
 input wire cycle_done,input wire [15:0] cycle_rdata,
 output reg end_valid,output reg [2:0] end_channel,output reg end_tc,output reg [2:0] end_error,
 output wire mem_valid,input wire mem_ready,output wire mem_word,mem_write,output wire [31:0] mem_address,output wire [15:0] mem_wdata,
 input wire mem_rsp_valid,output wire mem_rsp_ready,input wire [15:0] mem_rdata,input wire [2:0] mem_error,
 output wire dma1_enabled,dma1_to_memory
);
 // ---- DMA clock.
 reg [7:0] divider;
 wire tick=divider==0;
 always @(posedge clk)begin
  if(reset||divider==8'(CLOCK_DIVIDER-1))divider<=0;else divider<=divider+1'b1;
 end
 // ---- Register access.
 localparam [1:0] IO_IDLE=0,IO_ISSUE=1,IO_WAIT=2;
 reg [1:0] io_state;reg io_write;reg [9:0] io_address;reg [7:0] io_wdata;
 wire io_ready,io_rsp_valid,io_error;wire [7:0] io_rdata;
 assign idle=io_state==IO_IDLE&&!reset;
 always @(posedge clk)begin
  done<=0;
  if(reset)begin io_state<=IO_IDLE;io_write<=0;io_address<=0;io_wdata<=0;rdata<=0;error<=0;end
  else case(io_state)
   IO_IDLE:if(access)begin io_write<=writing;io_address<=port[9:0];io_wdata<=wdata;io_state<=IO_ISSUE;end
   IO_ISSUE:if(io_ready)io_state<=IO_WAIT;
   IO_WAIT:if(io_rsp_valid)begin
     done<=1;rdata<=io_rdata;
     error<=io_error&&GUEST_SAFE==0 ? (io_write ? 2'd2:2'd1):2'd0;
     io_state<=IO_IDLE;
    end
   default:io_state<=IO_IDLE;
  endcase
 end
 // ---- The pair.
 wire transfer_valid,transfer_ready,transfer_word,transfer_rsp_valid,transfer_rsp_ready,transfer_error,tc_pulse;
 wire [23:0] transfer_address;wire [2:0] transfer_channel;wire [1:0] transfer_type;
 wire [7:0] mask_probe;wire [15:0] command_probe;
 /* verilator lint_off UNUSEDSIGNAL */
 wire busy,fault;wire [7:0] dack_n,refresh_page;wire [31:0] transfers,io_operations;wire [127:0] address_probe,count_probe,page_probe;
 /* verilator lint_on UNUSEDSIGNAL */
 palim_at_dma #(.COMPACT(COMPACT)) pair(.clk(clk),.reset(reset),.abort(1'b0),.tick(tick),
  .io_valid(io_state==IO_ISSUE),.io_ready(io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
  .io_rsp_valid(io_rsp_valid),.io_rsp_ready(1'b1),.io_rdata(io_rdata),.io_error(io_error),
  .dreq(dreq),.eop_n(1'b1),.hrq(hrq),.grant(hlda),
  .transfer_valid(transfer_valid),.transfer_ready(transfer_ready),.transfer_address(transfer_address),.transfer_word(transfer_word),
  .transfer_channel(transfer_channel),.transfer_type(transfer_type),
  .transfer_rsp_valid(transfer_rsp_valid),.transfer_rsp_ready(transfer_rsp_ready),.transfer_error(transfer_error),
  .busy(busy),.dack_n(dack_n),.tc_pulse(tc_pulse),.fault(fault),.transfers(transfers),.io_operations(io_operations),
  .refresh_page(refresh_page),.address_probe(address_probe),.count_probe(count_probe),.page_probe(page_probe),
  .mask_probe(mask_probe),.command_probe(command_probe));
 // ---- One transfer: the device side before memory for write and verify
 // transfers, after it for read transfers; then the end of the cycle with
 // the T/C pulse of the same transfer.
 localparam [2:0] T_IDLE=0,T_DEVICE_IN=1,T_MEMORY=2,T_MEMORY_RSP=3,T_DEVICE_OUT=4,T_RESPOND=5,T_END=6;
 reg [2:0] state;reg [2:0] channel;reg [1:0] kind;reg word;reg [23:0] address;reg [15:0] data;reg [2:0] memory_error;
 assign transfer_ready=state==T_IDLE&&!reset;
 assign cycle_valid=state==T_DEVICE_IN||state==T_DEVICE_OUT;
 assign cycle_channel=channel;assign cycle_type=kind;assign cycle_wdata=data;
 assign mem_valid=state==T_MEMORY;
 assign mem_word=word;assign mem_write=kind==2'b01;assign mem_address={8'b0,address};assign mem_wdata=data;
 assign mem_rsp_ready=state==T_MEMORY_RSP;
 assign transfer_rsp_valid=state==T_RESPOND;
 assign transfer_error=memory_error!=0;
 always @(posedge clk)begin
  end_valid<=0;
  if(reset)begin
   state<=T_IDLE;channel<=0;kind<=0;word<=0;address<=0;data<=0;memory_error<=0;end_channel<=0;end_tc<=0;end_error<=0;
  end else case(state)
   T_IDLE:if(transfer_valid)begin
     channel<=transfer_channel;kind<=transfer_type;word<=transfer_word;address<=transfer_address;memory_error<=0;
     state<=transfer_type==2'b10 ? T_MEMORY:T_DEVICE_IN;
    end
   T_DEVICE_IN:if(cycle_done)begin
     data<=word?cycle_rdata:{8'h00,cycle_rdata[7:0]};
     state<=kind==2'b01 ? T_MEMORY:T_RESPOND;
    end
   T_MEMORY:if(mem_ready)state<=T_MEMORY_RSP;
   T_MEMORY_RSP:if(mem_rsp_valid)begin
     memory_error<=mem_error;
     if(kind==2'b10)data<=word?mem_rdata:{8'h00,mem_rdata[7:0]};
     state<=kind==2'b10&&mem_error==0 ? T_DEVICE_OUT:T_RESPOND;
    end
   T_DEVICE_OUT:if(cycle_done)state<=T_RESPOND;
   T_RESPOND:if(transfer_rsp_ready)state<=T_END;
   T_END:begin end_valid<=1;end_channel<=channel;end_tc<=tc_pulse;end_error<=memory_error;state<=T_IDLE;end
   default:state<=T_IDLE;
  endcase
 end
 // ---- Channel 1 state.
 reg [7:0] mode1,mode4;
 always @(posedge clk)begin
  if(reset)begin mode1<=0;mode4<=0;end
  else if(io_state==IO_ISSUE&&io_ready&&io_write)begin
   if(io_address==10'h00b&&io_wdata[1:0]==2'd1)mode1<=io_wdata;
   if(io_address==10'h0d6&&io_wdata[1:0]==2'd0)mode4<=io_wdata;
  end
 end
 assign dma1_enabled=!reset&&!mask_probe[1]&&!mask_probe[4]&&!command_probe[2]&&!command_probe[10]&&mode4[7:6]==2'd3&&
  (mode1[3:2]==2'd1||mode1[3:2]==2'd2);
 assign dma1_to_memory=mode1[3:2]==2'd1;
 /* verilator lint_off UNUSEDSIGNAL */
 wire unused=&{1'b0,port[15:10],mask_probe,command_probe,mode1,mode4};
 /* verilator lint_on UNUSEDSIGNAL */
endmodule
