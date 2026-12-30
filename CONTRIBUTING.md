# Contributing to palimHeadland

Each module models one exact part, and that decides what may go into it. Only
what is identical in the real chip belongs in its model. Board logic, such as
the port decode, the DRAM population or the lines that drive the straps of the
chip, stays in the core that uses it. A variant found in one machine becomes a
separate component, never a parameter.

Names follow the same idea: the `palim_` prefix and the exact part number
(`palim_ht101a_*`, `palim_ht102_*`, `palim_gc103_*`), with no machine name.
Comments in the RTL describe the chip and nothing else.

After a change, run the lint check and the tests of the cores that use the
module:

```sh
python tools/check_lint.py
```

Keep simulation, fit and timing, and tests on a physical board as separate
claims. The component is GPL-3.0-or-later, copyright rtzor (Palimbit); see
[NOTICE.md](NOTICE.md). BIOS images, data sheets, firmware and disk images stay
out of the repository.
