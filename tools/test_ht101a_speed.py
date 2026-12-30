#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Check palim_ht101a_speed against its documented behaviour.

    python tools/test_ht101a_speed.py --iverilog <exe> --vvp <exe> --output <dir>

Runs tests/ht101a_speed_tb.sv (GC101/GC102 data sheet pages 6, 7 and 21 and
the configuration application note) on the module, then four mutants, which
the checks must reject. The module is new: there is no earlier revision to
compare with. Functional simulation only.
"""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'rtl/chips/palim_ht101a_speed.sv'
BENCH = 'tests/ht101a_speed_tb.sv'
MUTANTS = {
    'HISPEED inverted': ('wire half=!hispeed||', 'wire half=hispeed||'),
    'IOHALFSP ignored': ('(iohalfsp&&io_cycle)', "1'b0"),
    'IOHALFSP halves every cycle': ('(iohalfsp&&io_cycle)', 'iohalfsp'),
    'reset leaves the phase': ("if(reset)taken<=1'b0;", "if(reset)taken<=1'b1;"),
}


def run(a, out, name, sources):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    folder = out / name
    folder.mkdir(parents=True)
    image = folder / 'sim.vvp'
    iverilog = a.iverilog.resolve()
    cmd = [str(iverilog), '-B', str(iverilog.parent.parent / 'lib/ivl'), '-g2012', '-o', str(image), *map(str, sources)]
    build = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if build.returncode:
        return {'compiled': False, 'log': (build.stdout + build.stderr)[-1500:]}
    done = subprocess.run([str(a.vvp), '-n', str(image)], capture_output=True, text=True, timeout=600, env=env)
    lines = [l for l in done.stdout.splitlines() if l.startswith(('PASS', 'FAIL'))]
    return {'compiled': True, 'exit': done.returncode, 'lines': lines,
            'passed': done.returncode == 0 and bool(lines) and lines[-1].startswith('PASS')}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ['iverilog', 'vvp', 'output']:
        p.add_argument('--' + n, type=Path, required=True)
    a = p.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    source = (ROOT / MODULE).read_text(encoding='utf-8')
    bench = ROOT / BENCH
    result = {'current': run(a, out, 'current', [ROOT / MODULE, bench]), 'mutants': {}}
    for name, (old, new) in MUTANTS.items():
        assert source.count(old) == 1, name
        mutant = out / (re.sub(r'\W+', '_', name) + '.sv')
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        r = run(a, out, 'mutant-' + mutant.stem, [mutant, bench])
        result['mutants'][name] = {'rejected': r.get('compiled') and not r['passed'], 'lines': r.get('lines')}
    ok = result['current'].get('passed') and all(m['rejected'] for m in result['mutants'].values())
    result['status'] = 'pass' if ok else 'fail'
    (out / 'report.json').write_text(json.dumps(result, indent=1) + '\n', encoding='utf-8')
    if not ok:
        print(json.dumps(result, indent=1))
        raise SystemExit(1)
    checks = re.search(r'(\d+) checks', result['current']['lines'][-1]).group(1)
    print(f'PASS HT101A speed: {checks} checks; {len(MUTANTS)} mutants rejected')


if __name__ == '__main__':
    main()
