// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// palim_ht113 against the Headland documents (HT18 rev.2 9/91, GC103 07-89)
// and against what BIOS PCS386SX REL-1.14 does with it.
//
// The bench holds the board around the chip: four DRAM banks fitted per POP
// (2 bits a bank, bank 0 lowest: 0 none, 1 256K DRAM = 512 KiB, 2 1M DRAM =
// 2 MiB; 256K chips do not see A20-A19), a 128 KiB ROM at E0000h-FFFFFh and
// an AT bus with nothing on it (reads FFFFh). It then replays, access by
// access and in the BIOS order, the REL-1.14 routines that program the chip:
//  F000:04F0-073A  map clear, DRAM type and bank probe, CR3/CR1/CR0/CR4/CR2;
//  F000:07F8-081D  EMS reservation (CR3 less the EMS size, CR0 D2), when
//                  EMS_KB is not 0;
//  F000:073B-076D  end of POST: CR1 OR 38h; port 1E0h when the CR4 value
//                  the BIOS keeps has a non-zero high nibble;
//  F000:093A-0961  shadow of F000 (08AB) and E000 (082F) per CMOS 2Dh =
//                  SHADOW: 64 KiB copied from the ROM through the map window
//                  at 80000h, then CR0 D4/D3, and CR0 AND F9h/FDh.
// The probe results (CL, CMOS 36h, CR0-CR4) must be what the fitted DRAM
// gives, and the memory map afterwards must hold: every linear 16 KiB block
// on its own DRAM, the ROM or the shadow copy at E0000h-FFFFFh and its
// FE0000h alias, nothing at A0000h-DFFFFh, EMS translation, wait states.
// REGTEST=1 adds the register checks and the reset state.
module ht113_tb;
 parameter [7:0] POP=8'h05;
 parameter [1:0] SHADOW=2'b11;
 parameter integer EMS_KB=0;
 parameter REGTEST=0;
 reg clk=0,reset=1,req_valid=0,req_write=0,req_word=0,req_debug=0,rsp_ready=1;
 reg [15:0] req_port=0,req_wdata=0;
 reg [23:0] mem_addr=0;reg mem_write=0,mem_master=0,mem_start=0,refresh=0;
 wire req_ready,rsp_valid,io16,mem_local,mem_romcs,mem_ems,mem_shadow,mem_zero_wait;
 wire [15:0] rsp_rdata;wire [1:0] rsp_error,mem_wait_states;wire [3:0] mem_ras,cr4_state;
 wire [20:0] mem_dram_addr;
 wire [7:0] cr0_state,cr1_state,cr2_state,cr3_state,cri_state,mar_state;
 palim_ht113 dut(.clk(clk),.reset(reset),.req_valid(req_valid),.req_ready(req_ready),.req_write(req_write),
  .req_word(req_word),.req_debug(req_debug),.req_port(req_port),.req_wdata(req_wdata),.rsp_valid(rsp_valid),
  .rsp_ready(rsp_ready),.rsp_rdata(rsp_rdata),.rsp_error(rsp_error),.io16(io16),.mem_addr(mem_addr),
  .mem_write(mem_write),.mem_master(mem_master),.mem_start(mem_start),.refresh(refresh),.mem_local(mem_local),
  .mem_ras(mem_ras),.mem_dram_addr(mem_dram_addr),.mem_romcs(mem_romcs),.mem_ems(mem_ems),.mem_shadow(mem_shadow),
  .mem_zero_wait(mem_zero_wait),.mem_wait_states(mem_wait_states),.cr0_state(cr0_state),.cr1_state(cr1_state),
  .cr2_state(cr2_state),.cr3_state(cr3_state),.cr4_state(cr4_state),.cri_state(cri_state),.mar_state(mar_state));
 always #5 clk=!clk;

 integer pass=0,fail=0;
 task automatic check(input ok,input [8*48-1:0] what);
  begin if(ok)pass++;else begin fail++;$display("check fails: %0s",what);end end
 endtask

 // ------------------------------------------------------------ the board
 bit [15:0] dram [0:4*1048576-1];
 bit [15:0] rom [0:65535];
 reg [15:0] rom_xor=0;              // changes the ROM after the shadow copy
 function automatic [1:0] fit(input integer b);fit=POP[2*b+:2];endfunction
 reg [15:0] rd,ior;reg [1:0] ioe;reg last_local,last_rom;reg [3:0] last_ras;reg [1:0] last_wait;reg last_zero;
 integer b;
 function automatic integer dram_index(input [3:0] ras,input [20:0] a);
  integer k,bank;
  begin
   bank=-1;for(k=0;k<4;k++)if(ras[k])bank=k;
   if(bank<0||fit(bank)==0)dram_index=-1;
   else if(fit(bank)==1)dram_index=bank*1048576+a[18:1];
   else dram_index=bank*1048576+a[20:1];
  end
 endfunction
 task automatic mem(input [23:0] a,input w,input [15:0] wd);
  integer k;
  begin
   @(negedge clk);mem_addr=a;mem_write=w;mem_start=1;#1;
   last_local=mem_local;last_rom=mem_romcs;last_ras=mem_ras;last_wait=mem_wait_states;last_zero=mem_zero_wait;
   rd=16'hffff;
   if(mem_local&&mem_ras!=0)begin
    k=dram_index(mem_ras,mem_dram_addr);
    if(k>=0)begin if(w)dram[k]=wd;else rd=dram[k];end
   end else if(mem_local&&mem_romcs)begin
    if(!w)rd=rom[a[16:1]]^rom_xor;
   end
   @(posedge clk);#1;mem_start=0;
  end
 endtask
 task automatic io(input [15:0] port,input word,input write,input debug,input [15:0] data);
  begin
   @(negedge clk);req_valid=1;req_port=port;req_word=word;req_write=write;req_debug=debug;req_wdata=data;rsp_ready=1;
   @(posedge clk);#1;req_valid=0;
   ioe=rsp_error;ior=rsp_error==1?(word?16'hffff:16'h00ff):rsp_rdata;    // nothing else answers: open bus
  end
 endtask
 task automatic outb(input [15:0] p,input [7:0] d);io(p,0,1,0,{8'h00,d});endtask
 task automatic outw(input [15:0] p,input [15:0] d);io(p,1,1,0,d);endtask
 task automatic inb(input [15:0] p,output [7:0] d);begin io(p,0,0,0,0);d=ior[7:0];end endtask

 // ------------------------------------------------- BIOS REL-1.14 replay
 reg [7:0] al,ah,bl,bh,cl,ch,cmos36,cr4_kept;
 // F000:076E / 0791: index to 1EDh, read it back, then 1EFh.
 task automatic cr_write(input [7:0] index,input [7:0] value);
  reg [7:0] back;
  begin outb(16'h1ed,index);inb(16'h1ed,back);if(back==index||index==0)outb(16'h1ef,value);end
 endtask
 task automatic cr_read(input [7:0] index,output [7:0] value);
  reg [7:0] back;
  begin outb(16'h1ed,index);inb(16'h1ed,back);if(back==index||index==0)inb(16'h1ef,value);else value=0;end
 endtask
 // F000:07B4: MAR = AL, then CX words BX, BX+1... to 1ECh.
 task automatic map_words(input [7:0] mar,input [15:0] first,input integer count);
  integer k;begin outb(16'h1ee,mar);for(k=0;k<count;k++)outw(16'h1ec,first+k[15:0]);end
 endtask
 task automatic bios_init;
  integer k;reg [15:0] w;
  begin
   outb(16'h1ee,8'h80);for(k=0;k<64;k++)outw(16'h1ec,16'h0000);                      // 04F7-050D
   outb(16'h1ed,8'h03);inb(16'h1ef,cl);                                               // 0514-051E
   outb(16'h1ed,8'h01);inb(16'h1ef,bl);                                               // 0526-0530
   outb(16'h1ed,8'h00);inb(16'h1ef,bh);outb(16'h1ef,bh&8'he7);bh=bh&8'he4;            // 0538-054E
   outb(16'h1ed,8'h00);outb(16'h1ef,8'h06);                                           // 0556-055C
   outb(16'h1ee,8'h80);outw(16'h1ec,16'h0230);outw(16'h1ec,16'h0210);                 // 056C-0577
   mem(24'h040000,1,0);mem(24'h044000,1,0);mem(24'h040000,1,16'haaaa);mem(24'h040002,1,0);
   mem(24'h044000,0,0);w=~rd;cl=8'h08;                                                // 0578-0597
   if(w!=16'h5555)begin bh=bh|8'h80;cl=8'h20;end                                      // 059E-05A1
   outb(16'h1ee,8'h80);outw(16'h1ec,16'h0280);                                        // 05A8-05AF
   mem(24'h040000,1,0);mem(24'h040000,1,16'haaaa);mem(24'h040002,1,0);
   mem(24'h040000,0,0);w=~rd;
   if(w==16'h5555)begin                                                               // 05C7
    bh=bh|8'h20;cl=cl<<1;                                                             // 05CF-05D2
    outb(16'h1ee,8'h80);outw(16'h1ec,16'h0330);outw(16'h1ec,16'h0310);                // 05D9-05E4
    mem(24'h040000,1,0);mem(24'h044000,1,0);mem(24'h040000,1,16'haaaa);mem(24'h040002,1,0);
    mem(24'h044000,0,0);w=~rd;
    k=1;
    if(w==16'h5555)begin                                                              // 0625
     cl=cl+8;ch=8;if(bh[7])bl=bl|8'h40;
    end else begin
     mem(24'h040000,0,0);
     if(rd!=16'haaaa)k=0;                                                             // 060F -> 0669
     else begin cl=cl+8'h20;ch=8'h20;if(!bh[7])bl=bl|8'h40;else bh=bh|8'h40;end
    end
    if(k)begin
     bh=(bh&8'h9f)|8'h40;                                                             // 0632-0635
     outb(16'h1ee,8'h00);outw(16'h1ec,16'h0380);                                      // 063D-0644
     mem(24'h040000,1,0);mem(24'h040000,1,16'haaaa);mem(24'h040002,1,0);
     mem(24'h040000,0,0);w=~rd;
     if(w==16'h5555)begin cl=cl+ch;bh=(bh&8'h9f)|8'h60;end                            // 0661-0666
    end
   end
   outb(16'h1ee,8'h80);outw(16'h1ec,16'h0000);outw(16'h1ec,16'h0000);                 // 066B-0677
   outb(16'h1ed,8'h03);cmos36=cl>>2;                                                  // 067D-06AA
   if(cl!=8)cl=cl+6;outb(16'h1ef,cl);                                                 // 06B2-06BC
   outb(16'h1ed,8'h01);outb(16'h1ef,bl);                                              // 06C8-06D4
   outb(16'h1ed,8'h00);outb(16'h1ef,bh&8'hf9);                                        // 06E0-06EE
   outb(16'h1ed,8'h04);inb(16'h1ef,cr4_kept);outb(16'h1ef,8'h02);                     // 06FA-0709
   outb(16'h1ed,8'h02);outb(16'h1ef,8'hdd);                                           // 0715-0721
  end
 endtask
 task automatic bios_ems(input integer kb);
  reg [7:0] v;
  begin
   if(kb!=0)begin
    cr_read(3,v);cr_write(3,v-kb[13:6]);                                              // 07FC-0807
    cr_read(0,v);cr_write(0,v|8'h04);                                                 // 080F-081A
   end
  end
 endtask
 task automatic bios_end_post;
  reg [7:0] v,p;
  begin
   outb(16'h1ed,8'h01);inb(16'h1ef,v);v=v|8'h38;                                      // 073B-074B
   if(cr4_kept[7:4]!=0)begin inb(16'h1e0,p);if(p[3:0]!=4'hf)v=v|8'h80;end             // 074D-0764
   outb(16'h1ef,v);                                                                   // 0766
  end
 endtask
 task automatic shadow_one(input [1:0] which,input [7:0] bit_on,input [15:0] ptr256,input [15:0] ptr1m,input [23:0] src);
  reg [7:0] v,top;integer k;
  begin
   cr_read(3,top);
   if(top!=8&&SHADOW[which])begin
    cr_read(0,v);
    if(!(v&bit_on))begin
     map_words(8'h90,v[7]?ptr1m:ptr256,4);                                            // 0858-0862
     cr_read(0,v);cr_write(0,v|8'h06);                                                // 0865-0871
     for(k=0;k<32768;k++)begin mem(src+2*k,0,0);mem(24'h080000+2*k,1,rd);end         // 0874-0882
     map_words(8'h90,16'h0000,4);                                                     // 0886-088A
     cr_read(0,v);cr_write(0,v|bit_on);                                               // 0890-089C
    end
   end
  end
 endtask
 task automatic bios_shadow;
  reg [7:0] v;
  begin
   cr_read(0,v);cr_write(0,v|8'h06);                                                  // 093A-0945
   shadow_one(0,8'h10,16'h029c,16'h023c,24'h0f0000);                                  // 08AB (CMOS 2Dh bit 0)
   shadow_one(1,8'h08,16'h0298,16'h0238,24'h0e0000);                                  // 082F (CMOS 2Dh bit 1)
   cr_read(0,v);cr_write(0,v&((v&8'h18)!=0?8'hfd:8'hf9));                             // 094E-0961
  end
 endtask

 // ----------------------------------------------------- expected results
 integer nbanks,units,k2,blk,errs;reg [7:0] e_cr0,e_cr1,e_cr3;reg mixed,shadow_done;
 reg [23:0] top,a,d;
 initial begin
  for(k2=0;k2<65536;k2++)rom[k2]=k2[15:0]*16'h9e37^16'h5a5a;
  nbanks=0;units=0;mixed=0;
  for(k2=0;k2<4;k2++)if(fit(k2)!=0)begin nbanks++;units+=fit(k2)==1?8:32;end
  if(nbanks>2&&fit(2)!=fit(0))mixed=1;
  e_cr3=units==8?8'h08:units[7:0]+8'h06;
  e_cr3=e_cr3-EMS_KB/64;
  shadow_done=SHADOW!=0&&units!=8;
  e_cr0={fit(0)==2,2'(nbanks-1),SHADOW[0]&&shadow_done,SHADOW[1]&&shadow_done,shadow_done,2'b00};
  e_cr1={1'b0,mixed,6'h38};

  repeat(2)@(negedge clk);reset=0;
  if(REGTEST)begin
   // Reset state: all registers 0 (HT18 pp.74-78, 83, 85); with CR3 = 0 no
   // linear DRAM (p.78): the BIOS warm-boot word at 0040:0072 floats.
   check(cr0_state==0&&cr1_state==0&&cr2_state==0&&cr3_state==0&&cr4_state==0&&mar_state==0&&cri_state==0,"reset state 0");
   mem(24'h000472,0,0);check(!last_local&&rd==16'hffff,"CR3 = 0: no linear DRAM");
   mem(24'h0f0000,0,0);check(last_local&&last_rom&&rd==rom[16'h8000],"ROM at F0000h after reset");
   mem(24'h0ffff0,0,0);check(last_rom,"ROM at FFFF0h");mem(24'hfffff0,0,0);check(last_rom&&rd==rom[16'hfff8],"ROM alias FFFFF0h");
   mem(24'h0e0000,0,0);check(last_rom,"ROM at E0000h");
   // CRI 8 bits R/W; CR0-CR3 8 bits, CR4 D3-D0 with the identification 0.
   outb(16'h1ed,8'h5a);inb(16'h1ed,al);check(al==8'h5a&&cri_state==8'h5a,"CRI read back");
   for(k2=0;k2<4;k2++)begin outb(16'h1ed,k2[7:0]);outb(16'h1ef,8'ha5^k2[7:0]);end
   for(k2=0;k2<4;k2++)begin outb(16'h1ed,k2[7:0]);inb(16'h1ef,al);check(al==(8'ha5^k2[7:0]),"CR0-CR3 read back");end
   outb(16'h1ed,8'h04);outb(16'h1ef,8'hff);inb(16'h1ef,al);check(al==8'h0f&&cr4_state==4'hf,"CR4 D3-D0, ID 0");
   for(k2=5;k2<8;k2++)begin outb(16'h1ed,k2[7:0]);outb(16'h1ef,8'hff);inb(16'h1ef,al);check(al==0,"CR5-CR7 read 0");end
   check(cr0_state==8'ha5&&cr1_state==8'ha4&&cr2_state==8'ha7&&cr3_state==8'ha6,"CR5-CR7 writes change nothing");
   outb(16'h1ed,8'h0b);inb(16'h1ef,al);check(al==8'ha6,"CRI uses D2-D0");
   io(16'h1ef,1,1,0,16'h0000);check(cr3_state==8'ha6,"word write of 1EFh ignored");
   io(16'h1ef,1,0,0,0);check(ior==16'hffff,"word read of 1EFh");
   io(16'h1ed,1,1,0,16'h0000);check(cri_state==8'h0b,"word write of 1EDh ignored");
   outb(16'h1ed,8'h00);outb(16'h1ef,8'h00);outb(16'h1ed,8'h03);outb(16'h1ef,8'h00);
   outb(16'h1ed,8'h01);outb(16'h1ef,8'h00);outb(16'h1ed,8'h02);outb(16'h1ef,8'h00);outb(16'h1ed,8'h04);outb(16'h1ef,8'h00);
   // MAR R/W; auto-increment 80h: 64 writes reach C0h, 64 reads 00h and stop
   // (GC103 p.3, HT18 p.83).
   outb(16'h1ee,8'h5a);inb(16'h1ee,al);check(al==8'h5a,"MAR read back");
   outb(16'h1ee,8'h80);for(k2=0;k2<64;k2++)outw(16'h1ec,16'h0200|k2[15:0]);
   check(mar_state==8'hc0,"64 MR writes: 80h to C0h");
   for(k2=0;k2<63;k2++)io(16'h1ec,1,0,0,0);check(mar_state==8'hff,"127 accesses: FFh");
   io(16'h1ec,1,0,0,0);check(mar_state==8'h00,"FFh to 00h clears D7");
   io(16'h1ec,1,0,0,0);check(mar_state==8'h00,"no step with D7 = 0");
   outb(16'h1ee,8'h05);io(16'h1ec,1,0,0,0);check(ior==16'hfe05,"standard slot 5, D15-D10 = 1");
   outb(16'h1ee,8'h25);io(16'h1ec,1,0,0,0);check(ior==16'hfe25,"alternate slot 5");
   io(16'h1ec,0,0,0,0);check(ior==16'h0025,"MR byte read");
   outb(16'h1ec,8'h12);io(16'h1ec,1,0,0,0);check(ior==16'hff12,"MR byte write sets D9-D8");
   check(io16,"1ECh is a 16-bit port");outb(16'h1ee,8'h00);check(!io16,"1EEh is an 8-bit port");
   outb(16'h1ee,8'h80);io(16'h1ec,1,0,1,0);check(mar_state==8'h80&&ioe==0,"debug MR read does not step");
   io(16'h1ee,0,1,1,16'h0011);check(ioe==2&&mar_state==8'h80,"debug write refused");
   io(16'h1e0,0,0,0,0);check(ioe==1,"1E0h not owned");io(16'h1eb,0,1,0,0);check(ioe==1,"1EBh not owned");
   io(16'h1f0,0,0,0,0);check(ioe==1,"1F0h not owned");
   @(negedge clk);reset=1;@(negedge clk);reset=0;
   check(cr0_state==0&&mar_state==0&&cri_state==0,"reset clears the registers");
   outb(16'h1ee,8'h05);io(16'h1ec,1,0,0,0);check(ior==16'hfc00,"reset clears the map");
  end

  // The REL-1.14 sequence.
  bios_init;
  $display("REPLAY init: CR3 value %02h CMOS36 %02h CR0 %02h CR1 %02h CR2 %02h CR3 %02h CR4 %01h (kept %02h)",
   cl,cmos36,cr0_state,cr1_state,cr2_state,cr3_state,cr4_state,cr4_kept);
  check(cmos36==units/4,"CMOS 36h = DRAM fitted");
  check(cr3_state==(units==8?8'h08:units[7:0]+8'h06),"CR3 after the probe");
  check(cr0_state=={fit(0)==2,2'(nbanks-1),5'b00000},"CR0 after the probe");
  check(cr1_state=={1'b0,mixed,6'h00},"CR1 after the probe");
  check(cr2_state==8'hdd&&cr4_state==4'h2&&cr4_kept==8'h00,"CR2 DDh, CR4 02h");
  bios_ems(EMS_KB);
  bios_end_post;
  check(cr1_state==e_cr1,"CR1 end of POST");
  bios_shadow;
  $display("REPLAY final: CR0 %02h CR1 %02h CR2 %02h CR3 %02h CR4 %01h MAR %02h",
   cr0_state,cr1_state,cr2_state,cr3_state,cr4_state,mar_state);
  check(cr0_state==e_cr0&&cr3_state==e_cr3,"CR0 and CR3 at the end");

  // Memory map after POST. Linear blocks: below 640 KiB and from 1 MiB to
  // CR3 x 64 KiB, each 16 KiB block its own DRAM (relocated 384 KiB when
  // CR0 D2 = 0); with D2 = 1 the DRAM above 1 MiB is that address itself.
  top={cr3_state,16'h0000};errs=0;
  for(a=0;a<top;a=a+24'h4000)if(a<24'h0a0000||a>=24'h100000)begin
   mem(a,1,a[23:8]^16'h3c3c);mem(a+24'h3ffe,1,a[23:8]^16'hc3c3);
  end
  for(a=0;a<top;a=a+24'h4000)if(a<24'h0a0000||a>=24'h100000)begin
   d=(a<24'h100000||cr0_state[2])?a:a-24'h060000;
   mem(a,0,0);
   if(!last_local)errs++;
   else if(d<24'(units)*24'h10000)begin
    if(rd!=(a[23:8]^16'h3c3c))errs++;
    mem(a+24'h3ffe,0,0);if(rd!=(a[23:8]^16'hc3c3))errs++;
   end else if(rd!=16'hffff)errs++;                                   // beyond the fitted DRAM
  end
  check(errs==0,"linear DRAM blocks distinct and fitted");
  mem(top,0,0);check(!last_local&&rd==16'hffff,"CR3 x 64K and up: AT bus");
  mem(24'h0a0000,0,0);check(!last_local,"A0000h: AT bus");mem(24'h0bfffe,0,0);check(!last_local,"BFFFEh: AT bus");
  mem(24'h0c0000,0,0);check(!last_local,"C0000h: AT bus");mem(24'h0dfffe,0,0);check(!last_local,"DFFFEh: AT bus");
  // Shadow: reads from the copy, the ROM select off, the DRAM read only, the
  // copy also at FE0000h-FFFFFFh.
  rom_xor=16'hffff;
  for(k2=0;k2<2;k2++)begin
   a=k2?24'h0f0000:24'h0e0000;
   if(cr0_state[k2?4:3])begin
    mem(a+24'h1234,0,0);check(last_local&&!last_rom&&last_ras!=0&&rd==rom[a[16:1]+16'h091a],"shadow read from DRAM");
    mem(a+24'hfffe,0,0);check(rd==rom[a[16:1]+16'h7fff],"shadow last word");
    mem(a+24'hf00000+24'h0010,0,0);check(!last_rom&&rd==rom[a[16:1]+16'h0008],"shadow alias 15 MiB up");
    mem(a+24'h1234,1,16'h0000);check(!last_local,"shadow write not claimed");
    mem(a+24'h1234,0,0);check(rd==rom[a[16:1]+16'h091a],"shadow DRAM read only");
   end else begin
    mem(a+24'h1234,0,0);check(last_rom&&rd==(rom[a[16:1]+16'h091a]^16'hffff),"ROM read");
   end
  end
  rom_xor=0;
  // EMS: the reserved DRAM through the frame, both contexts (HT18 pp.81-85).
  if(EMS_KB!=0)begin
   map_words(8'h80,16'h0200|(fit(0)==2?16'h0028:16'h0088),4);                         // 40000h -> DRAM A0000h
   map_words(8'h98,16'h0200|(fit(0)==2?16'h002c:16'h008c),1);                         // C0000h -> DRAM B0000h
   map_words(8'ha0,16'h0200|(fit(0)==2?16'h0030:16'h0090),1);                         // alternate 40000h -> C0000h
   cr_read(0,al);cr_write(0,al|8'h02);
   mem(24'h040000,1,16'h1111);check(last_local&&last_ras!=0,"EMS page 0 claimed");
   mem(24'h0c0000,1,16'h2222);check(last_local,"EMS page 24 claimed");
   mem(24'h044000,0,0);check(last_local&&last_ras!=0,"EMS page 1 mapped");
   cr_write(0,al|8'h03);mem(24'h040000,0,0);check(rd!=16'h1111,"alternate context");
   mem(24'h040000,1,16'h3333);cr_write(0,al|8'h02);mem(24'h040000,0,0);check(rd==16'h1111,"standard context kept");
   mem(24'h0c0000,0,0);check(rd==16'h2222,"page 24");
   mem(24'h050000,0,0);check(last_local&&!mem_ems&&rd==(16'h0500^16'h3c3c),"unmapped page linear");
   cr_write(0,al);mem(24'h0c0000,0,0);check(!last_local,"global EMS off");
   mem(24'h040000,0,0);check(rd!=16'h1111,"no translation with D1 = 0");
  end
  // Wait states (HT18 p.63, p.77). DDh without page mode: 1.
  mem(24'h000100,0,0);check(last_wait==1&&!last_zero,"CR2 DDh, no page mode: 1 ws");
  mem(24'h0f0000,0,0);check(!last_zero,"ROM/AT not zero wait");
  cr_write(2,8'hfd);mem(24'h000100,0,0);check(last_wait==0&&last_zero,"CR2 D5 = 1: 0 ws");
  cr_write(2,8'hdd);cr_read(1,al);cr_write(1,al|8'h80);
  mem(24'h000100,0,0);check(last_wait==1,"page mode, bank idle: 1 ws");
  mem(24'h000102,0,0);check(last_wait==0&&last_zero,"page hit, D4 = 1: 0 ws");
  mem(24'h020000,0,0);check(last_wait==2,"page miss: 2 ws");
  mem(24'h020004,0,0);check(last_wait==0,"new page hit");
  cr_write(2,8'hcd);mem(24'h020006,0,0);check(last_wait==1,"page hit, D4 = 0: 1 ws");
  mem_master=1;mem(24'h020006,0,0);check(last_wait==1,"master: no page mode");mem_master=0;
  cr_write(2,8'hdd);@(negedge clk);refresh=1;@(negedge clk);refresh=0;
  mem(24'h020006,0,0);check(last_wait==1,"refresh closes the page");
  cr_write(1,al);
  $display("RESULT %0d/%0d",pass,pass+fail);
  if(fail)$display("FAIL ht113 POP %02h SHADOW %0d EMS %0d",POP,SHADOW,EMS_KB);
  else $display("PASS ht113 POP %02h SHADOW %0d EMS %0d: %0d checks",POP,SHADOW,EMS_KB,pass);
  $finish;
 end
endmodule
