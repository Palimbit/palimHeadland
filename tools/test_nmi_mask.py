#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Check palim_ht101a_nmi_mask against its documented behaviour.

    python tools/test_nmi_mask.py --iverilog <exe> --vvp <exe> --output <dir> [--base <commit>]

Runs tests/ht101a_nmi_mask_tb.sv on the current module; then the same checks
on the module of --base (every check is a control check: it must pass there
too unless the behaviour was corrected) and both in lockstep on random
stimulus; then three mutants of the current module, which the checks must
reject. Functional simulation only.
"""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'rtl/chips/palim_ht101a_nmi_mask.sv'
BENCH = 'tests/ht101a_nmi_mask_tb.sv'
MUTANTS = {
    'reset leaves the NMI enabled': ("mask<=1'b1;", "mask<=1'b0;"),
    'write ignored': ("else if(write)mask<=wdata;", "else if(1'b0)mask<=wdata;"),
    'data inverted': ("else if(write)mask<=wdata;", "else if(write)mask<=!wdata;"),
}


def run(a, out, name, sources, defines=()):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    folder = out / name
    folder.mkdir(parents=True)
    image = folder / 'sim.vvp'
    iverilog = a.iverilog.resolve()
    cmd = [str(iverilog), '-B', str(iverilog.parent.parent / 'lib/ivl'), '-g2012', '-o', str(image), *defines, *map(str, sources)]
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
    p.add_argument('--base', default='214c032')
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
    renamed.write_text(re.sub(r'\bmodule palim_ht101a_nmi_mask\b', 'module palim_ht101a_nmi_mask_base', base_text),
                       encoding='utf-8')
    result['lockstep'] = run(a, out, 'lockstep', [ROOT / MODULE, renamed, bench], ['-Pht101a_nmi_mask_tb.BASELINE=1'])
    result['mutants'] = {}
    for name, (old, new) in MUTANTS.items():
        assert source.count(old) == 1, name
        mutant = out / (re.sub(r'\W+', '_', name) + '.sv')
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        r = run(a, out, 'mutant-' + mutant.stem, [mutant, bench])
        result['mutants'][name] = {'rejected': r.get('compiled') and not r['passed'], 'lines': r.get('lines')}
    ok = (result['current'].get('passed') and result['base_checks'].get('passed') and result['lockstep'].get('passed')
          and all(m['rejected'] for m in result['mutants'].values()))
    result['status'] = 'pass' if ok else 'fail'
    (out / 'report.json').write_text(json.dumps(result, indent=1) + '\n', encoding='utf-8')
    if not ok:
        print(json.dumps(result, indent=1))
        raise SystemExit(1)
    checks = re.search(r'(\d+) checks', result['current']['lines'][-1]).group(1)
    clocks = re.search(r'(\d+) lockstep', result['lockstep']['lines'][-1]).group(1)
    print(f'PASS NMI mask: {checks} checks pass on the current sources and, as controls, on {a.base} '
          f'(no corrected check); {clocks} random clocks equal in lockstep with {a.base}; '
          f'{len(MUTANTS)} mutants rejected')


if __name__ == '__main__':
    main()
