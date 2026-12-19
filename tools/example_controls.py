"""Runs the Roblox example (examples/roblox) under the Lune stand-ins:
  * the real kit at several frame patterns, and with the camera taken over mid-run -> must PASS
  * mutated kits                                                                  -> must FAIL
Usage, from the repository root:  python tools/example_controls.py
"""
import os, shutil, subprocess, sys
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mutants import build

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
mdir = os.path.join(root, "build", "mutants")
LUNE = shutil.which("lune") or "lune"
shutil.rmtree(mdir, ignore_errors=True)

def run(kit, frames, flip=None):
    args = [LUNE, "run", "tests/run_example_standin", kit, frames] + ([str(flip)] if flip is not None else [])
    p = subprocess.run(args, cwd=root, capture_output=True, text=True, timeout=300)
    return p.returncode, (p.stdout + p.stderr).splitlines()

ok = True
for frames, flip in [("jitter", None), ("30", None), ("60", None), ("144", None), ("240", None), ("jitter", 1.0), ("60", 3.5)]:
    code, lines = run("src", frames, flip)
    res = [l for l in lines if "RESULT:" in l]
    fails = [l for l in lines if "FAIL" in l and "RESULT" not in l]
    good = code == 0 and not fails
    ok &= good
    print(f"{'OK  ' if good else 'BAD '} expect PASS  frames={frames:6s} flipAt={flip}  exit={code}  {res[-1] if res else lines[-3:]}")
    for l in lines:
        if "live frames" in l or "Vector3 spring" in l or "read back" in l or "start pose" in l or "CameraType was changed" in l or "default camera mode" in l:
            print("        " + l)
for name in ["rig-fixed-dt", "spring-per-frame-damping", "shake-stack-no-decay", "hitstop-whole-frame", "rig-clamp-dt-100ms", "loop-never-restores"]:
    what = build(root, name, os.path.join(mdir, name))
    code, lines = run(f"build/mutants/{name}", "jitter")
    res = [l for l in lines if "RESULT:" in l]
    fails = [l for l in lines if "FAIL" in l and "RESULT" not in l]
    good = code != 0 and len(fails) > 0
    ok &= good
    print(f"{'OK  ' if good else 'BAD '} expect FAIL  kit={name:26s} exit={code}  {res[-1] if res else ''}  ({what})")
    for l in fails[:4] + [x for x in fails[4:] if 'start pose' in x or 'live' in x]:
        print("        " + l[:260])
shutil.rmtree(mdir, ignore_errors=True)
print("EXAMPLE CONTROLS " + ("ALL AS EXPECTED" if ok else "UNEXPECTED RESULT"))
sys.exit(0 if ok else 1)
