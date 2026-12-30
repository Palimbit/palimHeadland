// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// Memory decode of the Headland HT101A (G2 GC101) for one access, selected by
// RSEL2..0 (GC101/GC102 data sheet p.9 and p.21). RSEL2 high: 1M-bit DRAM,
// 2 MiB banks; low: 256K-bit DRAM, 512 KiB banks. RSEL1,0 with RSEL2:
//   000 0-256K            100 0-512K
//   001 0-512K            101 0-640K
//   010 0-640K            110 0-640K, 1M-2.384M
//   011 0-640K, 1M-1.384M 111 0-640K, 1M-4.384M
// Memory above 640K of the DRAM appears from 1M, so the 384K under the ROM
// and adapter space is not lost. A DRAM address in a bank that is not fitted
// reads as open bus. 256K-deep chips decoded as 1M-bit DRAM repeat every
// 128 KiB. The data sheet does not give the row/column multiplex: the period
// is inferred, the longest that makes 60000h and 80000h meet, the two
// addresses a BIOS memory test compares to detect this case (README).
// 1M-deep chips decoded as 256K-bit DRAM hold a
// 512 KiB bank. ROM is at E0000h-FFFFFh and FE0000h-FFFFFFh; every other
// address is on the expansion bus. address is the access address after the
// A20 gate. No timing claim.
// route_offset of RAM is the backing-store offset of the DRAM location: from
// 640K the locations are rotated by 384 KiB within the fitted size, so memory
// relocated to 1 MiB and up keeps its CPU address as its offset up to the
// fitted size and every offset stays below it.
module palim_ht101a_rsel_decode (
    input logic [7:0] route_address_high, // route_address[31:24]: must be 0
    input logic [23:0] address,
    input logic [1:0] route_requester, // 0 CPU, 1 DMA, 2 ISA master
    input logic [1:0] route_operation, // 0 READ, 1 WRITE, 2 FETCH
    input logic [2:0] rsel,            // RSEL2..0
    input logic bank1_fitted,
    input logic chips_1m,
    output logic route_error,
    output logic [1:0] route_target, // 0 RAM, 1 firmware, 2 external, 3 open bus
    output logic [23:0] route_offset,
    output logic [14:0] route_contiguous,
    output logic route_writable
);
    logic [23:0] low_top, high_top, dram, location, top;
    logic [20:0] in_bank;
    logic onboard, bank;
    wire unused_dram = &{1'b0, dram[23:22]}; // below 4 MiB
    always @* begin
        case (rsel)
            3'd0: begin low_top = 24'h040000; high_top = 24'h100000; end
            3'd1, 3'd4: begin low_top = 24'h080000; high_top = 24'h100000; end
            3'd3: begin low_top = 24'h0a0000; high_top = 24'h160000; end
            3'd6: begin low_top = 24'h0a0000; high_top = 24'h260000; end
            3'd7: begin low_top = 24'h0a0000; high_top = 24'h460000; end
            default: begin low_top = 24'h0a0000; high_top = 24'h100000; end
        endcase
        onboard = 1'b0;
        dram = address;
        if (address < low_top) onboard = 1'b1;
        else if (address >= 24'h100000 && address < high_top) begin
            onboard = 1'b1;
            dram = address - 24'h060000;
        end
        bank = rsel[2] ? dram[21] : dram[19];
        in_bank = rsel[2] ? dram[20:0] : {2'b00, dram[18:0]};
        if (rsel[2] && !chips_1m) in_bank = {4'd0, in_bank[16:0]};
        location = {3'd0, in_bank} + (!bank ? 24'd0 : chips_1m ? 24'h200000 : 24'h080000);
        top = (chips_1m ? 24'h200000 : 24'h080000) << bank1_fitted;

        route_error = |route_address_high || route_requester == 2'd3 || route_operation == 2'd3;
        route_target = 2'd2;
        route_offset = address;
        route_contiguous = 15'h4000 - {1'b0, address[13:0]};
        route_writable = 1'b1;
        if ((address >= 24'h0e0000 && address <= 24'h0fffff) || address >= 24'hfe0000) begin
            route_target = 2'd1;
            route_offset = {7'd0, address[16:0]};
            route_writable = 1'b0;
        end else if (onboard) begin
            if (bank && !bank1_fitted) begin
                route_target = 2'd3;
                route_offset = 24'd0;
                route_writable = 1'b0;
            end else begin
                route_target = 2'd0;
                route_offset = location < 24'h0a0000 ? location :
                               location + 24'h060000 < top ? location + 24'h060000 :
                               location + 24'h060000 - top + 24'h0a0000;
            end
        end
        if (route_error) begin
            route_target = 2'd3;
            route_offset = 24'd0;
            route_contiguous = 15'd0;
            route_writable = 1'b0;
        end
    end
endmodule
