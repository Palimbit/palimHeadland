// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// GC103 EMS registers against the GC103 data sheet (07-89, preliminary).
// Each check is "corrected" (the behaviour of the data sheet that the
// revision before 2026-11-29 did not have) or "control" (behaviour both have).
// With BASELINE=1 the previous revision, renamed palim_gc103_regs_base by the
// test tool, runs in lockstep on random accesses; every output must agree,
// except the documented differences, which are counted per kind:
//  cr_bits    - CR D7-D5 written by software (p.5-6);
//  pin_mask   - only D7, D6, D5 and D2 take the pins (p.5-7);
//  map_width  - the MR is 10 bits (p.2, p.5, p.13).
module gc103_regs_tb;
 parameter BASELINE=0;
 parameter [7:0] STRAPS=8'h20;
 parameter integer CYCLES=200000;
 parameter integer SEED=1;
 reg clk=0,reset=1,req_valid=0,req_write=0,req_word=0,req_debug=0,rsp_ready=1;
 reg [15:0] req_port=0,req_wdata=0;
 reg [5:0] map_read_slot=0;
 wire req_ready,rsp_valid,map_update,map_all;
 wire [15:0] rsp_rdata,map_read_data;
 wire [1:0] rsp_error;
 wire [5:0] map_slot;
 wire [7:0] mar_state,cr_raw_state,cr_readback;
 palim_gc103_regs #(.LEGACY_RAM_STRAPS(STRAPS)) dut(.ram_straps(8'h00),.clk(clk),.reset(reset),
  .req_valid(req_valid),.req_ready(req_ready),.req_write(req_write),.req_word(req_word),.req_debug(req_debug),
  .req_port(req_port),.req_wdata(req_wdata),.rsp_valid(rsp_valid),.rsp_ready(rsp_ready),.rsp_rdata(rsp_rdata),
  .rsp_error(rsp_error),.map_update(map_update),.map_all(map_all),.map_slot(map_slot),.mar_state(mar_state),
  .cr_raw_state(cr_raw_state),.cr_readback(cr_readback),.map_read_slot(map_read_slot),.map_read_data(map_read_data));
 integer corrected_pass=0,corrected_fail=0,control_pass=0,control_fail=0;
 integer unexplained=0,cr_bits=0,pin_mask=0,map_width=0,clocks=0,accesses=0;
 reg [7:0] cr_saved;
 reg [15:0] rd;reg [1:0] er;reg upd,all;reg [5:0] uslot;
 always #5 clk=!clk;
 wire [7:0] pins=STRAPS&8'he4;

 task automatic check(input corrected,input ok,input [8*40-1:0] what);
  begin
   if(corrected)begin if(ok)corrected_pass++;else begin corrected_fail++;$display("corrected check fails: %0s",what);end end
   else begin if(ok)control_pass++;else begin control_fail++;$display("control check fails: %0s",what);end end
  end
 endtask
 task automatic access(input [15:0] port,input word,input write,input debug,input [15:0] data);
  begin
   @(negedge clk);req_valid=1;req_port=port;req_word=word;req_write=write;req_debug=debug;req_wdata=data;rsp_ready=1;
   @(posedge clk);#1;req_valid=0;
   rd=rsp_rdata;er=rsp_error;upd=map_update;all=map_all;uslot=map_slot;
  end
 endtask
 task automatic wr8(input [15:0] port,input [7:0] data);access(port,0,1,0,{8'h00,data});endtask
 task automatic wr16(input [15:0] port,input [15:0] data);access(port,1,1,0,data);endtask
 task automatic rd8(input [15:0] port);access(port,0,0,0,0);endtask
 task automatic rd16(input [15:0] port);access(port,1,0,0,0);endtask

 integer n,seed;
 initial begin
  repeat(2)@(negedge clk);reset=0;
  if(!BASELINE)begin
   // Reset: CR all 0 (p.5); its read shows the pins only.
   check(0,cr_raw_state==0,"CR is 0 after reset");
   rd8(16'h1ef);check(0,rd==pins,"CR read after reset = pins");
   // CR D7-D5 are software settings, read ORed with the pins (p.5-6).
   wr8(16'h1ef,8'he0);check(0,upd&&all,"CR write announces every slot");
   rd8(16'h1ef);check(1,rd==(8'he0|pins),"CR D7-D5 read back");
   check(1,cr_raw_state==8'he0,"CR keeps the written D7-D5");
   wr8(16'h1ef,8'h00);rd8(16'h1ef);check(0,rd==pins,"CR D7-D5 cleared");
   // D4-D0 plain R/W, D2 ORed with the inverse SPLSW (p.6-7).
   wr8(16'h1ef,8'h1f);rd8(16'h1ef);check(0,rd==(8'h1f|pins),"CR D4-D0 read back");
   wr8(16'h1ef,8'h00);
   // MAR is 8 bits R/W (p.3).
   wr8(16'h1ee,8'h5a);rd8(16'h1ee);check(0,rd==8'h5a&&mar_state==8'h5a,"MAR read back");
   // Auto-increment: 80h, 64 writes then 64 reads, the last step FFh->00h
   // clears D7 (p.3).
   wr8(16'h1ee,8'h80);
   for(n=0;n<64;n++)wr16(16'h1ec,16'h0200|n[9:0]);
   check(0,mar_state==8'hc0,"64 MR writes count 80h to C0h");
   for(n=0;n<63;n++)rd16(16'h1ec);
   check(0,mar_state==8'hff,"127 accesses reach FFh");
   rd16(16'h1ec);check(0,mar_state==8'h00,"FFh steps to 00h, D7 cleared");
   rd16(16'h1ec);check(0,mar_state==8'h00,"no increment with D7 = 0");
   // The 64 slots hold what was written: 32 standard, 32 alternate (p.2-3).
   wr8(16'h1ee,8'h05);rd16(16'h1ec);check(0,rd==16'hfe05,"standard slot 5");
   wr8(16'h1ee,8'h25);rd16(16'h1ec);check(0,rd==16'hfe25,"alternate slot 5");
   // MR word: 10 bits stored (p.5, SD9-SD0 p.13), D15-D10 read 1.
   wr8(16'h1ee,8'h07);wr16(16'h1ec,16'hffff);check(0,upd&&!all&&uslot==7,"MR write announces its slot");
   rd16(16'h1ec);check(0,rd==16'hffff,"MR word read sets D15-D10");
   map_read_slot=7;#1;check(1,map_read_data==16'h03ff,"MR keeps 10 bits");
   wr16(16'h1ec,16'h0155);rd16(16'h1ec);check(0,rd==16'hfd55,"MR word 155h");
   // Byte accesses to the MR: low byte read; a byte write sets D9-D8.
   rd8(16'h1ec);check(0,rd==16'h0055,"MR byte read");
   wr8(16'h1ec,8'h12);#1;check(0,map_read_data[9:0]==10'h312,"MR byte write sets D9-D8");
   // 1EDh and word accesses to 1EEh/1EFh change nothing and read ones.
   rd8(16'h1ed);check(0,rd==16'h00ff,"1EDh reads FFh");
   wr8(16'h1ed,8'h00);check(0,!upd&&mar_state==8'h07,"1EDh write ignored");
   rd16(16'h1ee);check(0,rd==16'hffff,"word read of 1EEh");
   cr_saved=cr_raw_state;wr16(16'h1ef,16'hffff);check(0,cr_raw_state==cr_saved&&!upd,"word write of 1EFh ignored");
   // Debug: a read does not step the MAR, a write is refused.
   wr8(16'h1ee,8'h80);access(16'h1ec,1,0,1,0);check(0,mar_state==8'h80&&er==0,"debug read does not step");
   access(16'h1ee,0,1,1,16'h0011);check(0,er==2&&mar_state==8'h80,"debug write refused");
   // Not owned.
   access(16'h1eb,0,0,0,0);check(0,er==1&&rd==0,"1EBh not owned");
   access(16'h1f0,0,1,0,0);check(0,er==1,"1F0h not owned");
   // Writes return 0.
   wr8(16'h1ee,8'h00);check(0,rd==0&&er==0,"write returns 0");
   // Reset clears MAR and CR.
   wr8(16'h1ef,8'h5e);@(negedge clk);reset=1;@(negedge clk);reset=0;
   check(0,mar_state==0&&cr_raw_state==0,"reset clears MAR and CR");
   $display("RESULT corrected %0d/%0d control %0d/%0d",corrected_pass,corrected_pass+corrected_fail,
    control_pass,control_pass+control_fail);
   if(corrected_fail||control_fail)$display("FAIL gc103 registers");
   else $display("PASS gc103 registers: %0d corrected and %0d control checks",corrected_pass,control_pass);
  end else begin
   seed=SEED;n=$urandom(seed);
   for(clocks=0;clocks<CYCLES;clocks++)begin
    @(negedge clk);
    reset=($urandom%5000)==0;
    req_valid=$urandom%2;rsp_ready=($urandom%4)!=0;
    req_write=$urandom%2;req_word=$urandom%3==0;req_debug=$urandom%16==0;
    req_port=16'h1e8+($urandom%10);
    if($urandom%4==0)req_port=16'h1ee;
    req_wdata=$urandom;
    if(req_port==16'h1ee&&$urandom%2)req_wdata[7]=1;
    map_read_slot=$urandom;
    if(req_valid&&req_ready)accesses++;
   end
   $display("RESULT lockstep %0d clocks %0d accesses, clocks with a difference: unexplained %0d cr_bits %0d pin_mask %0d map_width %0d",
    clocks,accesses,unexplained,cr_bits,pin_mask,map_width);
   if(unexplained)$display("FAIL gc103 lockstep");
   else $display("PASS gc103 lockstep: %0d clocks, %0d accesses",clocks,accesses);
  end
  $finish;
 end

 generate if(BASELINE)begin:base
  wire b_req_ready,b_rsp_valid,b_map_update,b_map_all;
  wire [15:0] b_rsp_rdata,b_map_read_data;wire [1:0] b_rsp_error;wire [5:0] b_map_slot;
  wire [7:0] b_mar,b_cr_raw,b_cr_rb;
  palim_gc103_regs_base #(.LEGACY_RAM_STRAPS(STRAPS)) model(.ram_straps(8'h00),.clk(clk),.reset(reset),
   .req_valid(req_valid),.req_ready(b_req_ready),.req_write(req_write),.req_word(req_word),.req_debug(req_debug),
   .req_port(req_port),.req_wdata(req_wdata),.rsp_valid(b_rsp_valid),.rsp_ready(rsp_ready),.rsp_rdata(b_rsp_rdata),
   .rsp_error(b_rsp_error),.map_update(b_map_update),.map_all(b_map_all),.map_slot(b_map_slot),.mar_state(b_mar),
   .cr_raw_state(b_cr_raw),.cr_readback(b_cr_rb),.map_read_slot(map_read_slot),.map_read_data(b_map_read_data));
  // What the previous revision shows for the CR the current one holds (it
  // stored the pins into the CR on a write).
  wire [7:0] old_view=(cr_raw_state&8'h1f)|STRAPS;
  reg cr_read=0,cr_written=0;reg [7:0] cr_before=0;
  always @(posedge clk)begin
   if(reset)cr_written<=0;
   else if(req_valid&&req_ready&&req_write&&!req_word&&!req_debug&&req_port==16'h1ef)cr_written<=1;
   // The response of a CR read stays until it is taken.
   if(req_valid&&req_ready&&!reset)begin
    cr_read<=!req_write&&!req_word&&req_port==16'h1ef;cr_before<=cr_raw_state;
   end
  end
  always @(negedge clk)if(!reset)begin
   if(b_req_ready!==req_ready||b_rsp_valid!==rsp_valid||b_rsp_error!==rsp_error||b_map_update!==map_update||
      b_map_all!==map_all||b_map_slot!==map_slot||b_mar!==mar_state)unexplained++;
   if(b_map_read_data[9:0]!==map_read_data[9:0]||map_read_data[15:10]!==0)unexplained++;
   else if(b_map_read_data!==map_read_data)map_width++;
   if(b_cr_raw!==(cr_written?old_view:8'h00)||b_cr_rb!==old_view)unexplained++;
   else if(cr_raw_state[7:5]!=0&&b_cr_rb!==cr_readback)cr_bits++;
   else if(b_cr_rb!==cr_readback)pin_mask++;
   if(b_rsp_rdata!==rsp_rdata)begin
    if(cr_read&&b_rsp_rdata=={8'h00,(cr_before&8'h1f)|STRAPS}&&rsp_rdata=={8'h00,cr_before|pins})cr_bits++;
    else unexplained++;
   end
  end
 end endgenerate
endmodule
