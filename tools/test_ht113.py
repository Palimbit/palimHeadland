#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Check palim_ht113 against the Headland documents and BIOS REL-1.14.

    python tools/test_ht113.py --iverilog <exe> --vvp <exe> --output <dir>

Runs tests/ht113_tb.sv once per DRAM fitting (POP), shadow setting (CMOS
2Dh) and EMS reservation: the bench replays the REL-1.14 routines that
program the chip and checks the probe results and the memory map that
follows. The first run adds the register and reset checks. Then mutants of
the module, which some run must reject. Functional simulation only.
"""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'rtl/chips/palim_ht113.sv'
BENCH = 'tests/ht113_tb.sv'
# name: (POP, SHADOW, EMS_KB, REGTEST); POP has 2 bits a bank, bank 0 lowest:
# 1 = 256K DRAM, 2 = 1M DRAM.
RUNS = {
    'registers, 256K x2, shadow': ('05', 3, 0, 1),
    '256K x1': ('01', 3, 0, 0),
    '256K x2, no shadow': ('05', 0, 0, 0),
    '256K x3, shadow': ('15', 3, 0, 0),
    '256K x4, shadow': ('55', 3, 0, 0),
    '1M x1, shadow': ('02', 3, 0, 0),
    '1M x1, EMS 384K': ('02', 0, 384, 0),
    '1M x2, F000 shadow': ('0a', 1, 0, 0),
    '1M x4, shadow': ('aa', 3, 0, 0),
    '256K x2 + 1M x2, shadow': ('a5', 3, 0, 0),
    '1M x2 + 256K x2, E000 shadow, EMS 512K': ('5a', 2, 512, 0),
}
MUTANTS = {
    'shadow bit 1 = disabled (HT18 p.75 wording)': (
        'wire shadow_on = (seg_e && cr0_state[3]) || (seg_f && cr0_state[4]);',
        'wire shadow_on = (seg_e && !cr0_state[3]) || (seg_f && !cr0_state[4]);'),
    'shadow only with global EMS (HT18 p.87 wording)': (
        'wire shadow_on = (seg_e && cr0_state[3]) || (seg_f && cr0_state[4]);',
        'wire shadow_on = cr0_state[1] && ((seg_e && cr0_state[3]) || (seg_f && cr0_state[4]));'),
    'shadow pointers as the GC103 p.6 table': (
        "{type_a ? 4'b0111 : 4'b0011, mem_addr[16:0]}",
        "{type_a ? 4'b0111 : 4'b0011, !mem_addr[16], mem_addr[15:0]}"),
    'no 384K relocation': (
        "(!low_meg && !cr0_state[2]) ? mem_addr - 24'h060000 : mem_addr",
        'mem_addr'),
    'low 640K decoded with CR3 = 0': (
        'wire below_top = mem_addr[23:16] < cr3_state;',
        "wire below_top = mem_addr[23:16] < cr3_state || (cr3_state == 8'h00 && low_meg);"),
    'EMS bank limited by the bank count': (
        'sel_bank = ems_entry[8:7];\n            sel_any = 1\'b1;',
        'sel_bank = ems_entry[8:7];\n            sel_any = ems_entry[8:7] <= bank_count;'),
    'no MAR auto-increment': (
        'if (step && !req_debug) mar_state <= mar_state + 8\'d1;',
        'if (1\'b0) mar_state <= mar_state + 8\'d1;'),
    'shadow writes reach the DRAM': (
        'wire shadow_hit = shadow_on && !mem_write;',
        'wire shadow_hit = shadow_on;'),
    'page hit ignores CR2 D4': (
        "else if (page_hit) mem_wait_states = cr2_state[4] ? 2'd0 : 2'd1;",
        "else if (page_hit) mem_wait_states = 2'd0;"),
    'CRI not readable': (
        "if (req_port == CRI) rsp_rdata <= {8'h00, cri_state};",
        "if (req_port == CRI) rsp_rdata <= 16'h00ff;"),
}


def run(a, out, name, sources, pop, shadow, ems, regtest):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    folder = out / name
    folder.mkdir(parents=True)
    image = folder / 'sim.vvp'
    iverilog = a.iverilog.resolve()
    params = [f"POP=8'h{pop}", f"SHADOW=2'd{shadow}", f'EMS_KB={ems}', f'REGTEST={regtest}']
    cmd = [str(iverilog), '-B', str(iverilog.parent.parent / 'lib/ivl'), '-g2012', '-s', 'ht113_tb', '-o', str(image),
           *['-Pht113_tb.' + p for p in params], *map(str, sources)]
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
    source = (ROOT / MODULE).read_text(encoding='utf-8')
    bench = ROOT / BENCH
    result = {'runs': {}, 'mutants': {}}
    for i, (name, cfg) in enumerate(RUNS.items()):
        result['runs'][name] = run(a, out, f'run{i:02d}', [ROOT / MODULE, bench], *cfg)
    for j, (name, (old, new)) in enumerate(MUTANTS.items()):
        assert source.count(old) == 1, name
        mutant = out / f'mutant{j:02d}.sv'
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        rejected_by = None
        for i, (rname, cfg) in enumerate(RUNS.items()):
            r = run(a, out, f'mutant{j:02d}-run{i:02d}', [mutant, bench], *cfg)
            if not r.get('compiled'):
                break
            if not r['passed']:
                rejected_by = rname
                break
        result['mutants'][name] = {'rejected': rejected_by is not None, 'by': rejected_by}
    ok = all(r.get('passed') for r in result['runs'].values()) and all(m['rejected'] for m in result['mutants'].values())
    result['status'] = 'pass' if ok else 'fail'
    (out / 'report.json').write_text(json.dumps(result, indent=1) + '\n', encoding='utf-8')
    if not ok:
        print(json.dumps(result, indent=1))
        raise SystemExit(1)
    checks = sum(int(re.search(r': (\d+) checks', l).group(1)) for r in result['runs'].values()
                 for l in r['lines'] if l.startswith('PASS'))
    print(f"PASS HT113: {len(RUNS)} runs of the REL-1.14 sequence, {checks} checks; {len(MUTANTS)} mutants rejected")
    for name, r in result['runs'].items():
        print(f"  {name}: " + ' | '.join(l for l in r['lines'] if l.startswith('REPLAY')))


if __name__ == '__main__':
    main()
