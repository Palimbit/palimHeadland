// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit)
`timescale 1ns/1ps
// palim_ht101a_pic with COMPACT=1 against COMPACT=0: the same accesses,
// inputs and acknowledge cycles. INTR, ISR and IMR are compared once both are
// at rest, and every byte read and every vector. Directed programming (ICW4,
// edge and level, EOI and rotation), then random with special mask, poll,
// single chips and resets. It reports the longest time that INTR differed,
// and the longest access and INTA pulse.
// +rounds, +seed, +from, +to (steps to print).
module ht101a_pic_compact_tb;
 reg clk=0;always #5 clk=!clk;
 reg reset=1,access=0,writing=0,strobe=0,phase=0;reg [15:0] port=0,irq=0;reg [7:0] wdata=0;
 wire [1:0] idle,done,intr,ack;wire [7:0] rdata[0:1],vector[0:1];wire [1:0] error[0:1];
 reg [1:0] take=0;
 genvar g;generate for(g=0;g<2;g=g+1)begin:u
  palim_ht101a_pic #(.GUEST_SAFE(1),.COMPACT(g)) dut(.clk(clk),.reset(reset),.access(access),.writing(writing),.port(port),.wdata(wdata),
   .idle(idle[g]),.done(done[g]),.rdata(rdata[g]),.error(error[g]),.irq(irq),.intr(intr[g]),
   .inta_strobe(strobe&&!take[g]),.inta_phase(phase),.inta_ready(ack[g]),.vector(vector[g]));
 end endgenerate
 wire [15:0] isr={u[0].dut.direct.s_isr,u[0].dut.direct.m_isr},imr={u[0].dut.direct.s_imr,u[0].dut.direct.m_imr};
 wire [15:0] irr={u[0].dut.direct.s_irr,u[0].dut.direct.m_irr};
 wire [1:0] init={u[0].dut.direct.s_init,u[0].dut.direct.m_init};
 integer rounds,seed,from,to,step=0,k,n,m,same=0,delay=0,slowest=0,slowio=0,slowack=0,vectors=0,level7=0,reads=0,polls=0,cascaded=0;
 reg [31:0] r;reg [7:0] got[0:1];reg [7:0] cmd;reg [1:0] seen;
 function automatic [31:0] rnd(input integer x);begin rnd=$urandom(seed);seed=seed+1;end endfunction
 always @(posedge clk)begin
  if(reset||intr[0]===intr[1])delay=0;else delay=delay+1;
  if(delay>slowest)slowest=delay;
 end
 task fail(input [8*24-1:0] what);begin
  $display("FAIL step %0d %0s: intr %b vector/read %h/%h isr %h imr %h irr %h irq %h",step,what,intr,got[0],got[1],isr,imr,irr,irq);$fatal(1);end endtask
 task check;begin
  if(intr[0]!==intr[1])fail("INTR");
  for(k=0;k<16;k=k+1)if(init[k/8])begin
   if(u[1].dut.compact.pair.inputs[k][0]!==isr[k])fail("ISR");
   if(u[1].dut.compact.pair.inputs[k][1]!==imr[k])fail("IMR");
  end
  same=same+1;
 end endtask
 task rest;begin repeat(80)@(negedge clk);check;end endtask
 task io(input w,input s,input a,input [7:0] v);begin
  @(negedge clk);while(idle!=3)@(negedge clk);
  access=1;writing=w;port={8'h00,s,1'b0,1'b1,4'b0,a};wdata=v;@(negedge clk);access=0;seen=0;n=1;
  while(seen!=3)begin
   for(k=0;k<2;k=k+1)if(done[k])begin seen[k]=1;got[k]=rdata[k];end
   if(seen!=3)begin @(negedge clk);n=n+1;if(n>500)fail("no done");end
  end
  if(n>slowio)slowio=n;
  if(step>=from&&step<=to)$display("%0d %0s %b%b %h %h/%h",step,w?"write":"read",s,a,v,got[0],got[1]);
  if(!w)begin reads=reads+1;if(got[0]!==got[1])fail(s?"slave read":"master read");end
  // INTR is right for the CPU as soon as a write ends.
  @(negedge clk);if(w&&intr[0]!==intr[1])fail("INTR after a write");
 end endtask
 task pulse(input p);begin
  @(negedge clk);strobe=1;phase=p;take=0;n=1;
  while(take!=3)begin
   #1;for(k=0;k<2;k=k+1)seen[k]=ack[k]&&!take[k];
   for(k=0;k<2;k=k+1)if(seen[k])got[k]=vector[k];
   @(posedge clk);#1;take=take|seen;
   if(take!=3)begin @(negedge clk);n=n+1;if(n>100)fail("no INTA");end
  end
  strobe=0;take=0;if(n>slowack)slowack=n;
 end endtask
 task acknowledge(input integer gap);begin
  pulse(0);repeat(gap)@(negedge clk);pulse(1);
  if(step>=from&&step<=to)$display("%0d vector %h/%h",step,got[0],got[1]);
  if(got[0]!==got[1])fail("vector");
  vectors=vectors+1;if(got[0][2:0]==7)level7=level7+1;if(got[0][7:3]==5'h0e)cascaded=cascaded+1;
 end endtask
 task setup(input s,input lt,input sg,input [7:0] w4,input [7:0] mask);begin
  io(1,s,0,{3'b0,1'b1,lt,1'b0,sg,1'b1});io(1,s,1,s?8'h70:8'h08);if(!sg)io(1,s,1,s?8'h02:8'h04);io(1,s,1,w4);io(1,s,1,mask);
 end endtask
 task lines(input [15:0] v);begin @(negedge clk);irq=v;if(step>=from&&step<=to)$display("%0d irq %h",step,v);end endtask
 task registers;begin
  for(m=0;m<2;m=m+1)begin io(1,1'(m),0,8'h0a);io(0,1'(m),0,0);io(1,1'(m),0,8'h0b);io(0,1'(m),0,0);io(0,1'(m),1,0);end
 end endtask
 task eoi(input [7:0] c);begin if(isr[15:8]!=0)io(1,1,0,c);if(isr[7:0]!=0)io(1,0,0,c);end endtask
 task restart;begin @(negedge clk);reset=1;repeat(3)@(negedge clk);reset=0;repeat(40)@(negedge clk);end endtask
 initial begin:guard integer was;was=-1;forever begin #20000000;if(step==was)fail("stuck");was=step;end end
 integer mode,i,j;
 initial begin
  if(!$value$plusargs("rounds=%d",rounds))rounds=20000;
  if(!$value$plusargs("seed=%d",seed))seed=1;
  if(!$value$plusargs("from=%d",from))from=1;if(!$value$plusargs("to=%d",to))to=0;
  repeat(5)@(negedge clk);reset=0;repeat(40)@(negedge clk);
  registers;irq=16'hffff;rest;io(1,0,1,8'h55);io(1,0,0,8'h20);acknowledge(5);irq=0;rest;
  // Each input alone and with another, in edge and level mode, AEOI, SFNM.
  for(mode=0;mode<16;mode=mode+1)begin
   setup(0,mode[0],0,{3'b0,mode[1],2'b0,mode[2],1'b1},0);setup(1,mode[0],0,{6'b0,mode[3],1'b1},0);rest;
   for(i=0;i<16;i=i+1)begin
    step=step+1;lines(16'h1<<i);rest;registers;if(intr[0])acknowledge(i);rest;
    lines((16'h1<<i)|(16'h1<<((i*7+3)%16)));rest;registers;if(intr[0])acknowledge(3);rest;
    lines(irq&~(16'h1<<i));rest;if(intr[0])acknowledge(2);registers;
    lines(0);rest;eoi(8'h20);rest;eoi(8'h20);rest;eoi(8'h20);rest;
   end
  end
  // Every request pending, after each bottom priority and with rotation.
  setup(0,0,0,8'h01,0);setup(1,0,0,8'h01,0);
  for(mode=0;mode<4;mode=mode+1)for(i=0;i<8;i=i+1)begin
   step=step+1;lines(0);rest;io(1,mode[0],0,8'hc0|8'(i));lines(16'hfffb);rest;
   for(j=0;j<17;j=j+1)begin
    if(intr[0])acknowledge(4);rest;eoi(mode[1]?8'ha0:8'h20);rest;
   end
  end
  // Random.
  for(i=0;i<rounds;i=i+1)begin
   step=step+1;r=rnd(0);
   case(r[3:0])
    0,1,2:begin lines(irq^(16'h1<<r[7:4]));rest;end
    // Low for one clock; in the slave for a scan, for its INT to fall too.
    3:begin lines(irq&~(16'h1<<r[7:4]));if(r[7])repeat(40)@(negedge clk);lines(irq|(16'h1<<r[7:4]));rest;end
    4,5,6:begin rest;acknowledge(r[9:4]);rest;end
    // The requests go away just before the acknowledge: level 7.
    // With a slave request COMPACT=1 may still take it as IR2, and answer with
    // the level 7 of the slave: there INT is given time to fall.
    7:begin rest;if(r[4])begin cmd=irq[15:8];lines(0);if(cmd!=0)rest;acknowledge(r[7:5]);end rest;end
    8,9:begin eoi(8'h20);rest;end
    10:begin cmd=rnd(0);io(1,r[4],0,{cmd[7:5],2'b00,cmd[2:0]});rest;end
    11:begin cmd=rnd(0);io(1,r[4],1,cmd&{8{r[5]}});rest;end
    12:begin cmd=rnd(0);io(1,r[4],0,{1'b0,cmd[6:5],2'b01,1'b0,cmd[1:0]});io(0,r[4],0,0);rest;end
    13:begin rest;io(1,r[4],0,8'h0c);polls=polls+1;rest;io(0,r[4],0,0);rest;io(0,r[4],0,0);end
    14:begin registers;rest;end
    15:if(r[7:5]==0)begin
     cmd=rnd(0);setup(r[4],r[9],r[14:12]==0,{3'b0,r[10],2'b0,r[11],1'b1},cmd&{8{r[15]}});
     if(r[18:16]==0)begin restart;registers;end
     if(!init[0])setup(0,r[19],0,8'h01,0);if(!init[1])setup(1,r[19],0,8'h01,0);rest;
    end
   endcase
  end
  registers;
  $display("PASS compact pair: %0d states, %0d vectors (%0d of the slave, %0d of level 7), %0d reads, %0d polls; longest INTR %0d, access %0d, INTA %0d",
   same,vectors,cascaded,level7,reads,polls,slowest,slowio,slowack);$finish;
 end
endmodule
