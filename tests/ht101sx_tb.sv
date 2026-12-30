// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
// palim_ht101sx against the Headland documents (HT21 rev.2 4-90, HT18 rev.2
// 9/91) and against what BIOS PCS386SX REL-1.14 does with it.
//
// The bench is the board around the chip: a 48 MHz clk, a processor clock of
// one clk in three (16 MHz), the 8254 clock of one clk in forty, a CPU that
// answers hold with hlda a few clocks later, a DMA device on every channel
// and a memory for the DMA transfers. It checks, in order:
//  - the port decode (HT18 p.23, HT21 p.9) and the keyboard controller
//    select, and the reset state of port 61h;
//  - the wait states of the cycle timing table (HT21 p.7, pp.42, 47, 48);
//  - the 8259A pair as the BIOS sets it up (11h 08h 04h 01h, 11h 70h 02h
//    01h): IRQ0 from timer 0, IRQ8 through the slave, the two acknowledge
//    cycles and their vectors;
//  - port 61h: timer 2 gate and output, speaker data, the parity and I/O
//    channel check flags and their disable bits (HT21 p.10), the NMI mask on
//    writes to 70h (HT18 p.28);
//  - the coprocessor busy latch, IRQ13, PEREQ, 0F0h and 0F1h (HT18 p.61);
//  - CPU reset requests on RC and on a shutdown cycle, the speed select;
//  - DMA: channel 2 write and read transfers in single mode, channel 5 word
//    transfers, the page registers, DMACLK = processor clock / 2;
//  - refresh: timer 1 as the BIOS programs it (54h, 12h), hold before each
//    refresh cycle, its length, the row counter and port 61h bit 4.
`timescale 1ns/1ps
module ht101sx_tb;
 reg clk=0,reset=1;
 always #10.4167 clk=!clk;
 reg [1:0] pdiv=0;reg [5:0] tdiv=0;
 wire proc_tick=pdiv==2;wire pit_tick=tdiv==39;
 always @(posedge clk)begin pdiv<=pdiv==2 ? 2'd0 : pdiv+2'd1;tdiv<=tdiv==39 ? 6'd0 : tdiv+6'd1;end

 reg [15:0] io_port=0;reg io_write=0,io_access=0,io_snoop=0;reg [7:0] io_wdata=0;
 wire io_selected,io_idle,io_done,cs_8042;wire [7:0] io_rdata;
 reg bus_io=0,bus_inta=0,bus_rom=0,bus_word=0,bus_cs16=0;wire [3:0] bus_wait_states;
 reg [15:0] irq=0;wire intr;reg inta_strobe=0,inta_phase=0;wire inta_ready;wire [7:0] inta_vector;
 reg parity_error=0,iochck=0;wire nmi,nmi_mask;
 reg hispeed=1,rc=0,shutdown=0;wire proc_slow,resetcpu_request;
 reg npx_busy_n=1,npx_error_n=1,npx_pereq=0;wire cpu_busy_n,cpu_pereq,npx_reset;
 wire [2:0] pit_out;wire spkr;
 wire hold,refresh_start,refresh_active;reg hlda=0;wire [8:0] refresh_address;
 reg [7:0] dreq=0;wire [7:0] dack_n;
 wire cycle_valid;wire [2:0] cycle_channel;wire [1:0] cycle_type;wire [15:0] cycle_wdata;
 reg cycle_done=0;reg [15:0] cycle_rdata=0;
 wire end_valid,end_tc;wire [2:0] end_channel;
 wire mem_valid,mem_word,mem_write;wire [23:0] mem_address;wire [15:0] mem_wdata;
 reg mem_done=0;reg [15:0] mem_rdata=0;
 palim_ht101sx dut(.clk(clk),.reset(reset),.proc_tick(proc_tick),.pit_tick(pit_tick),
  .io_port(io_port),.io_write(io_write),.io_selected(io_selected),.io_access(io_access),.io_wdata(io_wdata),
  .io_idle(io_idle),.io_done(io_done),.io_rdata(io_rdata),.io_snoop(io_snoop),.cs_8042(cs_8042),
  .bus_io(bus_io),.bus_inta(bus_inta),.bus_rom(bus_rom),.bus_word(bus_word),.bus_cs16(bus_cs16),
  .bus_wait_states(bus_wait_states),.irq(irq),.intr(intr),.inta_strobe(inta_strobe),.inta_phase(inta_phase),
  .inta_ready(inta_ready),.inta_vector(inta_vector),.parity_error(parity_error),.iochck(iochck),.nmi(nmi),
  .nmi_mask(nmi_mask),.hispeed(hispeed),.proc_slow(proc_slow),.rc(rc),.shutdown(shutdown),
  .resetcpu_request(resetcpu_request),.npx_busy_n(npx_busy_n),.npx_error_n(npx_error_n),.npx_pereq(npx_pereq),
  .cpu_busy_n(cpu_busy_n),.cpu_pereq(cpu_pereq),.npx_reset(npx_reset),.pit_out(pit_out),.spkr(spkr),
  .hold(hold),.hlda(hlda),.refresh_start(refresh_start),.refresh_active(refresh_active),
  .refresh_address(refresh_address),.dreq(dreq),.dack_n(dack_n),.cycle_valid(cycle_valid),
  .cycle_channel(cycle_channel),.cycle_type(cycle_type),.cycle_wdata(cycle_wdata),.cycle_done(cycle_done),
  .cycle_rdata(cycle_rdata),.end_valid(end_valid),.end_channel(end_channel),.end_tc(end_tc),
  .mem_valid(mem_valid),.mem_word(mem_word),.mem_write(mem_write),.mem_address(mem_address),
  .mem_wdata(mem_wdata),.mem_done(mem_done),.mem_rdata(mem_rdata));

 integer pass=0,fail=0;
 task automatic check(input ok,input [8*56-1:0] what);
  begin if(ok)pass++;else begin fail++;$display("check fails: %0s",what);end end
 endtask

 // ---- The CPU: hlda follows hold four processor clocks later; no I/O
 // cycle starts while the bus is held.
 reg [3:0] hold_age=0;
 always @(posedge clk)if(proc_tick)begin
  if(hold!=hlda)begin hold_age<=hold_age+4'd1;if(hold_age==3)begin hlda<=hold;hold_age<=0;end end
  else hold_age<=0;
 end
 integer refreshes=0,refresh_clocks=0,bad_refresh=0,run_clocks=0,hold_without_need=0;
 reg [8:0] first_row;reg row_seen=0;
 always @(posedge clk)if(!reset)begin
  if(refresh_start)begin
   refreshes++;if(!hlda||!hold)bad_refresh++;
   if(!row_seen)begin first_row=refresh_address;row_seen=1;end
  end
  if(refresh_active)begin run_clocks++;if(!hlda)bad_refresh++;end
  if((cycle_valid||mem_valid)&&(!(hlda&&hold)||refresh_active))bad_refresh++;
  if(refresh_active&&dack_n!=8'hff)bad_refresh++;
 end

 // ---- DMA devices and memory.
 reg [15:0] dmem[0:65535];
 reg [7:0] device_data[0:7];
 reg [15:0] device_out[0:63];integer outs=0,ends=0,tcs=0;
 integer last_end=0,min_gap=1000000,now=0;
 always @(posedge clk)now++;
 always @(posedge clk)begin
  cycle_done<=0;mem_done<=0;
  if(cycle_valid&&!cycle_done)begin
   cycle_done<=1;
   cycle_rdata<={device_data[cycle_channel]^8'h5a,device_data[cycle_channel]};
   if(cycle_type==2'b01)device_data[cycle_channel]<=device_data[cycle_channel]+8'd1;
   if(cycle_type==2'b10)begin device_out[outs]<=cycle_wdata;outs++;end
  end
  if(mem_valid&&!mem_done)begin
   mem_done<=1;
   if(mem_write)dmem[mem_address[16:1]]<=mem_word ? mem_wdata :
    mem_address[0] ? {mem_wdata[7:0],dmem[mem_address[16:1]][7:0]} : {dmem[mem_address[16:1]][15:8],mem_wdata[7:0]};
   else mem_rdata<=mem_word ? dmem[mem_address[16:1]] : {8'h00,mem_address[0] ? dmem[mem_address[16:1]][15:8] : dmem[mem_address[16:1]][7:0]};
  end
  if(end_valid)begin
   ends++;if(end_tc)tcs++;
   if(last_end!=0&&now-last_end<min_gap)min_gap=now-last_end;
   last_end=now;
  end
 end
 reg [23:0] last_mem_address;reg last_mem_word;
 always @(posedge clk)if(mem_valid)begin last_mem_address<=mem_address;last_mem_word<=mem_word;end

 // ---- I/O cycles of the CPU.
 reg [7:0] rd;reg sel;
 task automatic io(input [15:0] port,input w,input [7:0] d);
  integer t;
  begin
   @(negedge clk);
   while(hold||hlda)@(negedge clk);
   io_port=port;io_write=w;io_wdata=d;#1;sel=io_selected;
   io_snoop=w;
   if(sel)io_access=1;
   @(negedge clk);io_access=0;io_snoop=0;rd=8'hff;
   if(sel)begin
    t=0;while(!io_done&&t<2000)begin @(posedge clk);#1;t++;end
    rd=io_rdata;
   end
  end
 endtask
 task automatic outb(input [15:0] port,input [7:0] d);io(port,1,d);endtask
 task automatic inb(input [15:0] port);io(port,0,0);endtask
 task automatic expect_sel(input [15:0] port,input w,input s,input [8*56-1:0] what);
  begin @(negedge clk);io_port=port;io_write=w;#1;check(io_selected==s,what);end
 endtask
 task automatic acknowledge(output [7:0] v);
  integer t;
  begin
   @(negedge clk);while(hold||hlda)@(negedge clk);
   inta_phase=0;inta_strobe=1;
   t=0;@(posedge clk);#1;while(!inta_ready&&t<500)begin @(posedge clk);#1;t++;end
   @(negedge clk);inta_strobe=0;
   repeat(3)@(negedge clk);
   inta_phase=1;inta_strobe=1;
   t=0;@(posedge clk);#1;while(!inta_ready&&t<500)begin @(posedge clk);#1;t++;end
   v=inta_vector;
   @(negedge clk);inta_strobe=0;
  end
 endtask
 task automatic wait_clocks(input integer n);repeat(n)@(posedge clk);endtask

 integer i,j,pulses;reg [7:0] v;reg [15:0] w;reg toggled;reg [3:0] seen;
 initial begin
  for(i=0;i<65536;i++)dmem[i]=i[15:0]^16'ha5c3;
  for(i=0;i<8;i++)device_data[i]=8'h10*i;
  wait_clocks(8);@(negedge clk);reset=0;wait_clocks(4);

  // ---- Decode.
  expect_sel(16'h0000,0,1,"DMA1 00h");expect_sel(16'h001a,1,1,"DMA1 alias 1Ah");
  expect_sel(16'h0020,0,1,"PIC 20h");expect_sel(16'h003f,1,1,"PIC alias 3Fh");
  expect_sel(16'h0040,0,1,"PIT 40h");expect_sel(16'h0053,1,1,"PIT alias 53h");
  expect_sel(16'h0060,0,0,"60h is the KBC");expect_sel(16'h0064,1,0,"64h is the KBC");
  expect_sel(16'h0061,0,1,"61h port B");expect_sel(16'h0063,0,0,"63h not port B (HT21 p.9)");
  expect_sel(16'h0065,1,0,"65h not port B (HT21 p.9)");
  expect_sel(16'h0070,1,0,"70h is the RTC's");expect_sel(16'h0071,0,0,"71h is the RTC's");
  expect_sel(16'h0080,1,1,"80h page");expect_sel(16'h008f,0,1,"8Fh page");
  expect_sel(16'h0090,1,0,"90h not decoded");expect_sel(16'h0092,1,0,"92h not decoded");
  expect_sel(16'h00a0,0,1,"PIC2 A0h");expect_sel(16'h00c0,0,1,"DMA2 C0h");expect_sel(16'h00df,1,1,"DMA2 DFh");
  expect_sel(16'h00f0,1,1,"F0h write");expect_sel(16'h00f0,0,0,"F0h read not claimed");
  expect_sel(16'h00f1,1,1,"F1h write");expect_sel(16'h00f8,1,0,"F8h not decoded");
  expect_sel(16'h03f2,1,0,"3F2h not decoded");expect_sel(16'h0461,0,1,"461h: A15-A10 not decoded");
  @(negedge clk);io_port=16'h0060;#1;check(cs_8042,"cs_8042 at 60h");
  io_port=16'h0064;#1;check(cs_8042,"cs_8042 at 64h");io_port=16'h0061;#1;check(!cs_8042,"no cs_8042 at 61h");
  io_port=16'h006a;#1;check(cs_8042,"cs_8042 at 6Ah (HT21 p.9)");
  inb(16'h0061);check(rd[3:0]==0&&rd[7:6]==0,"61h after reset");
  check(!nmi&&!nmi_mask&&!hold&&!intr,"reset state");

  // ---- Cycle timing table.
  @(negedge clk);bus_io=1;bus_word=0;bus_cs16=0;#1;check(bus_wait_states==4,"8-bit I/O: 4 waits");
  bus_cs16=1;#1;check(bus_wait_states==1,"16-bit I/O: 1 wait");
  bus_word=1;bus_cs16=0;#1;check(bus_wait_states==9,"word to 8-bit I/O: 9 waits");
  bus_io=0;bus_inta=1;bus_word=0;#1;check(bus_wait_states==4,"INTA: 4 waits");
  bus_inta=0;bus_rom=1;#1;check(bus_wait_states==1,"ROM: 1 wait");
  bus_rom=0;bus_cs16=1;bus_word=1;#1;check(bus_wait_states==1,"16-bit AT memory: 1 wait");
  bus_cs16=0;bus_word=0;#1;check(bus_wait_states==4,"8-bit AT memory: 4 waits");
  bus_word=1;#1;check(bus_wait_states==9,"word to 8-bit AT memory: 9 waits");

  // ---- 8259A pair, as BIOS and smoke ROM set it up.
  outb(16'h20,8'h11);outb(16'h21,8'h08);outb(16'h21,8'h04);outb(16'h21,8'h01);
  outb(16'ha0,8'h11);outb(16'ha1,8'h70);outb(16'ha1,8'h02);outb(16'ha1,8'h01);
  outb(16'h21,8'hfe);outb(16'ha1,8'hff);
  inb(16'h21);check(rd==8'hfe,"master IMR read back");
  inb(16'ha1);check(rd==8'hff,"slave IMR read back");
  // Timer 0 mode 2 count 64.
  outb(16'h43,8'h34);outb(16'h40,8'd64);outb(16'h40,8'd0);
  i=0;while(!intr&&i<20000)begin @(posedge clk);i++;end
  check(intr,"IRQ0 from timer 0");
  acknowledge(v);check(v==8'h08,"IRQ0 vector 08h");
  check(!intr,"INT falls after the acknowledge");
  outb(16'h20,8'h20);
  // IRQ8 through the slave on IR2.
  outb(16'h21,8'hfb);outb(16'ha1,8'hfe);
  @(negedge clk);irq[8]=1;
  i=0;while(!intr&&i<200)begin @(posedge clk);i++;end
  check(intr,"IRQ8 through the slave");
  acknowledge(v);check(v==8'h70,"IRQ8 vector 70h");
  outb(16'ha0,8'h20);outb(16'h20,8'h20);irq[8]=0;

  // ---- Port 61h: timer 2.
  outb(16'h43,8'hb6);outb(16'h42,8'd8);outb(16'h42,8'd0);
  outb(16'h61,8'h00);wait_clocks(2000);
  check(!spkr,"speaker off with 61h = 00h");
  outb(16'h61,8'h03);toggled=0;
  inb(16'h61);v=rd;
  for(i=0;i<40;i++)begin wait_clocks(30);inb(16'h61);if(rd[5]!=v[5])toggled=1;check(rd[5]==pit_out[2],"61h bit 5 is OUT2");end
  check(toggled,"OUT2 runs with GATE2 = 61h bit 0");
  check(rd[1:0]==2'b11,"61h bits 1-0 read back");
  pulses=0;for(i=0;i<4000;i++)begin @(posedge clk);if(spkr)pulses++;end
  check(pulses>0&&pulses<4000,"speaker follows OUT2");
  outb(16'h61,8'h01);pulses=0;for(i=0;i<2000;i++)begin @(posedge clk);if(spkr)pulses++;end
  check(pulses==0,"speaker data 61h bit 1 gates OUT2");
  outb(16'h61,8'h00);inb(16'h61);v=rd[5];wait_clocks(3000);inb(16'h61);
  check(rd[5]==v,"OUT2 stops with GATE2 low");

  // ---- Parity and I/O channel check, NMI.
  @(negedge clk);parity_error=1;@(negedge clk);parity_error=0;
  inb(16'h61);check(rd[7],"parity flag in 61h bit 7");check(nmi,"NMI on a parity error");
  outb(16'h70,8'h80);check(nmi_mask&&!nmi,"70h bit 7 masks NMI");
  outb(16'h71,8'h00);check(nmi_mask,"71h does not touch the mask");
  outb(16'h72,8'h0d);check(!nmi_mask&&nmi,"72h bit 7 = 0 enables NMI");
  outb(16'h61,8'h04);inb(16'h61);check(!rd[7]&&!nmi,"61h bit 2 clears the parity flag");
  @(negedge clk);parity_error=1;@(negedge clk);parity_error=0;
  inb(16'h61);check(!rd[7]&&!nmi,"61h bit 2 disables the parity check");
  outb(16'h61,8'h00);
  @(negedge clk);iochck=1;@(negedge clk);iochck=0;
  inb(16'h61);check(rd[6]&&nmi,"I/O channel check flag and NMI");
  outb(16'h61,8'h08);inb(16'h61);check(!rd[6]&&!nmi,"61h bit 3 clears the channel check");
  @(negedge clk);iochck=1;@(negedge clk);iochck=0;
  check(!nmi,"61h bit 3 = 1 disables the channel check NMI");
  outb(16'h61,8'h00);

  // ---- Coprocessor.
  check(cpu_busy_n&&!cpu_pereq,"empty socket: BUSY# high, PEREQ low");
  outb(16'ha1,8'hdf);outb(16'h21,8'hfb);
  @(negedge clk);npx_error_n=0;npx_busy_n=0;@(negedge clk);npx_error_n=1;npx_busy_n=1;
  wait_clocks(2);check(!cpu_busy_n&&cpu_pereq,"ERROR# latches BUSY# and PEREQ");
  i=0;while(!intr&&i<200)begin @(posedge clk);i++;end
  check(intr,"IRQ13 from the busy latch");
  acknowledge(v);check(v==8'h75,"IRQ13 vector 75h");
  outb(16'hf0,8'h00);check(cpu_busy_n&&!cpu_pereq,"0F0h clears the busy latch");
  outb(16'ha0,8'h20);outb(16'h20,8'h20);outb(16'ha1,8'hff);outb(16'h21,8'hfe);
  @(negedge clk);check(!npx_reset,"RESETCOP low");
  seen=0;fork begin io(16'h00f1,1,0);end begin repeat(10)begin @(posedge clk);#1;if(npx_reset)seen[0]=1;end end join
  check(seen[0],"0F1h resets the coprocessor");

  // ---- CPU reset and speed.
  pulses=0;fork begin @(negedge clk);rc=1;repeat(5)@(negedge clk);rc=0;repeat(3)@(negedge clk);end
   begin repeat(12)begin @(posedge clk);#1;if(resetcpu_request)pulses++;end end join
  check(pulses==1,"one RESETCPU request on RC");if(pulses!=1)$display("RC pulses %0d",pulses);
  pulses=0;fork begin @(negedge clk);shutdown=1;@(negedge clk);shutdown=0;end
   begin repeat(4)begin @(posedge clk);#1;if(resetcpu_request)pulses++;end end join
  check(pulses==1,"RESETCPU on a shutdown cycle");
  @(negedge clk);hispeed=0;#1;check(proc_slow,"HISPEED low: low speed");hispeed=1;#1;check(!proc_slow,"HISPEED high");

  // ---- Page registers.
  for(i=0;i<16;i++)outb(16'h80+i,8'h30+i);
  for(i=0;i<16;i++)begin inb(16'h80+i);check(rd==8'h30+i,"page register read back");end

  // ---- DMA channel 2, write transfers (device to memory), single mode.
  // Channel 4 cascades controller 1 (BIOS: D6h = C0h, D4h = 00h).
  outb(16'hd6,8'hc0);outb(16'hd4,8'h00);
  outb(16'h81,8'h01);                 // page of channel 2
  outb(16'h0c,0);outb(16'h04,8'h00);outb(16'h04,8'h20);   // address 2000h
  outb(16'h05,8'h03);outb(16'h05,8'h00);                  // 4 transfers
  outb(16'h0b,8'h46);                                    // single, write, channel 2
  outb(16'h0a,8'h02);                                    // unmask 2
  ends=0;tcs=0;min_gap=1000000;last_end=0;
  @(negedge clk);dreq[2]=1;
  i=0;while(tcs==0&&i<20000)begin @(posedge clk);i++;end
  @(negedge clk);dreq[2]=0;wait_clocks(40);
  check(ends==4&&tcs==1,"four transfers, T/C on the last");
  for(i=0;i<4;i++)begin
   w=dmem[(24'h012000+i)>>1];
   check((i%2 ? w[15:8] : w[7:0])==8'h20+i,"channel 2 bytes in memory at 12000h");
  end
  check(min_gap>=60,"DMACLK is the processor clock / 2");
  $display("REPLAY dma: shortest end-to-end gap %0d clk",min_gap);
  inb(16'h08);check(rd[2],"status: T/C 2");
  check(!hold,"hold released after the transfers");
  // Read transfers (memory to device), autoinit off.
  outb(16'h0c,0);outb(16'h04,8'h00);outb(16'h04,8'h20);outb(16'h05,8'h01);outb(16'h05,8'h00);
  outb(16'h0b,8'h4a);outb(16'h0a,8'h02);
  outs=0;tcs=0;@(negedge clk);dreq[2]=1;
  i=0;while(tcs==0&&i<20000)begin @(posedge clk);i++;end
  @(negedge clk);dreq[2]=0;wait_clocks(40);
  check(outs==2,"two read transfers");
  check(device_out[0][7:0]==8'h20&&device_out[1][7:0]==8'h21,"read transfers give the memory bytes");
  // Channel 5, word transfers: address = page[7:1] : address : 0.
  outb(16'h8b,8'h03);
  outb(16'hd8,0);outb(16'hc4,8'h00);outb(16'hc4,8'h08);outb(16'hc6,8'h01);outb(16'hc6,8'h00);
  outb(16'hd6,8'h45);outb(16'hd4,8'h01);
  ends=0;tcs=0;@(negedge clk);dreq[5]=1;
  i=0;while(tcs==0&&i<20000)begin @(posedge clk);i++;end
  @(negedge clk);dreq[5]=0;wait_clocks(40);
  check(ends==2&&last_mem_word,"channel 5 moves words");
  check(last_mem_address==24'h021002,"channel 5 address = page 03h : 0801h : 0");
  check(dmem[16'h0800]=={8'h50^8'h5a,8'h50},"channel 5 word in memory");

  // ---- Refresh: timer 1 mode 2, count 18 (BIOS 54h, 12h).
  refreshes=0;run_clocks=0;bad_refresh=0;row_seen=0;
  outb(16'h43,8'h54);outb(16'h41,8'h12);
  inb(16'h61);v=rd;
  wait_clocks(40*18*20+100);
  check(refreshes>=19&&refreshes<=21,"one refresh per OUT1 period");
  check(bad_refresh==0,"refresh and DMA only with the bus held");
  while(refresh_active)@(posedge clk);
  check(run_clocks==refreshes*12,"refresh cycle: 4 processor clocks");
  check(refresh_address==first_row+refreshes,"row counter steps per refresh");
  toggled=0;for(i=0;i<8;i++)begin inb(16'h61);if(rd[4]!=v[4])toggled=1;wait_clocks(300);end
  check(toggled,"61h bit 4 toggles with refresh");
  // DMA while refresh runs.
  outb(16'h0c,0);outb(16'h04,8'h00);outb(16'h04,8'h30);outb(16'h05,8'h3f);outb(16'h05,8'h00);
  outb(16'h0b,8'h46);outb(16'h0a,8'h02);
  ends=0;tcs=0;bad_refresh=0;@(negedge clk);dreq[2]=1;
  i=0;while(tcs==0&&i<40000)begin @(posedge clk);i++;end
  @(negedge clk);dreq[2]=0;wait_clocks(60);
  check(ends==64&&bad_refresh==0,"DMA and refresh share the hold");
  $display("REPLAY refresh: %0d cycles, %0d clk active, row %0d",refreshes,run_clocks,refresh_address);

  $display("RESULT %0d/%0d",pass,pass+fail);
  if(fail)$display("FAIL ht101sx: %0d checks fail",fail);
  else $display("PASS ht101sx: %0d checks",pass);
  $finish;
 end
 initial begin #50_000_000;$display("FAIL ht101sx: timeout");$finish;end
endmodule
