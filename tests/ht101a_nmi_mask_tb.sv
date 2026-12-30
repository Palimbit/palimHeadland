// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// HT101A NMI mask against the documented behaviour (GC101/GC102 data sheet
// p.8; IBM 6280070 pp.1-38/1-39 and sheet 3, p.1-78):
//  - the mask is set (NMI masked) by the system reset;
//  - a write to the mask port takes data bit 7: 1 masks, 0 enables;
//  - without a write the mask holds; the reset wins over a write in the same
//    clock.
// With BASELINE=1 a second model (the previous revision, renamed by the
// test tool) runs in lockstep on random stimulus and must agree on every
// clock.
module ht101a_nmi_mask_tb;
 parameter BASELINE=0;
 reg clk=0,reset=1,write=0,wdata=0;
 wire mask,base_mask;
 integer checks=0,failures=0,cycles=0,differences=0;
 palim_ht101a_nmi_mask dut(.clk(clk),.reset(reset),.write(write),.wdata(wdata),.mask(mask));
 generate if(BASELINE)begin:base
  palim_ht101a_nmi_mask_base model(.clk(clk),.reset(reset),.write(write),.wdata(wdata),.mask(base_mask));
 end else begin:no_base
  assign base_mask=mask;
 end endgenerate
 always #5 clk=!clk;
 task step(input r,w,d);
  begin
   @(negedge clk);reset=r;write=w;wdata=d;
   @(posedge clk);#1;
  end
 endtask
 task expect_mask(input value,input [8*48-1:0] what);
  begin
   checks=checks+1;
   if(mask!==value)begin failures=failures+1;$display("FAIL %0s: mask %b, expected %b",what,mask,value);end
  end
 endtask
 initial begin
  #1;expect_mask(1,"power-on value");
  step(1,0,0);expect_mask(1,"reset");
  step(0,0,0);expect_mask(1,"held after reset");
  step(0,1,0);expect_mask(0,"write bit 7 = 0 enables");
  step(0,0,1);expect_mask(0,"no write holds (data 1)");
  step(0,1,1);expect_mask(1,"write bit 7 = 1 masks");
  step(0,0,0);expect_mask(1,"no write holds (data 0)");
  step(0,1,0);expect_mask(0,"enable again");
  step(1,0,0);expect_mask(1,"reset masks an enabled NMI");
  step(0,1,0);expect_mask(0,"enable after reset");
  step(1,1,0);expect_mask(1,"reset wins over a write");
  step(0,1,1);step(0,1,0);expect_mask(0,"last of two writes");
  if(BASELINE)begin
   for(cycles=0;cycles<200000;cycles=cycles+1)begin
    step($urandom%61==0,$urandom%3==0,$urandom%2);
    if(mask!==base_mask)differences=differences+1;
   end
  end
  if(failures||differences)$display("FAIL nmi mask: %0d of %0d checks fail, %0d of %0d lockstep clocks differ",failures,checks,differences,cycles);
  else $display("PASS nmi mask: %0d checks, %0d lockstep clocks",checks,cycles);
  $finish;
 end
endmodule
