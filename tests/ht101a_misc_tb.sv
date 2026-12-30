// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// HT101A system I/O decode, port 61h, NMI sources, refresh request and
// RESETCPU against the GC101/GC102 data sheet (pp.1-10) and the PC/AT it
// follows (IBM 6280070 pp.1-37 to 1-39, sheets 3, 10 and 17). Each check is
// "corrected" (behaviour the previous revision did not have: the I/O chip
// selects) or "control" (behaviour both have). OLD_INTERFACE=1 runs the
// checks on that revision, which has no chip-select outputs (taken as 0).
// With BASELINE=1 the previous revision, renamed palim_ht101a_misc_base by
// the test tool, runs in lockstep on random stimulus: every common output
// must be equal on every clock.
module ht101a_misc_tb;
 parameter OLD_INTERFACE=0,BASELINE=0;
 parameter integer CYCLES=200000,SEED=1;
 reg clk=0,reset=1,nmi_mask_write=0,nmi_mask_wdata=0,port61_write=0;
 reg [3:0] port61_wdata=0;
 reg [15:0] port=0;
 wire cs_dma,cs_pic,cs_pit,cs_8042,cs_port61,cs_rtc,cs_npx_control,cs_npx;
 reg timer1_out=0,timer2_out=0,refdet=0,refresh_ack=0,parity_error=0,iochck=0,rc=0,halt_status=0,a1=0;
 wire nmi_mask,timer2_gate,pc_speaker,refresh_pending,nmi,resetcpu,resetcpu_request,resetcpu_hold;
 wire [7:0] port61_rdata;
 generate if(OLD_INTERFACE)begin:old_dut
  palim_ht101a_misc dut(.clk(clk),.reset(reset),.nmi_mask_write(nmi_mask_write),.nmi_mask_wdata(nmi_mask_wdata),
   .nmi_mask(nmi_mask),.port61_write(port61_write),.port61_wdata(port61_wdata),.port61_rdata(port61_rdata),
   .timer1_out(timer1_out),.timer2_out(timer2_out),.refdet(refdet),.refresh_ack(refresh_ack),
   .parity_error(parity_error),.iochck(iochck),.rc(rc),.halt_status(halt_status),.a1(a1),
   .timer2_gate(timer2_gate),.pc_speaker(pc_speaker),.nmi(nmi),.refresh_pending(refresh_pending),
   .resetcpu(resetcpu),.resetcpu_request(resetcpu_request),.resetcpu_hold(resetcpu_hold));
  assign {cs_dma,cs_pic,cs_pit,cs_8042,cs_port61,cs_rtc,cs_npx_control,cs_npx}=8'h00;
 end else begin:new_dut
  palim_ht101a_misc dut(.clk(clk),.reset(reset),.nmi_mask_write(nmi_mask_write),.nmi_mask_wdata(nmi_mask_wdata),
   .nmi_mask(nmi_mask),.port61_write(port61_write),.port61_wdata(port61_wdata),.port61_rdata(port61_rdata),
   .timer1_out(timer1_out),.timer2_out(timer2_out),.refdet(refdet),.refresh_ack(refresh_ack),
   .parity_error(parity_error),.iochck(iochck),.rc(rc),.halt_status(halt_status),.a1(a1),
   .port(port),.cs_dma(cs_dma),.cs_pic(cs_pic),.cs_pit(cs_pit),.cs_8042(cs_8042),.cs_port61(cs_port61),.cs_rtc(cs_rtc),
   .cs_npx_control(cs_npx_control),.cs_npx(cs_npx),
   .timer2_gate(timer2_gate),.pc_speaker(pc_speaker),.nmi(nmi),.refresh_pending(refresh_pending),
   .resetcpu(resetcpu),.resetcpu_request(resetcpu_request),.resetcpu_hold(resetcpu_hold));
 end endgenerate
 integer corrected_pass=0,corrected_fail=0,control_pass=0,control_fail=0;
 integer clocks=0,unexplained=0,n,seed;
 always #5 clk=!clk;

 task automatic check(input corrected,input ok,input [8*48-1:0] what);
  begin
   if(corrected)begin if(ok)corrected_pass++;else begin corrected_fail++;$display("corrected check fails: %0s",what);end end
   else begin if(ok)control_pass++;else begin control_fail++;$display("control check fails: %0s",what);end end
  end
 endtask
 task automatic tick;begin @(posedge clk);#1;end endtask
 task automatic w61(input [3:0] v);begin @(negedge clk);port61_write=1;port61_wdata=v;tick;port61_write=0;tick;end endtask
 task automatic wmask(input v);begin @(negedge clk);nmi_mask_write=1;nmi_mask_wdata=v;tick;nmi_mask_write=0;end endtask
 task automatic pulse_parity;begin @(negedge clk);parity_error=1;tick;parity_error=0;tick;end endtask

 initial begin
  repeat(2)@(negedge clk);reset=0;tick;
  if(!BASELINE)begin
   // Control: register, gates, readback, mask, refresh request.
   check(0,port61_rdata==8'h00&&nmi_mask==1,"reset: port 61h 0, NMI masked");
   for(n=0;n<16;n++)begin w61(n[3:0]);check(0,port61_rdata[3:0]==n[3:0]&&timer2_gate==n[0],"bits 3-0 read back, bit 0 gates timer 2");end
   w61(4'h2);@(negedge clk);timer2_out=1;tick;check(0,pc_speaker&&port61_rdata[5],"speaker = bit 1 AND timer 2, bit 5 = timer 2");
   w61(4'h0);check(0,!pc_speaker,"speaker off with bit 1 = 0");
   @(negedge clk);timer2_out=0;refdet=1;tick;check(0,port61_rdata[4]&&!port61_rdata[5],"bit 4 = refresh detect");
   @(negedge clk);refdet=0;timer1_out=1;tick;check(0,refresh_pending,"refresh request on timer 1 rising edge");
   @(negedge clk);timer1_out=0;refresh_ack=1;tick;refresh_ack=0;check(0,!refresh_pending,"acknowledge clears the request");
   @(negedge clk);timer1_out=1;refresh_ack=1;tick;refresh_ack=0;check(0,refresh_pending,"a new edge wins over the acknowledge");
   @(negedge clk);timer1_out=0;refresh_ack=1;tick;refresh_ack=0;
   wmask(0);check(0,nmi_mask==0,"70h bit 7 = 0 clears the mask");
   check(0,port61_rdata[7:6]==0&&!nmi,"no source: bits 7, 6 and NMI 0");
   // Memory parity check (port 61h bit 2, read bit 7).
   pulse_parity;check(0,port61_rdata[7]&&nmi,"parity failure sets bit 7 and NMI");
   tick;tick;check(0,port61_rdata[7]&&nmi,"parity latch holds");
   w61(4'h4);check(0,!port61_rdata[7]&&!nmi,"bit 2 = 1 clears the parity latch");
   pulse_parity;check(0,!port61_rdata[7]&&!nmi,"no parity latch while bit 2 = 1");
   w61(4'h0);check(0,!port61_rdata[7],"re-enabling does not set the latch");
   // I/O channel check (port 61h bit 3, read bit 6).
   @(negedge clk);iochck=1;tick;tick;check(0,port61_rdata[6]&&nmi,"I/O channel check sets bit 6 and NMI");
   @(negedge clk);iochck=0;tick;check(0,port61_rdata[6]&&nmi,"I/O channel check latch holds");
   w61(4'h8);check(0,!port61_rdata[6]&&!nmi,"bit 3 = 1 clears the I/O check latch");
   @(negedge clk);iochck=1;tick;tick;check(0,port61_rdata[6]&&!nmi,"disabled: active check reads 1, no NMI");
   w61(4'h0);tick;check(0,port61_rdata[6]&&nmi,"enabled again with the check still active");
   // The mask gates the NMI only.
   wmask(1);check(0,!nmi&&port61_rdata[6],"mask set: no NMI, bit 6 still 1");
   wmask(0);check(0,nmi,"mask cleared: NMI again");
   @(negedge clk);iochck=0;w61(4'h8);w61(4'h0);
   // Both sources, then reset.
   pulse_parity;@(negedge clk);iochck=1;tick;tick;check(0,port61_rdata[7:6]==2'b11&&nmi,"both sources");
   @(negedge clk);iochck=0;reset=1;tick;reset=0;tick;
   check(0,port61_rdata[7:6]==0&&!nmi&&nmi_mask,"reset clears the latches and masks the NMI");
   // RESETCPU (pp.5, 8, 9).
   @(negedge clk);reset=1;#1;check(0,resetcpu,"system reset drives RESETCPU");
   tick;reset=0;tick;check(0,!resetcpu_request&&!resetcpu_hold,"no request without RC or shutdown");
   @(negedge clk);rc=1;#1;check(0,resetcpu_request&&resetcpu_hold&&resetcpu,"RC asserted: request, hold, RESETCPU");
   tick;check(0,!resetcpu_request&&resetcpu_hold&&resetcpu,"RC held: one request, RESETCPU stays");
   tick;tick;check(0,resetcpu_hold,"RC still held");
   @(negedge clk);rc=0;#1;check(0,!resetcpu_hold&&!resetcpu_request,"RC released");
   tick;
   @(negedge clk);halt_status=1;a1=1;#1;check(0,!resetcpu_request&&!resetcpu,"HLT (A1 = 1) does not reset");
   tick;@(negedge clk);halt_status=0;tick;
   @(negedge clk);halt_status=1;a1=0;#1;check(0,resetcpu_request&&resetcpu&&!resetcpu_hold,"shutdown (A1 = 0): request and RESETCPU");
   tick;check(0,!resetcpu_request&&resetcpu,"shutdown held: one request");
   @(negedge clk);halt_status=0;#1;check(0,!resetcpu,"shutdown status ended");
   tick;@(negedge clk);halt_status=1;a1=0;#1;check(0,resetcpu_request,"a new shutdown is a new request");
   @(negedge clk);halt_status=0;tick;
   // An RC held across a system reset requests again when the reset ends.
   @(negedge clk);rc=1;tick;tick;@(negedge clk);reset=1;tick;@(negedge clk);reset=0;#1;check(0,resetcpu_request,"RC held across the system reset");
   @(negedge clk);rc=0;tick;
   // System I/O chip selects (PC/AT map, p.1-37; F0h/F1h p.1-38), every port.
   begin : io_decode
    integer bad[0:7];integer k;reg [7:0] want,got;
    for(k=0;k<8;k++)bad[k]=0;
    for(n=0;n<65536;n++)begin
     port=n;#1;
     want={n<=16'h0f||(n>=16'h80&&n<=16'h8f)||(n>=16'hc0&&n<=16'hde&&n%2==0),
           n==16'h20||n==16'h21||n==16'ha0||n==16'ha1,n>=16'h40&&n<=16'h43,n==16'h60||n==16'h64,
           n==16'h61,n==16'h70||n==16'h71,n==16'hf0||n==16'hf1,n>=16'hf8&&n<=16'hff};
     got={cs_dma,cs_pic,cs_pit,cs_8042,cs_port61,cs_rtc,cs_npx_control,cs_npx};
     for(k=0;k<8;k++)if(want[k]!==got[k])bad[k]++;
    end
    check(1,bad[7]==0,"DMA and page registers: 00-0F, 80-8F, C0-DE even");
    check(1,bad[6]==0,"8259A pair: 20h, 21h, A0h, A1h");
    check(1,bad[5]==0,"8254: 40h-43h");
    check(1,bad[4]==0,"/CS8042: 60h, 64h");
    check(1,bad[3]==0,"port 61h");
    check(1,bad[2]==0,"RTC: 70h, 71h");
    check(1,bad[1]==0,"80287 controls: F0h, F1h");
    check(1,bad[0]==0,"/NPCS: F8h-FFh");
    port=16'h0400;#1;check(0,{cs_dma,cs_pic,cs_pit,cs_8042,cs_port61,cs_rtc,cs_npx_control,cs_npx}==0,"400h is not an alias of 000h");
   end
   $display("RESULT corrected %0d/%0d control %0d/%0d",corrected_pass,corrected_pass+corrected_fail,control_pass,control_pass+control_fail);
   if(corrected_fail||control_fail)$display("FAIL ht101a misc");
   else $display("PASS ht101a misc: %0d corrected and %0d control checks",corrected_pass,control_pass);
  end else begin
   seed=SEED;n=$urandom(seed);
   for(clocks=0;clocks<CYCLES;clocks++)begin
    @(negedge clk);
    reset=$urandom%3000==0;
    nmi_mask_write=$urandom%40==0;nmi_mask_wdata=$urandom%2;
    port61_write=$urandom%20==0;port61_wdata=$urandom;
    timer1_out=$urandom%7==0;timer2_out=$urandom%2;refdet=$urandom%2;refresh_ack=$urandom%5==0;
    parity_error=$urandom%200==0;
    if($urandom%300==0)iochck=!iochck;
    if($urandom%150==0)rc=!rc;
    if($urandom%90==0)begin halt_status=!halt_status;a1=$urandom%2;end
    port=$urandom%3==0?$urandom%256:$urandom;
   end
   $display("RESULT lockstep %0d clocks, clocks with a difference: %0d",clocks,unexplained);
   if(unexplained)$display("FAIL ht101a misc lockstep");
   else $display("PASS ht101a misc lockstep: %0d clocks",clocks);
  end
  $finish;
 end

 generate if(BASELINE)begin:base
  wire b_mask,b_gate,b_speaker,b_pending,b_nmi,b_resetcpu,b_request,b_hold;wire [7:0] b_rdata;
  palim_ht101a_misc_base model(.clk(clk),.reset(reset),.nmi_mask_write(nmi_mask_write),.nmi_mask_wdata(nmi_mask_wdata),
   .nmi_mask(b_mask),.port61_write(port61_write),.port61_wdata(port61_wdata),.port61_rdata(b_rdata),
   .timer1_out(timer1_out),.timer2_out(timer2_out),.refdet(refdet),.refresh_ack(refresh_ack),
   .parity_error(parity_error),.iochck(iochck),.rc(rc),.halt_status(halt_status),.a1(a1),
   .timer2_gate(b_gate),.pc_speaker(b_speaker),.nmi(b_nmi),.refresh_pending(b_pending),
   .resetcpu(b_resetcpu),.resetcpu_request(b_request),.resetcpu_hold(b_hold));
  always @(negedge clk)begin
   if(!reset&&(b_mask!==nmi_mask||b_gate!==timer2_gate||b_speaker!==pc_speaker||b_pending!==refresh_pending||
      b_rdata!==port61_rdata||b_nmi!==nmi||b_resetcpu!==resetcpu||b_request!==resetcpu_request||b_hold!==resetcpu_hold))unexplained++;
  end
 end endgenerate
endmodule
