#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Compare palim_ht101a_pic with COMPACT=1 and with COMPACT=0.

    python tools/test_ht101a_pic_compact.py --iverilog <exe> --vvp <exe> --output <dir> [--rounds <n>] [--seed <n>]

Runs tests/ht101a_pic_compact_tb.sv on the pair of the pinned
palimPCPeripherals, then on mutants of it, which the bench must reject.
Functional simulation only.
"""
import argparse
import json
import os
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHIPS = ROOT / 'third_party/palimPCPeripherals/rtl/chips'
MODULE = CHIPS / 'palim_at_pic_compact.sv'
FIXED = [ROOT / 'tests/ht101a_pic_compact_tb.sv', ROOT / 'rtl/chips/palim_ht101a_pic.sv', CHIPS / 'palim_pic8259.sv']
MUTANTS = {
    'edge not needed':
        ('(level_mode || !taken)',
         "1'b1"),
    'one-clock low forgotten':
        ("|| (low[i] && !(visit && {u,level}==4'(i)))",
         ''),
    'in service does not block':
        ('if(serving)blocked<=1;',
         ''),
    'SFNM ignored':
        ('!(serving && !(nested && input_slave))',
         '!serving'),
    'special mask ignored':
        ('in_service && !(special_mask && masked)',
         'in_service'),
    'AEOI ignored':
        ('state==FINISH && auto_eoi && found[u]',
         "1'b0"),
    'rotation in AEOI ignored':
        ('(finish && rotate_auto)',
         "1'b0"),
    'non-specific EOI clears all':
        ('serving && !blocked)',
         'serving)'),
    'CAS always drives':
        ('cas_drive<=valid && input_slave;',
         'cas_drive<=0;'),
    'lost request still taken':
        ('(inta_phase || request)',
         "1'b1"),
    'poll without ISR':
        ('polled && poll_found[u] && level==poll_winner[u]',
         "1'b0"),
    'master settle skipped':
        ('u_next=op ? !starting || !u:!u',
         'u_next=op ? starting && !u:!u'),
    'found kept after INTA':
        ('begin state<=FRAME;found<=0;',
         'begin state<=FRAME;'),
}


def run(a, out, name, module):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    image = out / (name + '.vvp')
    build = subprocess.run([str(a.iverilog), '-g2012', '-o', str(image), *map(str, FIXED), str(module)],
                           capture_output=True, text=True, env=env)
    if build.returncode:
        raise SystemExit(name + ': ' + build.stderr[-1500:])
    done = subprocess.run([str(a.vvp), '-n', str(image), f'+rounds={a.rounds}', f'+seed={a.seed}'],
                          capture_output=True, text=True, timeout=1200, env=env)
    line = [x for x in done.stdout.splitlines() if x.startswith(('PASS', 'FAIL'))][-1]
    return done.returncode == 0 and line.startswith('PASS'), line


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ['iverilog', 'vvp', 'output']:
        p.add_argument('--' + n, type=Path, required=True)
    p.add_argument('--rounds', type=int, default=6000)
    p.add_argument('--seed', type=int, default=1)
    a = p.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    passed, line = run(a, out, 'current', MODULE)
    print(line)
    result = {'line': line, 'mutants': {}}
    source = MODULE.read_text(encoding='utf-8')
    for i, (name, (old, new)) in enumerate(MUTANTS.items()):
        assert source.count(old) == 1, name
        mutant = out / f'mutant_{i}.sv'
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        ok, line = run(a, out, f'mutant_{i}', mutant)
        result['mutants'][name] = {'rejected': not ok, 'line': line}
        passed = passed and not ok
        print(('NOT REJECTED: ' if ok else 'rejected: ') + name)
    result['passed'] = passed
    (out / 'report.json').write_text(json.dumps(result, indent=1) + '\n', encoding='utf-8')
    raise SystemExit(0 if passed else 1)


if __name__ == '__main__':
    main()
