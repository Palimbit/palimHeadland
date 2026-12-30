#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Check palim_ht101a_misc (I/O decode, port 61h, NMI sources, refresh request, RESETCPU).

    python tools/test_ht101a_misc.py --iverilog <exe> --vvp <exe> --output <dir> [--base <commit>]

Runs tests/ht101a_misc_tb.sv: the documented checks on the current module
(all must pass) and on the module of --base, which has no chip-select outputs
(its "corrected" checks must all fail and the "control" checks pass); both
modules in lockstep on random stimulus, every common output equal on every
clock; and mutants of the current module, which the checks must reject. palim_ht101a_nmi_mask is taken from the working tree for
both. Functional simulation only.
"""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'rtl/chips/palim_ht101a_misc.sv'
MASK = 'rtl/chips/palim_ht101a_nmi_mask.sv'
BENCH = 'tests/ht101a_misc_tb.sv'
MUTANTS = {
    'NMI ignores the mask': ('assign nmi=!nmi_mask&&(parity_latch||iochck_latch);', 'assign nmi=(parity_latch||iochck_latch);'),
    'bit 2 does not gate parity': ('wire parity_enabled=!port61[2]', "wire parity_enabled=1'b1"),
    'bit 3 does not gate the I/O check': ('iochck_enabled=!port61[3];', "iochck_enabled=1'b1;"),
    'parity not latched': ("else if(parity_error)parity_latch<=1'b1;", "else parity_latch<=parity_error;"),
    'disabled check not visible': ('iochck_latch||(iochck&&!iochck_enabled)', 'iochck_latch'),
    'speaker gate on bit 0': ('assign pc_speaker=port61[1]&&timer2_out;', 'assign pc_speaker=port61[0]&&timer2_out;'),
    'page registers 90h-9Fh': ("port[15:4]==12'h008", "port[15:5]==11'h004"),
    'DMA odd C1h-DFh': ("(port[15:5]==11'h006&&!port[0])", "(port[15:5]==11'h006)"),
    '8042 without 64h': ("assign cs_8042=port==16'h0060||port==16'h0064;", "assign cs_8042=port==16'h0060;"),
    'ten-bit decode': ("assign cs_rtc=port==16'h0070||port==16'h0071;", "assign cs_rtc=port[9:0]==10'h070||port[9:0]==10'h071;"),
    'HLT resets': ('wire shutdown=halt_status&&!a1;', 'wire shutdown=halt_status;'),
    'RC hold dropped': ('assign resetcpu_hold=rc;', "assign resetcpu_hold=1'b0;"),
    'request on the level': ('(rc&&!previous_rc)', '(rc)'),
    'shutdown ignored': ('||(shutdown&&!previous_shutdown);', ';'),
    'acknowledge wins': ("if(refresh_ack)refresh_pending<=1'b0;\n   if(timer1_out&&!old_out1)refresh_pending<=1'b1;",
                         "if(timer1_out&&!old_out1)refresh_pending<=1'b1;\n   if(refresh_ack)refresh_pending<=1'b0;"),
}


def run(a, out, name, sources, params=()):
    env = dict(os.environ)
    # MSYS2 UCRT64 runtime libraries of a Windows Icarus build.
    env['PATH'] = os.pathsep.join([str(Path('C:/msys64/ucrt64/bin')), str(a.vvp.resolve().parent), env['PATH']])
    folder = out / name
    folder.mkdir(parents=True)
    image = folder / 'sim.vvp'
    iverilog = a.iverilog.resolve()
    cmd = [str(iverilog), '-B', str(iverilog.parent.parent / 'lib/ivl'), '-g2012', '-s', 'ht101a_misc_tb', '-o', str(image),
           *['-Pht101a_misc_tb.' + p for p in params], *map(str, sources)]
    build = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if build.returncode:
        return {'compiled': False, 'log': (build.stdout + build.stderr)[-1500:]}
    done = subprocess.run([str(a.vvp), '-n', str(image)], capture_output=True, text=True, timeout=1800, env=env)
    lines = [l for l in done.stdout.splitlines() if l.startswith(('PASS', 'FAIL', 'RESULT', 'corrected check', 'control check'))]
    (folder / 'run.log').write_text(done.stdout, encoding='utf-8')
    return {'compiled': True, 'exit': done.returncode, 'lines': lines,
            'passed': done.returncode == 0 and any(l.startswith('PASS') for l in lines)}


def counts(r):
    line = next(l for l in r['lines'] if l.startswith('RESULT corrected'))
    return tuple(map(int, re.findall(r'(\d+)/(\d+) control (\d+)/(\d+)', line)[0]))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for n in ['iverilog', 'vvp', 'output']:
        p.add_argument('--' + n, type=Path, required=True)
    p.add_argument('--base', default='6b3d964')
    a = p.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    source = (ROOT / MODULE).read_text(encoding='utf-8')
    mask, bench = ROOT / MASK, ROOT / BENCH
    result = {'base': a.base}
    result['current'] = run(a, out, 'current', [ROOT / MODULE, mask, bench])
    base_text = subprocess.run(['git', '-C', str(ROOT), 'show', f'{a.base}:{MODULE}'],
                               capture_output=True, text=True, check=True).stdout
    base_as_dut = out / 'base_module.sv'
    base_as_dut.write_text(base_text, encoding='utf-8')
    result['base_checks'] = run(a, out, 'base-checks', [base_as_dut, mask, bench], ['OLD_INTERFACE=1'])
    renamed = out / 'base_renamed.sv'
    renamed.write_text(re.sub(r'\bmodule palim_ht101a_misc\b', 'module palim_ht101a_misc_base', base_text), encoding='utf-8')
    result['lockstep'] = {}
    result['lockstep']['random'] = run(a, out, 'lockstep', [ROOT / MODULE, renamed, mask, bench], ['BASELINE=1'])
    result['mutants'] = {}
    for name, (old, new) in MUTANTS.items():
        assert source.count(old) == 1, name
        mutant = out / (re.sub(r'\W+', '_', name) + '.sv')
        mutant.write_text(source.replace(old, new), encoding='utf-8')
        r = run(a, out, 'mutant-' + mutant.stem, [mutant, mask, bench])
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
    lock = '; '.join(next(l for l in r['lines'] if l.startswith('RESULT lockstep')).replace('RESULT lockstep ', s + ': ')
                     for s, r in result['lockstep'].items())
    s = result['summary']
    print(f"PASS HT101A misc: {s['corrected']} corrected and {s['control']} control checks pass; on {a.base} "
          f"the corrected checks fail and the control checks pass; lockstep with {a.base} ({lock}); "
          f"{len(MUTANTS)} mutants rejected")


if __name__ == '__main__':
    main()
