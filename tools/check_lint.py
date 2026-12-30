#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Lint every module of palimHeadland with Verilator -Wall.

    python tools/check_lint.py [--verilator-root <dir>] [--strict]

Each module is linted as its own top. Verilator finds the modules it
instantiates in rtl/chips and in the palimPCPeripherals submodule
(git submodule update --init), file name = module name; the two cores whose
module is not named after its file are added for the tops that use them.

Without --strict the check fails only on errors and records the warnings per
code. With --strict any warning fails. Lint is a source-quality check, not
functional, timing or hardware qualification.
"""
import argparse
import collections
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHIPS = 'rtl/chips'
PERIPHERALS = 'third_party/palimPCPeripherals/rtl/chips'
PIC = PERIPHERALS + '/palim_pic8259.sv'      # palim_pic8259_core
DMA = PERIPHERALS + '/palim_dma8237.sv'      # palim_dma8237_core
EXTRA = {'palim_ht101a': [PIC, DMA], 'palim_ht101a_pic': [PIC], 'palim_ht101a_dma': [DMA],
         'palim_ht101sx': [PIC, DMA]}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--verilator-root', type=Path)
    p.add_argument('--strict', action='store_true')
    a = p.parse_args()
    env = dict(os.environ)
    if os.name == 'nt':
        # Runtime libraries of an MSYS2 UCRT64 Verilator.
        bins = [str(q) for q in [Path('C:/msys64/ucrt64/bin'), Path('C:/msys64/usr/bin')] if q.is_dir()]
        env['PATH'] = os.pathsep.join(bins + [env['PATH']])
    if a.verilator_root:
        vl = a.verilator_root.resolve()
        binary = next((q for q in [vl / 'bin/verilator_bin.exe', vl / 'bin/verilator_bin'] if q.is_file()), None)
        if not binary:
            p.error('no Verilator executable in --verilator-root/bin')
        env['VERILATOR_ROOT'] = (vl / 'share/verilator' if (vl / 'share/verilator/include').is_dir() else vl).as_posix()
        env['PATH'] = os.pathsep.join([str(vl / 'bin'), env['PATH']])
    else:
        binary = shutil.which('verilator_bin') or shutil.which('verilator')
    if not binary:
        p.error('install Verilator or supply --verilator-root')
    if not (ROOT / PIC).is_file():
        p.error('initialize the submodule: git submodule update --init')
    version = subprocess.run([str(binary), '--version'], env=env, capture_output=True, text=True, check=True).stdout.strip()
    result = {}
    for path in sorted((ROOT / CHIPS).glob('*.sv')):
        top = path.stem
        cmd = [str(binary), '--lint-only', '-Wall', '-Wno-fatal', '--top-module', top, '+libext+.sv',
               '-y', CHIPS, '-y', PERIPHERALS, CHIPS + '/' + path.name] + EXTRA.get(top, [])
        done = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, text=True)
        lines = (done.stdout + done.stderr).splitlines()
        warnings = [l for l in lines if l.startswith('%Warning-')]
        codes = collections.Counter(m.group(1) for m in (re.match(r'%Warning-([A-Z0-9_]+):', l) for l in warnings) if m)
        errors = [l for l in lines if l.startswith('%Error')]
        result[top] = {'exit_code': done.returncode, 'errors': errors[:20], 'warnings': len(warnings),
                       'warnings_by_code': dict(sorted(codes.items())), 'messages': warnings,
                       'passed': done.returncode == 0 and not errors and (not a.strict or not warnings)}
    passed = all(e['passed'] for e in result.values())
    print(json.dumps({'passed': passed, 'strict': a.strict, 'verilator': version, 'modules': result}, indent=1))
    return int(not passed)


if __name__ == '__main__':
    raise SystemExit(main())
