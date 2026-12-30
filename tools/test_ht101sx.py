#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Check palim_ht101sx against the Headland documents and BIOS REL-1.14.

    python tools/test_ht101sx.py --iverilog <exe> --vvp <exe> --output <dir>

Runs tests/ht101sx_tb.sv (decode, cycle timing, 8259A pair, 8254, port 61h,
NMI, coprocessor, CPU reset, DMA, refresh), then mutants of the module,
which the bench must reject. The palimPCPeripherals submodule supplies the
8259A, 8254 and 8237A cores (git submodule update --init). Functional
simulation only.
"""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'rtl/chips/palim_ht101sx.sv'
BENCH = 'tests/ht101sx_tb.sv'
PERIPHERALS = 'third_party/palimPCPeripherals/rtl/chips/'
CORES = [PERIPHERALS + f for f in ['palim_pic8259.sv', 'palim_pit8254.sv', 'palim_pit8254_counter.sv',
                                   'palim_at_dma.sv', 'palim_dma8237.sv', 'palim_ls612.sv']]
MUTANTS = {
    'port B on every odd port 61h-6Fh (HT18 p.27 wording)': (
        "wire sel_portb = a == 10'h061;",
        "wire sel_portb = a[9:4] == 6'h06 && a[0];"),
    'page registers 80h-9Fh': (
        "wire sel_page = a[9:4] == 6'h08;",
        "wire sel_page = a[9:5] == 5'h04;"),
    'keyboard controller select on odd ports': (
        "assign cs_8042 = a[9:4] == 6'h06 && !a[0];",
        "assign cs_8042 = a[9:4] == 6'h06;"),
    'interrupt acknowledge without wait states': (
        "bus_inta ? 4'd4 :",
        "bus_inta ? 4'd0 :"),
    'ROM as an 8-bit AT memory cycle': (
        "bus_rom && !bus_io ? 4'd1 :",
        "bus_rom && !bus_io ? 4'd4 :"),
    'a word to an 8-bit device as one cycle': (
        "bus_word ? 4'd9 : 4'd4;",
        "4'd4;"),
    'bit 3 = 0 disables the channel check NMI (HT18 p.27 wording)': (
        "if (portb[3]) iochk_flag <= 1'b0; else if (iochck)",
        "if (!portb[3]) iochk_flag <= 1'b0; else if (iochck)"),
    'parity flag not cleared by bit 2': (
        "if (portb[2]) parity_flag <= 1'b0; else if (parity_error)",
        "if (parity_error)"),
    'NMI mask with bit 7 inverted': (
        "mask_r <= io_wdata[7];",
        "mask_r <= !io_wdata[7];"),
    'NMI mask on odd ports 71h-7Fh as well': (
        "a[9:4] == 6'h07 && !a[0]) mask_r",
        "a[9:4] == 6'h07) mask_r"),
    '0F0h does not clear the busy latch': (
        "if (sel_f0) busy_latch <= !npx_error_n;",
        "if (sel_f0) busy_latch <= busy_latch;"),
    'IRQ13 from the IRQ input instead of the busy latch': (
        "wire [7:0] slave_ir = {irq[15:14], busy_latch, irq[12:8]};",
        "wire [7:0] slave_ir = irq[15:8];"),
    'PEREQ not forced high by the busy latch': (
        "assign cpu_pereq = npx_pereq || busy_latch;",
        "assign cpu_pereq = npx_pereq;"),
    'GATE2 tied high': (
        ".gate({portb[0], 2'b11})",
        ".gate(3'b111)"),
    'speaker not gated by port 61h bit 1': (
        "assign spkr = pit_out[2] && portb[1];",
        "assign spkr = pit_out[2];"),
    'refresh without the bus granted': (
        "end else if (proc_tick && granted && refresh_pending && !dma_owner) begin",
        "end else if (proc_tick && refresh_pending && !dma_owner) begin"),
    'refresh detect does not toggle': (
        "refresh_detect <= !refresh_detect;",
        "refresh_detect <= refresh_detect;"),
    'refresh cycle of three processor clocks': (
        "REFRESH_CLOCKS = 3'd4;",
        "REFRESH_CLOCKS = 3'd3;"),
    'refresh cycle during a DMA transfer': (
        "end else if (proc_tick && granted && refresh_pending && !dma_owner) begin",
        "end else if (proc_tick && granted && refresh_pending) begin"),
    'DMACLK = processor clock': (
        "wire dma_tick = proc_tick && dma_phase;",
        "wire dma_tick = proc_tick;"),
    'read transfer: device side first': (
        "t_state <= transfer_type == 2'b10 ? T_MEMORY : T_DEVICE_IN;",
        "t_state <= T_DEVICE_IN;"),
    'no CPU reset on a shutdown cycle': (
        "((rc && !rc_q) || shutdown);",
        "(rc && !rc_q);"),
}


def run(a, out, name, module):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    folder = out / name
    folder.mkdir(parents=True)
    image = folder / 'sim.vvp'
    iverilog = a.iverilog.resolve()
    cmd = [str(iverilog), '-B', str(iverilog.parent.parent / 'lib/ivl'), '-g2012', '-s', 'ht101sx_tb', '-o', str(image),
           str(module), str(ROOT / BENCH), *[str(ROOT / c) for c in CORES]]
    build = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if build.returncode:
        return {'compiled': False, 'log': (build.stdout + build.stderr)[-1500:]}
    done = subprocess.run([str(a.vvp), '-n', str(image)], capture_output=True, text=True, timeout=1800, env=env)
    (folder / 'run.log').write_text(done.stdout, encoding='utf-8')
    image.unlink()
    lines = [l for l in done.stdout.splitlines() if l.startswith(('PASS', 'FAIL', 'RESULT', 'REPLAY', 'check fails'))]
    return {'compiled': True, 'exit': done.returncode, 'lines': lines,
            'passed': done.returncode == 0 and any(l.startswith('PASS') for l in lines)
            and not any(l.startswith('FAIL') for l in lines)}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ['iverilog', 'vvp', 'output']:
        p.add_argument('--' + n, type=Path, required=True)
    a = p.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    if not (ROOT / CORES[0]).is_file():
        p.error('initialize the submodule: git submodule update --init')
    source = (ROOT / MODULE).read_text(encoding='utf-8')
    result = {'run': run(a, out, 'run', ROOT / MODULE), 'mutants': {}}
    for j, (name, (old, new)) in enumerate(MUTANTS.items()):
        assert source.count(old) == 1, name
        mutant = out / f'mutant{j:02d}.sv'
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        r = run(a, out, f'mutant{j:02d}', mutant)
        first = next((l for l in r.get('lines', []) if l.startswith(('check fails', 'FAIL'))), None)
        result['mutants'][name] = {'rejected': r.get('compiled', False) and not r['passed'], 'by': first}
    ok = result['run'].get('passed') and all(m['rejected'] for m in result['mutants'].values())
    result['status'] = 'pass' if ok else 'fail'
    (out / 'report.json').write_text(json.dumps(result, indent=1) + '\n', encoding='utf-8')
    if not ok:
        print(json.dumps(result, indent=1))
        raise SystemExit(1)
    checks = int(re.search(r': (\d+) checks', next(l for l in result['run']['lines'] if l.startswith('PASS'))).group(1))
    print(f"PASS HT101SX: {checks} checks; {len(MUTANTS)} mutants rejected")
    for l in result['run']['lines']:
        if l.startswith('REPLAY'):
            print('  ' + l)


if __name__ == '__main__':
    main()
