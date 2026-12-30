# Source and license notices

Copyright (c) 2026 rtzor (Palimbit). Palimbit maintains this component. Its
modules were written for, and on 26 November 2026 moved out of, another
Palimbit core, where they had been developed and tested; the import commit
records the source repository, commit, file names and SHA-256 hashes. The
move changed module names and comments, not behaviour. The component as a
whole is licensed under GPL-3.0-or-later; the full text is in LICENSE.

Every file is GPL-3.0-or-later, copyright rtzor (Palimbit). Until 24 December
2026 `rtl/chips/palim_ht101a.sv`, by the same author, said GPL-2.0-or-later.

`rtl/chips/palim_ht101a_nmi_mask.sv` was rewritten on 29 November 2026 from
the GC101/GC102 data sheet and the IBM PC/AT technical reference; it no
longer derives from CoreMach `rtc_at.c`, and the notices of that source
(LICENSES/CoreMach-RTC-NOTICES.txt) were removed with it.

`rtl/chips/palim_gc103_regs.sv` was rewritten on 29 November 2026 from the
Headland GC103 data sheet (07-89); it no longer derives from CoreMach
`legacy_gc103_registers.c`.

`rtl/chips/palim_ht101a_misc.sv` was rewritten on 29 November 2026 from the
GC101/GC102 data sheet and the IBM PC/AT technical reference
(GPL-3.0-or-later); it no longer carries the BluMach notice.

`rtl/chips/palim_ht102_a20_gate.sv` was rewritten on 29 November 2026 from the
GC101/GC102 data sheet (p.13); it no longer derives from CoreMach
`legacy_gc103_memory.c`. No file of this component derives from CoreMach
or carries its notices any more.

`third_party/palimPCPeripherals` is a submodule (GPL-3.0-or-later, copyright
rtzor (Palimbit)); its files are not copied into this repository.

BIOS, data sheets, firmware, fonts and disk images are not included.
Headland Technology, G-2 Incorporated and Intel names and part numbers
describe what the modules are compatible with. They do not imply endorsement
by those companies or complete fidelity to their silicon.
