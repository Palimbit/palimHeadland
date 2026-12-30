# palimHeadland

**License: [GPL-3.0-or-later](LICENSE).** Copyright (c) 2026 rtzor (Palimbit).
It is free software, and any core that includes it has to be distributed with
its source under the same terms. [NOTICE.md](NOTICE.md) has the
history of the notices.

Models of the Headland Technology (G-2 Incorporated) PC/AT chipset parts, for
FPGA recreations of 1980s computers. Written in SystemVerilog. One module (or
module family) per exact part:

- HT101A (GC101 in the G2 data sheet): the system controller of a 286 AT board
  (two 8237A, two 8259A, the 8254, the 74LS612 page registers, refresh,
  port 61h, NMI, the memory decode and the 16/8-bit bus logic);
- HT102 (GC102 in the G2 data sheet): the address/data buffer, strapped as
  address or data buffer;
- GC103: the memory controller of the G2 product line, with EMS registers;
- HT113 (GC113 in the G2 numbering): the DRAM, EMS, shadow and ROM
  controller of a 386SX board with the HT101SX and one HT102;
- HT101SX: the system controller of that board (two 8237A, two 8259A, the
  8254, the page registers, refresh, port 61h, NMI, CPU reset, the
  coprocessor interface and the wait states of the I/O bus cycles).

Each model covers only what the evidence available for that part supports.
The data sheets used are the G2 GC101/GC102 data sheet (February 1988,
preliminary) and the GC103 data sheet; they are not included. No HT113 data
sheet is known: that model takes the GC103 data sheet (whose pin list names
two GC113 pins), the Headland HT18 80386SX data sheet (751-0100-01 rev.2,
9/91) for the indexed control registers, and the way the Olivetti PCS 386SX
BIOS REL-1.14 programs the chip. No HT101SX data sheet is known either: that
model takes the Headland single-chip parts that integrate it, HT21 (PC/AT
single chip, 751-0021 rev.2, 4-90, in 386SX mode) and HT18, and the same
BIOS.

## Version

0.1.0

The tag `v0.1.0` of this repository marks the commit of this version. Its RTL is
the one of commit `f6bfef1` of `palimHeadland-dev`, the development repository.

It carries one other component inside, as a submodule:

| Component | Version | Folder |
| --- | --- | --- |
| [palimPCPeripherals](https://github.com/Palimbit/palimPCPeripherals) | 0.1.1 | `third_party/palimPCPeripherals` |

## What is in it

| Module | Part | Function |
| --- | --- | --- |
| `palim_ht101a` | HT101A | The peripheral functions under one instance: `palim_ht101a_pic`, `palim_ht101a_pit`, `palim_ht101a_dma`, `palim_ht101a_misc`. `COMPACT=1` (default 0) takes the variants of the 8259A pair, the 8254 and the 8237A pair of palimPCPeripherals that keep their state in block RAM and answer some clocks later |
| `palim_ht101a_pic` | HT101A | The two 8259A as the AT pair (master 20h/21h, slave A0h/A1h on IR2), with the 286 interrupt acknowledge |
| `palim_ht101a_pit` | HT101A | The 8254 at 40h-43h; GATE2 from port 61h bit 0 |
| `palim_ht101a_dma` | HT101A | The two 8237A and the 74LS612 page registers as the AT pair, and one DMA cycle on a device port and a memory port |
| `palim_ht101a_misc` | HT101A | Port 61h, the speaker gate, the refresh request from timer 1, the NMI mask, the NMI output from the memory parity and I/O channel checks, RESETCPU (RC, shutdown), and the system I/O chip selects (000h-0FFh) |
| `palim_ht101a_nmi_mask` | HT101A | The NMI mask latch (bit 7 of writes to 70h) |
| `palim_ht101a_rsel_decode` | HT101A | The memory decode selected by RSEL2..0 (data sheet p.9, p.21): 256K-bit or 1M-bit DRAM, 384K above 640K moved to 1M, ROM at E0000h-FFFFFh and FE0000h-FFFFFFh |
| `palim_ht102_a20_gate` | HT102 | The CPU A20 gate of the data buffer (data sheet p.13) |
| `palim_gc103_regs` | GC103 | The EMS mapper and configuration registers at 1ECh-1EFh |
| `palim_ht101sx` | HT101SX | The two 8259A, the 8254 and the two 8237A with the page registers (the palimPCPeripherals cores), the port decode (HT18 p.23, HT21 p.9), port 61h, the NMI mask and NMI, the refresh cycle through CPU hold (timer 1, row counter), the DMA transfer sequence, RESETCPU requests (RC, shutdown), HISPEED, the coprocessor busy latch (IRQ13, PEREQ, 0F0h/0F1h) and the wait states of the I/O bus controller cycles |
| `palim_ht113` | HT113 | The registers at 1ECh-1EFh (map, index, map address, CR0-CR4), the memory decode (linear DRAM by banks up to the CR3 top, 384 KiB relocation, two-context EMS map, shadow of E0000h/F0000h, ROM select) and the DRAM wait states |

The 8259A, 8254, 8237A and 74LS612 cores come from
[palimPCPeripherals](https://github.com/Palimbit/palimPCPeripherals),
a submodule under `third_party/`; `component.json` lists its files and the
commit these models were checked with.

Not modelled, or not known:

- HT101A: the arbiter and the 16->8 bit conversion are left to the core, and
  so is the moment RESETCPU is applied to the CPU (the chip gives the request
  and the hold; the data sheet gives no RESETCPU length); HISPEED and IOHALFSP are not modelled; the parity and
  I/O channel check inputs take levels the board already has (no MDPCKE
  output, no pin timing); MCS-80 mode (IC4=0) and SFNM
  in the slave leave an 8259A uninitialised.
- HT101A memory decode: the data sheet does not give the DRAM row/column
  multiplex. 256K-deep chips decoded as 1M-bit DRAM are taken to repeat every
  128 KiB, inferred from a BIOS memory test that writes 60000h and reads
  80000h to detect this case. No timing.
- HT102: only the A20 gate of the data buffer (pin 73 to VSS). The data
  sheet gives the pins of both strappings (pp.11-18) but no timing; in an
  FPGA core the address latches, the DRAM row/column multiplex (MA0-MA9),
  the bus steering and the parity generator/checker have no consumer: the
  core addresses its memory directly and stores no parity bits. They are
  not modelled; the parity check result reaches the HT101A through its
  parity_error input if a board provides one.
- GC103: the EMS registers from its data sheet (07-89, preliminary); the
  memory side (the translation, shadow and bank decode) is not included, and
  the 64 map slots read 0 after reset (the data sheet does not say).
- HT113: no data sheet. Where the GC103 and HT18 documents disagree the
  model does what BIOS REL-1.14 needs, and every such choice is an open
  issue: shadow bits 1 = active and independent of the global EMS bit (HT18
  p.75 and p.87 say otherwise), the shadow DRAM named by the GC103 pointer
  values with E0000h on the first four (the GC103 table, p.6, gives them to
  F0000h), banks laid one after the other with no interleave, the chip
  identification in CR4 read as 0, indices 5-7 read as 0, port 1E0h not
  decoded, the map 10 bits wide, no strap pins (RAM1M, RAMSW1/2, SPLSW), no
  IOCHRDY or 1MMIX pin function, no EMS page write protect (HT18 MAR D6 is
  a count bit here, as on the GC103). The page-mode wait states (bank idle
  1, page miss 2) and the DRAM row (A18-A10 or A20-A11) are taken from the
  HT18 timing diagram, p.63. Reset is the system reset; the chip keeps its
  state across a CPU reset (BIOS returns from protected mode without
  reprogramming it). No A20 gate: on these boards it is in the HT102 data
  buffer. The board fits the DRAM: a 256K bank sees A18-A0 of the bank
  address, a bank that is not fitted answers nothing.

- HT101SX: no data sheet. Where HT21 and HT18 disagree, or say nothing, the
  model takes the smallest reading, and every such choice is an open issue:
  port 61h only at 61h (HT18 p.27 also names the odd ports 61h-6Fh) and
  bit 3 = 1 disables the channel check (HT21 p.10; HT18 p.27 says 0), page
  registers 80h-8Fh only, no port 92h, F8h-FFh not decoded, ROM cycles with
  one wait state (HT21 p.7 gives no count), a word to an 8-bit device as
  two cycles of four waits plus one, a refresh cycle of four processor
  clocks, DMACLK at half the processor clock even at 16 MHz. Not modelled:
  the AT bus command strobes, BALE, the RTC strobes, MASTER#, the clock
  switch (the board makes the clocks), the parity generator.

What the board around the chips does (the decode of its other chips' ports,
DRAM population and its
straps, the keyboard controller lines that drive RSEL, the clocks) belongs to
the core that uses them.

## Using it in a core

`rtl/all.f` lists every file; `component.json` groups them per part (`ht101a`,
`ht101a_memory`, `ht102`, `gc103`, `ht113`, `ht101sx`). Add the palimPCPeripherals files that
`component.json` lists for `palim_ht101a` and `palim_ht101sx`. Everything runs from one clock and
the inputs must be synchronous to it. File names are module names.

## Checking

You need Python 3.10 or later, Verilator 5 and the submodule
(`git submodule update --init`).

```sh
python tools/check_lint.py
```

`tools/test_nmi_mask.py`, `tools/test_ht101a_misc.py`,
`tools/test_ht102_a20_gate.py` and `tools/test_gc103_regs.py` (Icarus
Verilog) check `palim_ht101a_nmi_mask`, `palim_ht101a_misc`,
`palim_ht102_a20_gate` and `palim_gc103_regs` against their data sheets
(and, for the HT101A, the AT reference), and against the previous revision
in lockstep:

```sh
python tools/test_nmi_mask.py --iverilog iverilog --vvp vvp --output <new dir>
python tools/test_ht101a_misc.py --iverilog iverilog --vvp vvp --output <new dir>
python tools/test_ht102_a20_gate.py --iverilog iverilog --vvp vvp --output <new dir>
python tools/test_gc103_regs.py --iverilog iverilog --vvp vvp --output <new dir>
```

`tools/test_ht101a_pic_compact.py` compares `palim_ht101a_pic` with `COMPACT=1`
and `COMPACT=0` (interrupts, vectors, registers) and runs its mutants:

```
python tools/test_ht101a_pic_compact.py --iverilog iverilog --vvp vvp --output <new dir>
```

`tools/test_ht113.py` checks `palim_ht113`: its bench holds a board with
DRAM fitted in eleven ways (256K and 1M banks, one to four, mixed), replays
access by access the BIOS REL-1.14 routines that program the chip (the
probe, the EMS reservation, the end of POST and the shadow copies), checks
what the BIOS finds and the memory map that follows, the registers and the
reset state, and runs ten mutants that must be rejected:

```sh
python tools/test_ht113.py --iverilog iverilog --vvp vvp --output <new dir>
```

`tools/test_ht101sx.py` checks `palim_ht101sx`: its bench is a 16 MHz
386SX board around the chip (CPU hold, DMA devices and memory); it checks
the port decode, the wait state table, the 8259A pair as the BIOS sets it
up with both acknowledge cycles, timer 2 and the speaker, the parity and
channel check flags and NMI, the coprocessor latch, the CPU reset requests,
DMA transfers on channels 2 and 5 and refresh through hold, and runs 22
mutants that must be rejected:

```sh
python tools/test_ht101sx.py --iverilog iverilog --vvp vvp --output <new dir>
```

The other functional tests of these modules run in the cores that use them,
with the board around them. Everything is simulation; fit, timing and board tests
belong to those cores.

This project is not affiliated with or endorsed by Headland Technology, G-2
Incorporated or Intel. Their names and part numbers are used only to say which
chips the modules are meant to be compatible with.

## How it was made

This component was made with generative AI through agentic development: AI coding agents did the work under the author's direction.

## Experimental, no warranty

Treat this as an experimental project for retrocomputing and learning. It is
not ready for production use and is not meant for commercial, industrial or
safety-related designs.

As the GPL says, it comes with no warranty of any kind. If you use it, you do
so at your own risk, and the author accepts no responsibility for the results.

## License

Copyright (c) 2026 rtzor (Palimbit).

palimHeadland is released under the
[GNU General Public License, version 3 or later](LICENSE)
(GPL-3.0-or-later).

Development happens in a private repository, `palimHeadland-dev`.
