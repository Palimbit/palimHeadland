// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// HT102 (GC102 data buffer) A20 gate against the GC101/GC102 data sheet,
// p.13: with CPUHLDA low A20 = CPUA20 AND A20G; with CPUHLDA high the chip
// does not drive bit 20 and the bus holder's address passes. All checks
// are "control" checks unless the behaviour changed. With BASELINE=1 the
// previous revision, renamed palim_ht102_a20_gate_base by the test tool,
// is compared on the same inputs.
module ht102_a20_gate_tb;
 parameter BASELINE=0;
 parameter integer VECTORS=200000,SEED=1;
 reg [23:0] address_in=0;reg [1:0] requester=0;reg cpu_a20=0;
 wire [23:0] address;
 palim_ht102_a20_gate dut(.address_in(address_in),.requester(requester),.cpu_a20(cpu_a20),.address(address));
 integer corrected_pass=0,corrected_fail=0,control_pass=0,control_fail=0,n,seed,differences=0;
 reg [23:0] expected;
 task automatic check(input corrected,input ok,input [8*48-1:0] what);
  begin
   if(corrected)begin if(ok)corrected_pass++;else begin corrected_fail++;$display("corrected check fails: %0s",what);end end
   else begin if(ok)control_pass++;else begin control_fail++;$display("control check fails: %0s",what);end end
  end
 endtask
 generate if(BASELINE)begin:base
  wire [23:0] b_address;
  palim_ht102_a20_gate_base model(.address_in(address_in),.requester(requester),.cpu_a20(cpu_a20),.address(b_address));
  always @(address_in or requester or cpu_a20)#1 if(b_address!==address)differences++;
 end endgenerate
 initial begin
  seed=SEED;n=$urandom(seed);
  // Directed: each requester with A20G low and high, bit 20 set.
  address_in=24'h1fffff;
  requester=0;cpu_a20=0;#2;check(0,address==24'h0fffff,"CPU, A20G low: bit 20 driven low");
  cpu_a20=1;#2;check(0,address==24'h1fffff,"CPU, A20G high: bit 20 follows CPUA20");
  for(n=1;n<4;n++)begin requester=n;cpu_a20=0;#2;check(0,address==24'h1fffff,"not the CPU: bit 20 passes");end
  address_in=24'hefffff;requester=0;cpu_a20=0;#2;check(0,address==24'hefffff,"other bits pass, bit 20 already 0");
  address_in=24'hf00000;#2;check(0,address==24'he00000,"bits 23-21 pass");
  // Random vectors against the p.13 rule.
  for(n=0;n<VECTORS;n++)begin
   address_in=$urandom;requester=$urandom;cpu_a20=$urandom;#2;
   expected=address_in;if(requester==0&&!cpu_a20)expected[20]=1'b0;
   if(address!==expected)control_fail++;
  end
  control_pass+=1;
  $display("RESULT corrected %0d/%0d control %0d/%0d",corrected_pass,corrected_pass+corrected_fail,control_pass,control_pass+control_fail);
  if(BASELINE)$display("RESULT lockstep %0d vectors, differences %0d",VECTORS,differences);
  if(corrected_fail||control_fail||differences)$display("FAIL ht102 a20 gate");
  else $display("PASS ht102 a20 gate: %0d control checks and %0d random vectors",control_pass,VECTORS);
  $finish;
 end
endmodule
