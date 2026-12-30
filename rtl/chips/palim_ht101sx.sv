// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit)
// Headland HT101SX: the system controller of a 386SX board with the HT113
// memory controller and an HT102 data buffer.
//
// No HT101SX data sheet is known. The functions and the port map follow the
// Headland single-chip parts of the same family, which integrate the
// HT101SX functions with those of the HT113 and HT102: HT21 PC/AT Compatible
// Single Chip (751-0021 rev.2, 4-90, PDF pages; 386SX mode) and HT18 80386SX
// Single Chip (751-0100-01 rev.2, 9/91, PDF pages). Where the two disagree,
// or where neither says, the module takes the reading that BIOS PCS386SX
// REL-1.14 needs, or the smallest one.
//
// Integrated functions (HT21 p.2, HT18 p.1): two 8237A with the 74612 page
// registers (palim_at_dma of palimPCPeripherals), two 8259A as master and
// slave (palim_pic8259_core), an 8254 (palim_pit8254), port 61h, the NMI
// mask and NMI, refresh, the CPU reset, the speed select, the coprocessor
// interface and the wait states of the cycles of the I/O bus controller.
//
// Clocks. clk is the clock of the model. proc_tick is one clk per processor
// clock (PROCCLK/2: one bus state of the 386SX); the chip derives DMACLK
// from it, one DMA clock per two processor clocks (PROCCLK/4, HT18 pp.18-19,
// HT21 p.6). pit_tick is one clk per period of the 8254 clock (X1/12 =
// 1.19318 MHz, HT18 p.17).
//
// System I/O (HT18 p.23 decode on A9-A0, HT21 p.9 map): io_selected says
// that the chip owns the data of the I/O cycle at io_port (io_write: its
// direction). The board then gives one io_access, answered by io_done with
// io_rdata (00h for a write).
//  - 000h-01Fh 8237A #1 (A3-A0), 020h-03Fh 8259A master (A0), 040h-05Fh
//    8254 (A1-A0), 061h port B, 080h-08Fh page registers (A3-A0, read and
//    write), 0A0h-0BFh 8259A slave (A0), 0C0h-0DFh 8237A #2 (A4-A1).
//  - 0F0h (write): clears the coprocessor busy latch; 0F1h (write): resets
//    the coprocessor (HT18 pp.23, 26; HT21 p.9).
//  - 070h-07Fh: NMI mask on writes with A0 = 0 (HT18 p.23, p.28); the RTC
//    data stay with the RTC. io_snoop marks every I/O write byte of the CPU
//    (io_port, io_wdata), so the chip latches the mask without owning the
//    port.
//  - cs_8042: the keyboard controller select, 060h-06Fh with A0 = 0 (HT18
//    p.23, HT21 p.9).
//  - Not decoded: port 92h (HT18 p.62 and the HT21 p.9 map have it; the REL-1.14 BIOS
//    never uses it), 090h-09Fh, 0F8h-0FFh.
//
// Port 61h (HT21 p.10; HT18 p.27): bits 3-0 read/write, reset 0: bit 0
// timer 2 gate, bit 1 speaker data, bit 2 = 1 disables the parity NMI and
// clears its flag, bit 3 = 1 disables the I/O channel check NMI and clears
// its flag. Read: bit 7 parity error, bit 6 I/O channel check, bit 5 timer 2
// output, bit 4 refresh detect (toggles on each refresh cycle).
// NMI (HT18 p.28): port 70h bit 7, reset 0 (NMI enabled); nmi is high while
// the mask is 0 and a flag of port 61h is set. parity_error (a pulse: a
// parity error on a DRAM read) and iochck (the level of IOCHCK#, asserted
// high) set the flags.
//
// Interrupts: IRQ0 is timer 0, IRQ2 the slave's INT, IRQ13 the coprocessor
// busy latch; the other IRQ inputs come from irq (bits 0, 2 and 13 are not
// used). The 386SX acknowledge is two cycles; inta_strobe is held by the
// board through each one, inta_phase 0 for the first, 1 for the second;
// inta_ready answers it until inta_strobe falls, with the vector of the
// second cycle in inta_vector.
//
// Cycle timing (HT21 p.7 table and pp.42, 47, 48; HT18 pp.21-22): the wait
// states, in processor clocks, of the cycles that the chip's I/O bus
// controller runs, for the cycle the board presents (bus_io, bus_inta,
// bus_rom: LCSROM of the memory controller, bus_word: both bytes, bus_cs16:
// IOCS16#/MEMCS16# of the device): AT bus memory and I/O, 16 bit, one wait
// state; 8 bit, four; a word to an 8-bit device is two 8-bit cycles, nine
// in all (the second without BALE); interrupt acknowledge, four; ROM, one,
// as a 16-bit memory cycle without command delay. The board DRAM is timed by
// the memory controller and is not counted here. I/O and memory cycles on
// the AT bus are longer when the device holds IOCHRDY low.
//
// Refresh (HT21 pp.2, 7, 32 CPUHRQ, 47): each rising edge of timer 1's output
// requests a refresh cycle. The chip raises hold (CPUHRQ) and, with the
// bus granted (hlda), runs one refresh cycle of four processor clocks:
// refresh_start marks its first clock, refresh_active its whole length,
// refresh_address is the 9-bit row counter, which steps after each cycle.
// Refresh detect (port 61h bit 4) toggles with each cycle.
//
// DMA (HT21 p.48): the 8237A pair raises hold through CPUHRQ; with the bus
// granted it runs its transfers. A transfer is one DACK cycle on the device
// side (cycle_*: channel, type 01 write = device to memory, 10 read =
// memory to device, 00 verify; answered by cycle_done with the device data)
// and one access on the memory side (mem_*: held until mem_done, with the
// data of a read), then end_* with T/C. Channels 0-3 move bytes (data in
// bits 7-0), 5-7 words. A refresh request waits until the pair releases the
// bus, and the pair waits until a refresh cycle has ended. After hold
// falls the chip takes no grant until it has seen hlda low.
//
// CPU reset (HT21 p.36 /RC, p.37 RESETCPU): resetcpu_request is one clk on
// each assertion of rc (RC# of the keyboard controller, asserted high) and
// on each shutdown indication cycle of the 386SX (shutdown, one clk). The
// board times RESETCPU. reset is the system RESET (POWERGOOD); RESETCPU
// does not reset the chip.
//
// Speed (HT21 p.6, p.33 HISPEED; HT18 pp.17-19): hispeed is the HISPEED pin; proc_slow
// is the low-speed selection, PROCCLK from CLKASN/2 instead of CLKX2. With
// one oscillator for both inputs, I/O cycles keep the processor clock of
// the selected speed.
//
// Coprocessor (HT18 p.61; HT21 p.33 /ERROR, p.37 RESETCOP): npx_error_n
// low sets the busy latch: BUSY# to the CPU (cpu_busy_n) stays low, PEREQ
// to the CPU (cpu_pereq) is forced high and IRQ13 is raised until a write to
// 0F0h clears the latch. Otherwise cpu_busy_n and cpu_pereq follow the
// coprocessor. npx_reset (RESETCOP) is high with reset and for one clk on a
// write to 0F1h. An empty socket reads BUSY# high, ERROR# high and PEREQ low
// (pull-ups and pull-down, HT18 p.61).
//
// Not modelled: the AT bus command strobes and their delays, BALE, XDDIR,
// the RTC strobes, the bus master (MASTER#) path, port 92h, the clock
// switching itself (the board makes the clocks), the parity generator.
module palim_ht101sx (
    input  wire clk,
    input  wire reset,
    input  wire proc_tick,
    input  wire pit_tick,
    // System I/O
    input  wire [15:0] io_port,
    input  wire io_write,
    output wire io_selected,
    input  wire io_access,
    input  wire [7:0] io_wdata,
    output wire io_idle,
    output reg  io_done,
    output reg  [7:0] io_rdata,
    input  wire io_snoop,
    output wire cs_8042,
    // Cycle timing
    input  wire bus_io,
    input  wire bus_inta,
    input  wire bus_rom,
    input  wire bus_word,
    input  wire bus_cs16,
    output wire [3:0] bus_wait_states,
    // Interrupts
    input  wire [15:0] irq,
    output wire intr,
    input  wire inta_strobe,
    input  wire inta_phase,
    output wire inta_ready,
    output wire [7:0] inta_vector,
    // NMI
    input  wire parity_error,
    input  wire iochck,
    output wire nmi,
    output wire nmi_mask,
    // Speed and CPU reset
    input  wire hispeed,
    output wire proc_slow,
    input  wire rc,
    input  wire shutdown,
    output reg  resetcpu_request,
    // Coprocessor
    input  wire npx_busy_n,
    input  wire npx_error_n,
    input  wire npx_pereq,
    output wire cpu_busy_n,
    output wire cpu_pereq,
    output wire npx_reset,
    // Timer and speaker
    output wire [2:0] pit_out,
    output wire spkr,
    // Bus arbitration and refresh
    output reg  hold,
    input  wire hlda,
    output reg  refresh_start,
    output wire refresh_active,
    output reg  [8:0] refresh_address,
    // DMA
    input  wire [7:0] dreq,
    output wire [7:0] dack_n,
    output wire cycle_valid,
    output wire [2:0] cycle_channel,
    output wire [1:0] cycle_type,
    output wire [15:0] cycle_wdata,
    input  wire cycle_done,
    input  wire [15:0] cycle_rdata,
    output reg  end_valid,
    output reg  [2:0] end_channel,
    output reg  end_tc,
    output wire mem_valid,
    output wire mem_word,
    output wire mem_write,
    output wire [23:0] mem_address,
    output wire [15:0] mem_wdata,
    input  wire mem_done,
    input  wire [15:0] mem_rdata
);
    // ---- Port decode on A9-A0.
    wire [9:0] a = io_port[9:0];
    wire sel_dma1 = a[9:5] == 5'h00;
    wire sel_pic1 = a[9:5] == 5'h01;
    wire sel_pit  = a[9:5] == 5'h02;
    wire sel_portb = a == 10'h061;
    wire sel_page = a[9:4] == 6'h08;
    wire sel_pic2 = a[9:5] == 5'h05;
    wire sel_dma2 = a[9:5] == 5'h06;
    wire sel_f0 = a == 10'h0f0;
    wire sel_f1 = a == 10'h0f1;
    wire sel_dma = sel_dma1 || sel_page || sel_dma2;
    wire sel_pic = sel_pic1 || sel_pic2;
    assign io_selected = sel_dma || sel_pic || sel_pit || sel_portb || (io_write && (sel_f0 || sel_f1));
    assign cs_8042 = a[9:4] == 6'h06 && !a[0];

    // ---- Latched access, state of the register accesses and of a DMA
    // transfer.
    reg [9:0] port_q;
    reg [7:0] wdata_q;
    reg io_write_q;
    localparam [2:0] T_IDLE = 3'd0, T_DEVICE_IN = 3'd1, T_MEMORY = 3'd2, T_DEVICE_OUT = 3'd3, T_RESPOND = 3'd4, T_END = 3'd5;
    reg [2:0] t_state;

    // ---- Cycle timing (processor clocks).
    assign bus_wait_states = bus_inta ? 4'd4 :
                             bus_rom && !bus_io ? 4'd1 :
                             bus_cs16 ? 4'd1 :
                             bus_word ? 4'd9 : 4'd4;

    // ---- Clocks: DMACLK is every other processor clock.
    reg dma_phase;
    wire dma_tick = proc_tick && dma_phase;
    always @(posedge clk) begin
        if (reset) dma_phase <= 1'b0;
        else if (proc_tick) dma_phase <= !dma_phase;
    end

    // ---- Port 61h, NMI mask, NMI.
    reg [3:0] portb;
    reg parity_flag, iochk_flag, refresh_detect, mask_r;
    assign nmi_mask = mask_r;
    assign nmi = !mask_r && (parity_flag || iochk_flag);
    always @(posedge clk) begin
        if (reset) begin
            parity_flag <= 1'b0; iochk_flag <= 1'b0; mask_r <= 1'b0;
        end else begin
            if (portb[2]) parity_flag <= 1'b0; else if (parity_error) parity_flag <= 1'b1;
            if (portb[3]) iochk_flag <= 1'b0; else if (iochck) iochk_flag <= 1'b1;
            if (io_snoop && a[9:4] == 6'h07 && !a[0]) mask_r <= io_wdata[7];
        end
    end

    // ---- The 8254. CLK0-2 = pit_tick; GATE0 and GATE1 high, GATE2 port 61h
    // bit 0. OUT0 is IRQ0, OUT1 requests refresh, OUT2 is the speaker.
    wire pit_ready, pit_rsp, pit_error;
    wire [7:0] pit_rdata;
    reg pit_valid;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [31:0] pit_ops; wire [47:0] pit_count; wire [23:0] pit_status;
    /* verilator lint_on UNUSEDSIGNAL */
    palim_pit8254 pit (.clk(clk), .reset(reset), .valid(pit_valid), .ready(pit_ready), .write(io_write_q),
        .address(port_q[1:0]), .wdata(wdata_q), .rsp_valid(pit_rsp), .rsp_ready(1'b1), .rdata(pit_rdata), .error(pit_error),
        .clk_tick({3{pit_tick}}), .gate({portb[0], 2'b11}), .out(pit_out),
        .operations(pit_ops), .count_probe(pit_count), .status_probe(pit_status));
    assign spkr = pit_out[2] && portb[1];

    // ---- Coprocessor interface.
    reg busy_latch, resetcop;
    assign cpu_busy_n = npx_busy_n && !busy_latch;
    assign cpu_pereq = npx_pereq || busy_latch;
    assign npx_reset = reset || resetcop;

    // ---- The 8259A pair.
    wire slave_int;
    wire [7:0] master_ir = {irq[7:3], slave_int, irq[1], pit_out[0]};
    wire [7:0] slave_ir = {irq[15:14], busy_latch, irq[12:8]};
    reg m_valid, s_valid, c_inta, c_end;
    wire m_ready, s_ready, m_rsp_valid, s_rsp_valid, m_drive, s_drive;
    wire [7:0] m_rdata, s_rdata;
    wire [2:0] cas;
    /* verilator lint_off UNUSEDSIGNAL */
    wire m_error, s_error, m_rsp_inta, s_rsp_inta, m_cas_drive, s_cas_drive;
    wire [2:0] s_cas_out;
    wire [7:0] m_irr, m_isr, m_imr, s_irr, s_isr, s_imr;
    wire m_init, s_init;
    wire [1:0] m_phase, s_phase;
    wire [31:0] m_ops, m_acks, s_ops, s_acks;
    /* verilator lint_on UNUSEDSIGNAL */
    palim_pic8259_core #(.CASCADE(1)) pic_master (.clk(clk), .bus_reset(reset), .system_reset(reset), .irq(master_ir),
        .valid(m_valid), .ready(m_ready), .write(io_write_q && !c_inta), .address(port_q[0] && !c_inta), .inta(c_inta), .wdata(wdata_q),
        .rsp_valid(m_rsp_valid), .rsp_ready(1'b1), .rdata(m_rdata), .error(m_error), .rsp_inta(m_rsp_inta),
        .inta_end(c_end), .interrupt_request(intr),
        .irr(m_irr), .isr(m_isr), .imr(m_imr), .initialized(m_init), .ack_phase(m_phase), .operations(m_ops), .acknowledges(m_acks),
        .sp(1'b1), .cas_in(3'd0), .cas_out(cas), .cas_drive(m_cas_drive), .rsp_drive(m_drive));
    palim_pic8259_core #(.CASCADE(1)) pic_slave (.clk(clk), .bus_reset(reset), .system_reset(reset), .irq(slave_ir),
        .valid(s_valid), .ready(s_ready), .write(io_write_q && !c_inta), .address(port_q[0] && !c_inta), .inta(c_inta), .wdata(wdata_q),
        .rsp_valid(s_rsp_valid), .rsp_ready(1'b1), .rdata(s_rdata), .error(s_error), .rsp_inta(s_rsp_inta),
        .inta_end(c_end), .interrupt_request(slave_int),
        .irr(s_irr), .isr(s_isr), .imr(s_imr), .initialized(s_init), .ack_phase(s_phase), .operations(s_ops), .acknowledges(s_acks),
        .sp(1'b0), .cas_in(cas), .cas_out(s_cas_out), .cas_drive(s_cas_drive), .rsp_drive(s_drive));

    // ---- The 8237A pair and the 74612.
    reg dma_io_valid;
    wire dma_io_ready, dma_io_rsp, dma_io_error;
    wire [7:0] dma_io_rdata;
    wire pair_hrq, transfer_valid, transfer_word, transfer_rsp_valid, tc_pulse;
    wire [23:0] transfer_address;
    wire [2:0] transfer_channel;
    wire [1:0] transfer_type;
    reg dma_owner;
    /* verilator lint_off UNUSEDSIGNAL */
    wire transfer_rsp_ready, pair_busy, pair_fault;
    wire [31:0] pair_transfers, pair_io_ops;
    wire [7:0] refresh_page, mask_probe;
    wire [127:0] address_probe, count_probe, page_probe;
    wire [15:0] command_probe;
    /* verilator lint_on UNUSEDSIGNAL */
    palim_at_dma pair (.clk(clk), .reset(reset), .abort(1'b0), .tick(dma_tick),
        .io_valid(dma_io_valid), .io_ready(dma_io_ready), .io_write(io_write_q), .io_address(port_q), .io_wdata(wdata_q),
        .io_rsp_valid(dma_io_rsp), .io_rsp_ready(1'b1), .io_rdata(dma_io_rdata), .io_error(dma_io_error),
        .dreq(dreq), .eop_n(1'b1), .hrq(pair_hrq), .grant(dma_owner),
        .transfer_valid(transfer_valid), .transfer_ready(t_state == T_IDLE && !reset), .transfer_address(transfer_address),
        .transfer_word(transfer_word), .transfer_channel(transfer_channel), .transfer_type(transfer_type),
        .transfer_rsp_valid(transfer_rsp_valid), .transfer_rsp_ready(transfer_rsp_ready), .transfer_error(1'b0),
        .busy(pair_busy), .dack_n(dack_n), .tc_pulse(tc_pulse), .fault(pair_fault), .transfers(pair_transfers),
        .io_operations(pair_io_ops), .refresh_page(refresh_page), .address_probe(address_probe), .count_probe(count_probe),
        .page_probe(page_probe), .mask_probe(mask_probe), .command_probe(command_probe));

    // ---- Register accesses and interrupt acknowledge pulses.
    localparam [2:0] IDLE = 3'd0, PIC_WAIT = 3'd1, PIT_WAIT = 3'd2, DMA_ISSUE = 3'd3, DMA_WAIT = 3'd4,
                     ACK_WAIT = 3'd5, ACK_DONE = 3'd6;
    reg [2:0] state;
    reg [7:0] ack_vector;
    reg ack_phase;
    assign io_idle = state == IDLE && !reset;
    assign inta_ready = state == ACK_DONE && ack_phase == inta_phase;
    assign inta_vector = ack_vector;
    wire start_ack = state == IDLE && inta_strobe && !io_access && m_ready && s_ready;
    always @(posedge clk) begin
        m_valid <= 1'b0; s_valid <= 1'b0; c_end <= 1'b0; io_done <= 1'b0; pit_valid <= 1'b0; resetcop <= 1'b0;
        if (reset) begin
            state <= IDLE; port_q <= 10'd0; wdata_q <= 8'd0; io_write_q <= 1'b0;
            c_inta <= 1'b0; ack_phase <= 1'b0; ack_vector <= 8'hff; io_rdata <= 8'd0; dma_io_valid <= 1'b0;
            portb <= 4'd0; busy_latch <= 1'b0;
        end else begin
            if (!npx_error_n) busy_latch <= 1'b1;
            case (state)
                IDLE: if (io_access) begin
                    port_q <= a; wdata_q <= io_wdata; io_write_q <= io_write; c_inta <= 1'b0;
                    if (sel_pic) begin m_valid <= !a[7]; s_valid <= a[7]; state <= PIC_WAIT; end
                    else if (sel_pit) begin pit_valid <= 1'b1; state <= PIT_WAIT; end
                    else if (sel_dma) begin dma_io_valid <= 1'b1; state <= DMA_ISSUE; end
                    else begin
                        io_done <= 1'b1;
                        io_rdata <= 8'hff;
                        if (sel_portb) begin
                            if (io_write) portb <= io_wdata[3:0];
                            io_rdata <= io_write ? 8'h00 : {parity_flag, iochk_flag, pit_out[2], refresh_detect, portb};
                        end else if (io_write) begin
                            io_rdata <= 8'h00;
                            if (sel_f0) busy_latch <= !npx_error_n;
                            if (sel_f1) resetcop <= 1'b1;
                        end
                    end
                end else if (start_ack) begin
                    m_valid <= 1'b1; s_valid <= 1'b1; c_inta <= 1'b1; io_write_q <= 1'b0; ack_phase <= inta_phase; state <= ACK_WAIT;
                end
                PIC_WAIT: if (m_rsp_valid || s_rsp_valid) begin
                    io_done <= 1'b1; io_rdata <= io_write_q ? 8'h00 : port_q[7] ? s_rdata : m_rdata; state <= IDLE;
                end
                PIT_WAIT: if (pit_rsp) begin
                    io_done <= 1'b1; io_rdata <= io_write_q ? 8'h00 : pit_error ? 8'hff : pit_rdata; state <= IDLE;
                end
                DMA_ISSUE: if (dma_io_ready) begin dma_io_valid <= 1'b0; state <= DMA_WAIT; end
                DMA_WAIT: if (dma_io_rsp) begin
                    io_done <= 1'b1; io_rdata <= io_write_q ? 8'h00 : dma_io_error ? 8'hff : dma_io_rdata; state <= IDLE;
                end
                // Both chips answer each pulse; on the second the one with
                // rsp_drive puts the vector on the bus, none leaves FFh.
                ACK_WAIT: if (m_rsp_valid && s_rsp_valid) begin
                    if (ack_phase) ack_vector <= (m_drive ? m_rdata : 8'hff) & (s_drive ? s_rdata : 8'hff);
                    state <= ACK_DONE;
                end
                // The answer holds until the cycle ends; the end of the
                // second pulse ends the sequence.
                ACK_DONE: if (!inta_strobe) begin c_end <= ack_phase; c_inta <= 1'b0; state <= IDLE; end
                default: state <= IDLE;
            endcase
        end
    end

    // ---- Bus arbitration and refresh.
    // released: hold has fallen and hlda has not been seen low since.
    localparam [2:0] REFRESH_CLOCKS = 3'd4;
    reg out1_q, refresh_pending, refreshing, released;
    reg [2:0] refresh_left;
    assign refresh_active = refreshing;
    wire granted = hlda && hold && !released;
    always @(posedge clk) begin
        refresh_start <= 1'b0;
        if (reset) begin
            out1_q <= 1'b0; refresh_pending <= 1'b0; refreshing <= 1'b0; released <= 1'b0; refresh_left <= 3'd0;
            refresh_detect <= 1'b0; refresh_address <= 9'd0; hold <= 1'b0; dma_owner <= 1'b0;
        end else begin
            out1_q <= pit_out[1];
            if (pit_out[1] && !out1_q) refresh_pending <= 1'b1;
            if (released && !hlda) released <= 1'b0;
            // The pair keeps the bus from its grant until it drops HRQ.
            if (!pair_hrq && t_state == T_IDLE) dma_owner <= 1'b0;
            else if (granted && pair_hrq && !refresh_pending && !refreshing) dma_owner <= 1'b1;
            if (refreshing) begin
                if (proc_tick) begin
                    refresh_left <= refresh_left - 3'd1;
                    if (refresh_left == 3'd1) begin refreshing <= 1'b0; refresh_address <= refresh_address + 9'd1; end
                end
            end else if (proc_tick && granted && refresh_pending && !dma_owner) begin
                refresh_pending <= 1'b0; refreshing <= 1'b1; refresh_left <= REFRESH_CLOCKS; refresh_start <= 1'b1;
                refresh_detect <= !refresh_detect;
            end
            if (hold) begin
                if (!(pair_hrq || dma_owner || refresh_pending || refreshing)) begin hold <= 1'b0; released <= 1'b1; end
            end else if (!released && (pair_hrq || refresh_pending)) hold <= 1'b1;
        end
    end

    // ---- One DMA transfer: the device side before the memory for write
    // and verify transfers, after it for read transfers; then the end of the
    // cycle with the T/C of the transfer.
    reg [2:0] t_channel;
    reg [1:0] t_type;
    reg t_word;
    reg [23:0] t_address;
    reg [15:0] t_data;
    assign cycle_valid = t_state == T_DEVICE_IN || t_state == T_DEVICE_OUT;
    assign cycle_channel = t_channel;
    assign cycle_type = t_type;
    assign cycle_wdata = t_data;
    assign mem_valid = t_state == T_MEMORY;
    assign mem_word = t_word;
    assign mem_write = t_type == 2'b01;
    assign mem_address = t_address;
    assign mem_wdata = t_data;
    assign transfer_rsp_valid = t_state == T_RESPOND;
    always @(posedge clk) begin
        end_valid <= 1'b0;
        if (reset) begin
            t_state <= T_IDLE; t_channel <= 3'd0; t_type <= 2'd0; t_word <= 1'b0; t_address <= 24'd0; t_data <= 16'd0;
            end_channel <= 3'd0; end_tc <= 1'b0;
        end else case (t_state)
            T_IDLE: if (transfer_valid) begin
                t_channel <= transfer_channel; t_type <= transfer_type; t_word <= transfer_word; t_address <= transfer_address;
                t_state <= transfer_type == 2'b10 ? T_MEMORY : T_DEVICE_IN;
            end
            T_DEVICE_IN: if (cycle_done) begin
                t_data <= t_word ? cycle_rdata : {8'h00, cycle_rdata[7:0]};
                t_state <= t_type == 2'b01 ? T_MEMORY : T_RESPOND;
            end
            T_MEMORY: if (mem_done) begin
                if (t_type == 2'b10) t_data <= t_word ? mem_rdata : {8'h00, mem_rdata[7:0]};
                t_state <= t_type == 2'b10 ? T_DEVICE_OUT : T_RESPOND;
            end
            T_DEVICE_OUT: if (cycle_done) t_state <= T_RESPOND;
            T_RESPOND: if (transfer_rsp_ready) t_state <= T_END;
            T_END: begin end_valid <= 1'b1; end_channel <= t_channel; end_tc <= tc_pulse; t_state <= T_IDLE; end
            default: t_state <= T_IDLE;
        endcase
    end

    // ---- Speed and CPU reset.
    assign proc_slow = !hispeed;
    reg rc_q;
    always @(posedge clk) begin
        rc_q <= reset ? 1'b0 : rc;
        resetcpu_request <= !reset && ((rc && !rc_q) || shutdown);
    end

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused = &{1'b0, irq[13], irq[2], irq[0], io_port[15:10], pit_ready};
    /* verilator lint_on UNUSEDSIGNAL */
endmodule
