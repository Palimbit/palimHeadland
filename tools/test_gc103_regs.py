#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Check palim_gc103_regs against the GC103 data sheet.

    python tools/test_gc103_regs.py --iverilog <exe> --vvp <exe> --output <dir> [--base <commit>]

Runs tests/gc103_regs_tb.sv: the data-sheet checks on the current module
(all must pass) and on the module of --base (the "corrected" checks must
all fail there and the "control" checks pass); both modules in lockstep on
random accesses with two pin settings, where every difference has to be one
of the documented ones; and mutants of the current module, which the checks
must reject. Functional simulation only.
"""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'rtl/chips/palim_gc103_regs.sv'
BENCH = 'tests/gc103_regs_tb.sv'
MUTANTS = {
    'no auto-increment': ("if (step) mar_state <= mar_state + 8'd1;", "if (1'b0) mar_state <= mar_state + 8'd1;"),
    'CR D7-D5 dropped': ('cr_raw_state <= req_wdata[7:0];', "cr_raw_state <= req_wdata[7:0] & 8'h1f;"),
    'pins not ORed': ('assign cr_readback = cr_raw_state | pins;', 'assign cr_readback = cr_raw_state;'),
    'MR 16 bits wide': ("assign map_read_data = {6'b0, map[map_read_slot]};", "assign map_read_data = {6'h3f, map[map_read_slot]};"),
    'byte write keeps D9-D8': ("{2'b11, req_wdata[7:0]}", "{map[slot][9:8], req_wdata[7:0]}"),
}


def run(a, out, name, sources, params=()):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    folder = out / name
    folder.mkdir(parents=True)
    image = folder / 'sim.vvp'
    iverilog = a.iverilog.resolve()
    cmd = [str(iverilog), '-B', str(iverilog.parent.parent / 'lib/ivl'), '-g2012', '-s', 'gc103_regs_tb', '-o', str(image),
           *['-Pgc103_regs_tb.' + p for p in params], *map(str, sources)]
    build = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if build.returncode:
        return {'compiled': False, 'log': (build.stdout + build.stderr)[-1500:]}
    done = subprocess.run([str(a.vvp), '-n', str(image)], capture_output=True, text=True, timeout=1800, env=env)
    lines = [l for l in done.stdout.splitlines() if l.startswith(('PASS', 'FAIL', 'RESULT'))]
    (folder / 'run.log').write_text(done.stdout, encoding='utf-8')
    return {'compiled': True, 'exit': done.returncode, 'lines': lines,
            'passed': done.returncode == 0 and any(l.startswith('PASS') for l in lines)}


def counts(r):
    line = next(l for l in r['lines'] if l.startswith('RESULT corrected'))
    c, ct, k, kt = map(int, re.findall(r'(\d+)/(\d+) control (\d+)/(\d+)', line)[0])
    return c, ct, k, kt


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ['iverilog', 'vvp', 'output']:
        p.add_argument('--' + n, type=Path, required=True)
    p.add_argument('--base', default='7a204c8')
    a = p.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    source = (ROOT / MODULE).read_text(encoding='utf-8')
    bench = ROOT / BENCH
    result = {'base': a.base}
    result['current'] = run(a, out, 'current', [ROOT / MODULE, bench])
    base_text = subprocess.run(['git', '-C', str(ROOT), 'show', f'{a.base}:{MODULE}'],
                               capture_output=True, text=True, check=True).stdout
    base_as_dut = out / 'base_module.sv'
    base_as_dut.write_text(base_text, encoding='utf-8')
    result['base_checks'] = run(a, out, 'base-checks', [base_as_dut, bench])
    renamed = out / 'base_renamed.sv'
    renamed.write_text(re.sub(r'\bmodule palim_gc103_regs\b', 'module palim_gc103_regs_base', base_text), encoding='utf-8')
    result['lockstep'] = {}
    for straps in ['20', 'ff']:
        r = run(a, out, 'lockstep-' + straps, [ROOT / MODULE, renamed, bench], ['BASELINE=1', f"STRAPS=8'h{straps}"])
        result['lockstep'][straps] = r
    result['mutants'] = {}
    for name, (old, new) in MUTANTS.items():
        assert source.count(old) == 1, name
        mutant = out / (re.sub(r'\W+', '_', name) + '.sv')
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        r = run(a, out, 'mutant-' + mutant.stem, [mutant, bench])
        result['mutants'][name] = {'rejected': bool(r.get('compiled')) and not r['passed'], 'lines': r.get('lines')}
    ok = bool(result['current'].get('passed'))
    if ok:
        c, ct, k, kt = counts(result['current'])
        bc, bct, bk, bkt = counts(result['base_checks'])
        result['summary'] = {'corrected': ct, 'control': kt, 'base_corrected_pass': bc, 'base_control_pass': bk}
        ok = c == ct and k == kt and bc == 0 and bk == bkt
    ok = ok and all(r.get('passed') for r in result['lockstep'].values())
    ok = ok and all(m['rejected'] for m in result['mutants'].values())
    result['status'] = 'pass' if ok else 'fail'
    (out / 'report.json').write_text(json.dumps(result, indent=1) + '\n', encoding='utf-8')
    if not ok:
        print(json.dumps(result, indent=1))
        raise SystemExit(1)
    lock = '; '.join(next(l for l in r['lines'] if l.startswith('RESULT lockstep')).replace('RESULT lockstep ', f'pins {s}h: ')
                     for s, r in result['lockstep'].items())
    s = result['summary']
    print(f"PASS GC103 registers: {s['corrected']} corrected and {s['control']} control checks pass; on {a.base} "
          f"the corrected checks fail and the control checks pass; lockstep with {a.base} ({lock}); "
          f"{len(MUTANTS)} mutants rejected")


if __name__ == '__main__':
    main()
