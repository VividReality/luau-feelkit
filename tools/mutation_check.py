"""Mutation check for the frame-rate suite.

Each mutant in mutants.py is a copy of src/ with one deliberate bug planted
(for example "spring damping not scaled by dt"). The frame-rate suite is run
against every mutant in its own process. A mutant is KILLED when the suite
fails on it. A surviving mutant means the tests cannot see that bug.

Usage, from the repository root:
    python tools/mutation_check.py [seed] [cases] [timeout_s]

Exit code 0 only when the unmodified code passes and every mutant is killed.
Mutant copies are written to build/mutants/ and deleted afterwards.
"""
import os
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mutants import MUTANTS, build  # noqa: E402

seed = sys.argv[1] if len(sys.argv) > 1 else "20261217"
cases = sys.argv[2] if len(sys.argv) > 2 else "100"
timeout = float(sys.argv[3]) if len(sys.argv) > 3 else 120.0

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
mdir = os.path.join(root, "build", "mutants")
shutil.rmtree(mdir, ignore_errors=True)
LUNE = shutil.which("lune") or "lune"


def run(module_dir):
    try:
        p = subprocess.run([LUNE, "run", "tests/run_framerate", seed, cases, module_dir],
                           cwd=root, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout + p.stderr
    except subprocess.TimeoutExpired:
        return "timeout", ""


code, out = run("src")
print(f"BASELINE exit={code}  {out.strip().splitlines()[-1] if out.strip() else ''}")
if code != 0:
    print(out)
    sys.exit(2)

killed = 0
for name, fname, old, new, what in MUTANTS:
    build(root, name, os.path.join(mdir, name))
    code, out = run(f"build/mutants/{name}")
    lines = out.splitlines()
    fails = [l for l in lines if l.startswith("FAIL")]
    n_tests = sum(1 for l in lines if l.startswith("FAIL") or l.startswith("PASS"))
    dead = code != 0
    killed += dead
    first = ""
    for i, l in enumerate(lines):
        if l.startswith("FAIL") and i + 1 < len(lines):
            first = lines[i + 1].strip()
            break
    print(f"{'KILLED  ' if dead else 'SURVIVED'} {name:32s} exit={code} failed {len(fails)}/{n_tests} tests | {what}")
    if first:
        print(f"           first failure: {first[:230]}")
print(f"MUTATION SUMMARY framerate seed={seed} cases={cases} mutants={len(MUTANTS)} "
      f"killed={killed} survived={len(MUTANTS) - killed}")
shutil.rmtree(mdir, ignore_errors=True)
sys.exit(0 if killed == len(MUTANTS) else 1)
