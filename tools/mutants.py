# Seeded mutants for tools/mutation_check.py and tools/example_controls.py.
# Each entry: (name, file in src/, old text, new text, what the bug is).
# Each old text must occur exactly once in its file, so a mutant cannot silently miss.
MUTANTS = [
 ("rig-fixed-dt", "CameraRig.luau",
  "local step = sanitizeDt(dt, self.maxDt)",
  "local step = if sanitizeDt(dt, self.maxDt) > 0 then 1 / 60 else 0",
  "rig ignores the frame time and always advances 1/60 s"),
 ("spring-per-frame-damping", "Spring.luau",
  "v[k] = C * x + D * vk",
  "v[k] = (C * x + D * vk) * 0.98",
  "extra velocity damping applied per frame, not scaled by dt"),
 ("spring-euler", "Spring.luau",
  "p[k] = g[k] + A * x + B * vk\n\t\t\tv[k] = C * x + D * vk",
  "local w = 2 * math.pi * self.frequency\n\t\t\tlocal nv = vk + (-2 * self.damping * w * vk - w * w * x) * dt\n\t\t\tp[k] = pk + nv * dt\n\t\t\tv[k] = nv",
  "semi-implicit Euler instead of the closed form"),
 ("shake-stack-no-decay", "Shake.luau",
  "self.trauma = clamp01(self.trauma - self.decay * dt)",
  "self.trauma = clamp01(self.trauma)",
  "trauma stacks and never decays"),
 ("shake-decay-per-frame", "Shake.luau",
  "self.trauma = clamp01(self.trauma - self.decay * dt)",
  "self.trauma = clamp01(self.trauma - self.decay / 60)",
  "trauma decay forgets to scale by dt"),
 ("shake-time-per-frame", "Shake.luau",
  "self.time += dt",
  "self.time += 1 / 60",
  "noise clock advances per frame instead of per second"),
 ("hitstop-whole-frame", "HitStop.luau",
  "scaled += (nextExpiry - t) * s\n\t\tt = nextExpiry -- assign, never accumulate, so the loop always advances",
  "scaled += (stop - t) * s\n\t\tt = stop",
  "scale at the start of the frame applied to the whole frame"),
 ("rig-spring-on-real-time", "CameraRig.luau",
  "local k = recoil:step(scaledDt)",
  "local k = recoil:step(step)",
  "recoil ignores the hit-stop"),
 ("rig-clamp-dt-33ms", "CameraRig.luau",
  "\treturn dt\nend\nCameraRig.sanitizeDt",
  "\treturn math.min(dt, 1 / 30)\nend\nCameraRig.sanitizeDt",
  "dt silently clamped to 1/30 s"),
 ("rig-clamp-dt-100ms", "CameraRig.luau",
  "\treturn dt\nend\nCameraRig.sanitizeDt",
  "\treturn math.min(dt, 0.1)\nend\nCameraRig.sanitizeDt",
  "dt silently clamped to 0.1 s"),
 ("rig-no-finite-guard", "CameraRig.luau",
  'if type(dt) ~= "number" or not (dt > 0) or dt == math.huge then',
  'if type(dt) ~= "number" or not (dt > 0) then',
  "infinite dt reaches Spring and Shake"),
 ("loop-never-restores", "FeelLoop.luau",
  "adapter.writeCamera(lastBase)\n\t\t\t\thandle.restores += 1",
  "handle.restores += 1",
  "last frame's offset is never taken off the camera: offsets accumulate"),
 ("loop-no-restore-before-camera", "FeelLoop.luau",
  "local function beforeCamera()\n\t\trestore()\n\tend",
  "local function beforeCamera()\n\tend",
  "other camera code sees (and builds on) the shaken pose"),
 ("adapter-fixed-dt", "HeadlessAdapter.luau",
  "local dt = 1 / hz",
  "local dt = 1 / 60",
  "headless driver reports 1/60 s whatever the rate"),
]


def build(root, name, dest):
    """Copies src/*.luau to dest and applies mutant `name`. Returns its description."""
    import glob, os, shutil
    os.makedirs(dest)
    for f in glob.glob(os.path.join(root, "src", "*.luau")):
        shutil.copy(f, dest)
    for n, fname, old, new, what in MUTANTS:
        if n == name:
            p = os.path.join(dest, fname)
            s = open(p, encoding="utf-8", newline="").read()
            assert s.count(old) == 1, (name, s.count(old))
            open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new))
            return what
    raise KeyError(name)
