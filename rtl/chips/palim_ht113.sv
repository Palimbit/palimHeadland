// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// Headland HT113 (GC113 in the G2 numbering): DRAM, EMS 4.0, shadow and ROM
// controller of a 386SX board with the HT101SX and an HT102 data buffer.
//
// No HT113 data sheet is known. The GC103 data sheet (07-89, preliminary)
// lists two of its pins as "reserved for IOCHRDY on the GC113" and "reserved
// for 1MMIX on the GC113" (p.14), so the GC113 is read as the GC103 die with
// those two pins; the GC103 already takes a 386SX through its MODE pin
// (p.12). The register layout follows the Headland HT18 80386SX data sheet
// (751-0100-01 rev.2, 9/91, PDF pp.74-85), which uses the same EMS map and
// adds the indexed control registers that the GC103 lacks. Where the two
// documents disagree the module does what BIOS PCS386SX REL-1.14 needs.
//
// I/O registers (byte accesses unless noted; other ports are not owned):
//  - 1ECh MR, map register, 64 x 10 bits (GC103 p.5, HT18 p.85): D9 map
//    enable, D8-D7 bank (RAS0-RAS3), D6-D0 translated A20-A14. Word
//    accesses carry all ten bits; the chip has data pins SD9-SD0 only
//    (GC103 p.13), so a word read returns D15-D10 as 1, a byte read the low
//    byte, and a byte write takes D9-D8 as 1. Reset state 0 (HT18 p.85).
//  - 1EDh CRI, control register index, 8 bits R/W, D2-D0 select (HT18 p.74).
//  - 1EEh MAR, map address register, 8 bits R/W (GC103 p.3, HT18 p.83): D5-D0
//    address the MR on I/O cycles (D5 context, D4-D0 page). With D7 = 1 each
//    read or write of the MR increments D7-D0 as one 8-bit count; the step
//    from FFh to 00h clears D7 and ends the increments.
//  - 1EFh CDP, data of the control register that CRI selects (HT18 pp.74-78):
//    CR0 R/W: D7 DRAM type of banks 0-1 (1 = 1M), D6-D5 bank count - 1,
//      D4/D3 shadow F0000h/E0000h (1 = shadow active), D2 384K not
//      relocated, D1 global EMS, D0 context of memory cycles.
//    CR1 R/W: D7 page mode, D6 banks 2-3 of the other DRAM type, D5-D3 RAS
//      precharge, D2-D0 RAS time-out.
//    CR2 R/W: D5 zero wait states without page mode, D4 zero wait states on
//      a page hit, D3-D0 CAS timing, D7-D6 reserved.
//    CR3 R/W: top of system board memory in 64 KiB units, A23-A16.
//    CR4: D3-D0 R/W (D0 ROM select off at E0000h-EFFFFh, D1 interleave,
//      D2 coprocessor present, D3 I/O speed); D7-D4 chip identification,
//      read as 0.
//    Indices 5-7 change nothing and read 00h.
// Word accesses to 1EDh-1EFh change nothing and read all ones.
//
// Memory decode, from the address of the cycle (A23-A0 after the A20 gate of
// the data buffer; this chip has no A20 gate pin):
//  - EMS: with CR0 D1 = 1, a page of 40000h-9FFFFh or C0000h-DFFFFh whose MR
//    entry (context CR0 D0, page per HT18 p.84) has D9 = 1 goes to the bank
//    and A20-A14 of that entry, whatever the bank count (HT18 pp.81-82, 85).
//  - Shadow: reads of E0000h-EFFFFh and FE0000h-FEFFFFh with CR0 D3 = 1, and
//    of F0000h-FFFFFFh and FF0000h-FFFFFFh with CR0 D4 = 1, go to the DRAM
//    that the GC103 shadow pointers name (p.6: 0298h-029Fh with 256K DRAM,
//    0238h-023Fh with 1M DRAM, the first four for E0000h): bank 1 from
//    60000h with 256K DRAM, bank 0 from E0000h with 1M DRAM, which is the
//    DRAM that would sit at E0000h-FFFFFh (HT18 p.75). The ROM select is
//    off there and the DRAM is read only: writes are not claimed.
//  - ROM: LCSROM for E0000h-FFFFFh and FE0000h-FFFFFFh when not shadowed;
//    CR4 D0 = 1 takes E0000h-EFFFFh and FE0000h-FEFFFFh out (HT18 pp.78, 86).
//  - Linear DRAM below CR3 x 64 KiB, outside A0000h-FFFFFh (HT18 pp.78, 80):
//    below 1 MiB the address itself; above it the address less 384 KiB when
//    CR0 D2 = 0 (the DRAM of A0000h-FFFFFh moved above 1 MiB), the address
//    itself when D2 = 1 (HT18 p.75, p.87). The banks follow one another:
//    512 KiB each for 256K DRAM, 2 MiB for 1M DRAM, CR0 D6-D5 + 1 of them.
//    With CR3 = 0 no linear DRAM is decoded.
//  - Everything else, and every write that is not claimed, is left to the AT
//    bus.
// mem_ras selects the bank and mem_dram_addr is the address in the bank
// (A20-A0); 256K DRAM sees A18-A0 of it. A bank that is selected but not
// fitted answers nothing.
//
// Wait states (/0WSOUT, GC103 p.14; HT18 p.63, p.77): without page mode, or
// on DMA and bus-master cycles, CR2 D5 = 1 gives 0 wait states and D5 = 0
// one. With CR1 D7 = 1 a hit on the open DRAM page takes CR2 D4 ? 0 : 1, a
// bank with no open page one and a page miss two. The page is the DRAM row:
// A18-A10 of the bank address with 256K DRAM, A20-A11 with 1M DRAM.
// mem_start marks the start of each memory cycle, refresh a refresh cycle
// (it closes every page). ROM and AT bus cycles are timed by the system
// controller; mem_zero_wait is 0 for them.
//
// reset is the system RESET (GC103 /RESET from the system controller), not
// the CPU reset of the keyboard controller or a shutdown cycle.
// req_debug marks an observation that must not change state: a debug read of
// the MR does not increment the MAR, and a debug write is refused.
// rsp_error: 0 done, 1 port not owned, 2 debug write refused.
module palim_ht113 (
    input  logic clk,
    input  logic reset,
    input  logic req_valid,
    output logic req_ready,
    input  logic req_write,
    input  logic req_word,
    input  logic req_debug,
    input  logic [15:0] req_port,
    input  logic [15:0] req_wdata,
    output logic rsp_valid,
    input  logic rsp_ready,
    output logic [15:0] rsp_rdata,
    output logic [1:0] rsp_error,
    output logic io16,
    input  logic [23:0] mem_addr,
    input  logic mem_write,
    input  logic mem_master,
    input  logic mem_start,
    input  logic refresh,
    output logic mem_local,
    output logic [3:0] mem_ras,
    output logic [20:0] mem_dram_addr,
    output logic mem_romcs,
    output logic mem_ems,
    output logic mem_shadow,
    output logic mem_zero_wait,
    output logic [1:0] mem_wait_states,
    output logic [7:0] cr0_state,
    output logic [7:0] cr1_state,
    output logic [7:0] cr2_state,
    output logic [7:0] cr3_state,
    output logic [3:0] cr4_state,
    output logic [7:0] cri_state,
    output logic [7:0] mar_state
);
    localparam logic [15:0] MR = 16'h01ec, CRI = 16'h01ed, MAR = 16'h01ee, CDP = 16'h01ef;

    // ---------------------------------------------------------------- I/O
    logic [9:0] map [0:63];
    integer i;
    wire owned = req_port >= MR && req_port <= CDP;
    wire accept = req_valid && req_ready;
    wire step = mar_state[7];
    wire [5:0] io_slot = mar_state[5:0];
    // SD15-SD10 are not pins of the chip.
    wire unused_data = &{1'b0, req_wdata[15:10]};

    assign req_ready = !reset && (!rsp_valid || rsp_ready);
    assign io16 = req_port == MR;

    function automatic logic [7:0] control_read(input logic [2:0] index);
        case (index)
            3'd0: control_read = cr0_state;
            3'd1: control_read = cr1_state;
            3'd2: control_read = cr2_state;
            3'd3: control_read = cr3_state;
            3'd4: control_read = {4'h0, cr4_state};
            default: control_read = 8'h00;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (reset) begin
            rsp_valid <= 1'b0;
            rsp_rdata <= 16'h0000;
            rsp_error <= 2'd0;
            mar_state <= 8'h00;
            cri_state <= 8'h00;
            cr0_state <= 8'h00;
            cr1_state <= 8'h00;
            cr2_state <= 8'h00;
            cr3_state <= 8'h00;
            cr4_state <= 4'h0;
            for (i = 0; i < 64; i = i + 1) map[i] <= 10'h000;
        end else begin
            if (rsp_valid && rsp_ready) rsp_valid <= 1'b0;
            if (accept) begin
                rsp_valid <= 1'b1;
                rsp_error <= 2'd0;
                rsp_rdata <= 16'h0000;
                if (!owned) begin
                    rsp_error <= 2'd1;
                end else if (req_debug && req_write) begin
                    rsp_error <= 2'd2;
                end else if (req_port == MR) begin
                    if (req_write) map[io_slot] <= req_word ? req_wdata[9:0] : {2'b11, req_wdata[7:0]};
                    else rsp_rdata <= req_word ? {6'h3f, map[io_slot]} : {8'h00, map[io_slot][7:0]};
                    if (step && !req_debug) mar_state <= mar_state + 8'd1;
                end else if (req_word) begin
                    if (!req_write) rsp_rdata <= 16'hffff;
                end else if (req_write) begin
                    if (req_port == CRI) cri_state <= req_wdata[7:0];
                    else if (req_port == MAR) mar_state <= req_wdata[7:0];
                    else begin
                        case (cri_state[2:0])
                            3'd0: cr0_state <= req_wdata[7:0];
                            3'd1: cr1_state <= req_wdata[7:0];
                            3'd2: cr2_state <= req_wdata[7:0];
                            3'd3: cr3_state <= req_wdata[7:0];
                            3'd4: cr4_state <= req_wdata[3:0];
                            default: ;
                        endcase
                    end
                end else begin
                    if (req_port == CRI) rsp_rdata <= {8'h00, cri_state};
                    else if (req_port == MAR) rsp_rdata <= {8'h00, mar_state};
                    else rsp_rdata <= {8'h00, control_read(cri_state[2:0])};
                end
            end
        end
    end

    // ------------------------------------------------------- memory decode
    wire type_a = cr0_state[7];                    // banks 0-1: 1 = 1M DRAM
    wire type_b = cr0_state[7] ^ cr1_state[6];     // banks 2-3
    wire [1:0] bank_count = cr0_state[6:5];        // banks - 1
    wire [23:0] size_a = type_a ? 24'h200000 : 24'h080000;
    wire [23:0] size_b = type_b ? 24'h200000 : 24'h080000;
    wire [23:0] base2 = size_a + size_a;
    wire [23:0] base3 = base2 + size_b;
    wire [23:0] end3 = base3 + size_b;

    // EMS page frame (HT18 p.84): 40000h-7FFFFh pages 0-15, 80000h-9FFFFh
    // pages 16-23, C0000h-DFFFFh pages 24-31.
    wire low_meg = mem_addr[23:20] == 4'h0;
    wire ems_frame = low_meg && (mem_addr[19:18] == 2'b01 || (mem_addr[19] && !mem_addr[17]));
    wire [4:0] ems_page = mem_addr[19] ? {1'b1, mem_addr[18], mem_addr[16:14]} : {1'b0, mem_addr[17:14]};
    wire [9:0] ems_entry = map[{cr0_state[0], ems_page}];
    wire ems_hit = ems_frame && cr0_state[1] && ems_entry[9];

    wire seg_e = (low_meg && mem_addr[19:16] == 4'he) || mem_addr[23:16] == 8'hfe;
    wire seg_f = (low_meg && mem_addr[19:16] == 4'hf) || mem_addr[23:16] == 8'hff;
    wire shadow_on = (seg_e && cr0_state[3]) || (seg_f && cr0_state[4]);
    wire shadow_hit = shadow_on && !mem_write;
    wire rom_hit = (seg_f || (seg_e && !cr4_state[0])) && !shadow_on;

    wire in_hole = low_meg && mem_addr[19:17] >= 3'b101;    // A0000h-FFFFFh
    wire below_top = mem_addr[23:16] < cr3_state;
    wire linear_hit = below_top && !in_hole && !seg_e && !seg_f;
    wire [23:0] linear = (!low_meg && !cr0_state[2]) ? mem_addr - 24'h060000 : mem_addr;

    logic [1:0] linear_bank;
    logic linear_fitted;
    logic [23:0] linear_offset;
    always_comb begin
        linear_bank = 2'd0;
        linear_fitted = 1'b0;
        linear_offset = linear;
        if (linear < size_a) begin
            linear_fitted = 1'b1;
        end else if (linear < base2) begin
            linear_bank = 2'd1;
            linear_fitted = bank_count >= 2'd1;
            linear_offset = linear - size_a;
        end else if (linear < base3) begin
            linear_bank = 2'd2;
            linear_fitted = bank_count >= 2'd2;
            linear_offset = linear - base2;
        end else if (linear < end3) begin
            linear_bank = 2'd3;
            linear_fitted = bank_count == 2'd3;
            linear_offset = linear - base3;
        end
    end

    logic [1:0] sel_bank;
    logic sel_any;
    always_comb begin
        sel_bank = 2'd0;
        sel_any = 1'b0;
        mem_dram_addr = 21'h000000;
        if (ems_hit) begin
            sel_bank = ems_entry[8:7];
            sel_any = 1'b1;
            mem_dram_addr = {ems_entry[6:0], mem_addr[13:0]};
        end else if (shadow_hit) begin
            sel_bank = type_a ? 2'd0 : 2'd1;
            sel_any = 1'b1;
            mem_dram_addr = {type_a ? 4'b0111 : 4'b0011, mem_addr[16:0]};
        end else if (linear_hit) begin
            sel_bank = linear_bank;
            sel_any = linear_fitted;
            mem_dram_addr = linear_offset[20:0];
        end
    end

    assign mem_ras = sel_any ? 4'b0001 << sel_bank : 4'b0000;
    assign mem_romcs = rom_hit && !ems_hit;
    assign mem_local = ems_hit || shadow_hit || linear_hit || rom_hit;
    assign mem_ems = ems_hit;
    assign mem_shadow = shadow_hit;
    wire unused_linear = &{1'b0, linear_offset[23:21]};

    // --------------------------------------------------------- wait states
    logic [3:0] page_open;
    logic [9:0] page_row [0:3];
    wire bank_1m = sel_bank[1] ? type_b : type_a;
    wire [9:0] row = bank_1m ? mem_dram_addr[20:11] : {1'b0, mem_dram_addr[18:10]};
    wire page_mode = cr1_state[7] && !mem_master;
    wire dram_cycle = sel_any && mem_local;
    wire page_hit = page_open[sel_bank] && page_row[sel_bank] == row;

    always_comb begin
        if (!page_mode) mem_wait_states = cr2_state[5] ? 2'd0 : 2'd1;
        else if (page_hit) mem_wait_states = cr2_state[4] ? 2'd0 : 2'd1;
        else if (!page_open[sel_bank]) mem_wait_states = 2'd1;
        else mem_wait_states = 2'd2;
    end
    assign mem_zero_wait = dram_cycle && mem_wait_states == 2'd0;

    always_ff @(posedge clk) begin
        if (reset || refresh || !cr1_state[7]) begin
            page_open <= 4'b0000;
        end else if (mem_start && dram_cycle && page_mode) begin
            page_open[sel_bank] <= 1'b1;
            page_row[sel_bank] <= row;
        end
    end
endmodule
