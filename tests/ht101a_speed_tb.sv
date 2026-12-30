// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// HT101A HISPEED and IOHALFSP against the GC101/GC102 data sheet (pages 6,
// 7, 21 and the configuration application note):
//  - HISPEED high: the processor clock is CLK2/2, every enable passes;
//  - HISPEED low: CLK2/4, every second enable, whatever IOHALFSP and the bus;
//  - HISPEED and IOHALFSP high: every second enable during I/O cycles only;
//  - IOHALFSP low: I/O cycles at the CPU clock;
//  - an enable out only with an enable in, and a halved clock never gives
//    two enables in a row;
//  - the reset clears the phase: the first enable after it passes.
module ht101a_speed_tb;
 reg clk=0,reset=1,ce_in=0,hispeed=1,iohalfsp=0,io_cycle=0;
 wire ce_out;
 integer checks=0,failures=0;
 palim_ht101a_speed dut(.clk(clk),.reset(reset),.ce_in(ce_in),.hispeed(hispeed),.iohalfsp(iohalfsp),.io_cycle(io_cycle),.ce_out(ce_out));
 always #5 clk=!clk;
 // ce_in every fourth clock, as a 12 MHz processor clock on 48 MHz.
 reg [1:0] divider=0;
 always @(posedge clk)begin divider<=divider+1'b1;ce_in<=divider==2'd2;end
 reg half_expected=0;
 always @(posedge clk)if(!reset)begin
  if(ce_out&&!ce_in)begin failures=failures+1;$display("FAIL enable out without enable in");end
 end
 task check(input [255:0] what,input integer got,input integer want);
  begin
   checks=checks+1;
   if(got!=want)begin failures=failures+1;$display("FAIL %0s: %0d enables, %0d expected",what,got,want);end
  end
 endtask
 integer counted;reg counting=0;reg prev_taken=0;integer pairs=0;
 always @(posedge clk)if(counting&&ce_in)begin
  if(ce_out)counted=counted+1;
  if(ce_out&&prev_taken&&half_expected)pairs=pairs+1;
  prev_taken=ce_out;
 end
 task run(input [255:0] what,input h,input s,input io,input integer want,input half);
  begin
   @(negedge clk);hispeed=h;iohalfsp=s;io_cycle=io;half_expected=half;
   counted=0;pairs=0;prev_taken=0;counting=1;
   repeat(400*4)@(negedge clk);
   counting=0;
   check(what,counted,want);
   checks=checks+1;
   if(pairs!=0)begin failures=failures+1;$display("FAIL %0s: %0d consecutive enables at half speed",what,pairs);end
  end
 endtask
 initial begin
  repeat(8)@(negedge clk);reset=0;
  run("HISPEED high",1,0,0,400,0);
  run("HISPEED low",0,0,0,200,1);
  run("HISPEED high, IOHALFSP high, no I/O cycle",1,1,0,400,0);
  run("HISPEED high, IOHALFSP high, I/O cycle",1,1,1,200,1);
  run("HISPEED high, IOHALFSP low, I/O cycle",1,0,1,400,0);
  run("HISPEED low, IOHALFSP high, I/O cycle",0,1,1,200,1);
  run("HISPEED low, IOHALFSP high, no I/O cycle",0,1,0,200,1);
  // Reset clears the phase: the first enable after reset passes at half speed.
  @(negedge clk);reset=1;hispeed=0;repeat(8)@(negedge clk);reset=0;
  @(posedge clk);#1;while(!ce_in)begin @(posedge clk);#1;end
  checks=checks+1;
  if(ce_out!==1'b1)begin failures=failures+1;$display("FAIL first enable after reset held back");end
  if(failures==0)$display("PASS HT101A speed: %0d checks",checks);
  else $display("FAIL HT101A speed: %0d of %0d checks failed",failures,checks);
  $finish;
 end
endmodule
