// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
`timescale 1ns/1ps
// EMS registers of the Headland GC103 (G2 product line) EMS controller,
// from the GC103 data sheet (07-89, preliminary):
//  - 1EEh Map Address Register (MAR), 8 bits R/W (p.3-4): D4-D0 page, D5 the
//    context of I/O cycles, D6 carry, D7 auto-increment enable. With D7 = 1
//    every read or write of the Map Register increments D7-D0 as one 8-bit
//    count; the step from FFh to 00h clears D7 and stops the increments.
//  - 1ECh Map Register (MR), 64 x 10 bits R/W (p.2, p.5), selected by MAR
//    D5-D0: D9 bank enable, D8-D7 bank, D6-D0 translated A20-A14. The chip
//    has data pins SD9-SD0 only (p.13): a word read returns D15-D10 as 1
//    (undriven), a byte read the low byte, and a byte write takes D9-D8
//    as 1 (SD9-SD8 undriven).
//  - 1EFh Control Register (CR), 8 bits R/W, all 0 at reset (p.5-7): D7
//    DRAM type, D6-D5 bank count, D4/D3 shadow F0000h/E0000h, D2 extra 384K
//    disable, D1 global EMS enable, D0 context of memory cycles. A read
//    returns D7, D6, D5 and D2 ORed with the inverse of the RAM1M, RAMSW2,
//    RAMSW1 and SPLSW pins (p.5-7, p.12-13).
// Accesses to 1EDh, and word accesses to 1EEh and 1EFh, change nothing and
// read all ones. The mapping itself (the memory side) is outside this
// module: map_update announces a changed MR slot or, for a CR write, all of
// them, and map_read_slot/map_read_data read the MR without side effects.
//
// ram_straps / LEGACY_RAM_STRAPS: the inverse of the RAM1M (D7), RAMSW2 (D6),
// RAMSW1 (D5) and SPLSW (D2) pins, 1 for a grounded pin; other bits are
// ignored. RUNTIME_STRAPS selects the input instead of the parameter.
// req_debug marks an observation that must not change state: a debug read of
// the MR does not increment the MAR, and a debug write is refused.
// rsp_error: 0 done, 1 port not owned, 2 debug write refused. Writes and
// refused accesses return 0.
module palim_gc103_regs #(
    parameter logic [7:0] LEGACY_RAM_STRAPS = 8'h20,
    parameter RUNTIME_STRAPS = 0
) (
    input  logic [7:0] ram_straps,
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
    output logic map_update,
    output logic map_all,
    output logic [5:0] map_slot,
    output logic [7:0] mar_state,
    output logic [7:0] cr_raw_state,
    output logic [7:0] cr_readback,
    input  logic [5:0] map_read_slot,
    output logic [15:0] map_read_data
);
    localparam logic [15:0] MR = 16'h01ec, MAR = 16'h01ee, CR = 16'h01ef;
    logic [9:0] map [0:63];
    integer i;
    wire [7:0] pins = (RUNTIME_STRAPS != 0 ? ram_straps : LEGACY_RAM_STRAPS) & 8'he4;
    wire owned = req_port >= 16'h01ec && req_port <= 16'h01ef;
    wire [5:0] slot = mar_state[5:0];
    wire step = mar_state[7];
    wire accept = req_valid && req_ready;
    // SD15-SD10 are not pins of the chip.
    wire unused_data = &{1'b0, req_wdata[15:10]};

    assign req_ready = !reset && (!rsp_valid || rsp_ready);
    assign cr_readback = cr_raw_state | pins;
    assign map_read_data = {6'b0, map[map_read_slot]};

    always_ff @(posedge clk) begin
        map_update <= 1'b0;
        map_all <= 1'b0;
        map_slot <= 6'd0;
        if (reset) begin
            rsp_valid <= 1'b0;
            rsp_rdata <= 16'h0000;
            rsp_error <= 2'd0;
            mar_state <= 8'h00;
            cr_raw_state <= 8'h00;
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
                end else if (req_write) begin
                    if (req_port == MR) begin
                        map[slot] <= req_word ? req_wdata[9:0] : {2'b11, req_wdata[7:0]};
                        map_update <= 1'b1;
                        map_slot <= slot;
                        if (step) mar_state <= mar_state + 8'd1;
                    end else if (!req_word && req_port == MAR) begin
                        mar_state <= req_wdata[7:0];
                    end else if (!req_word && req_port == CR) begin
                        cr_raw_state <= req_wdata[7:0];
                        map_update <= 1'b1;
                        map_all <= 1'b1;
                    end
                end else if (req_port == MR) begin
                    rsp_rdata <= req_word ? {6'h3f, map[slot]} : {8'h00, map[slot][7:0]};
                    if (step && !req_debug) mar_state <= mar_state + 8'd1;
                end else if (!req_word && req_port == MAR) begin
                    rsp_rdata <= {8'h00, mar_state};
                end else if (!req_word && req_port == CR) begin
                    rsp_rdata <= {8'h00, cr_readback};
                end else begin
                    rsp_rdata <= req_word ? 16'hffff : 16'h00ff;
                end
            end
        end
    end
endmodule
