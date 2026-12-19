# luau-feelkit

[![CI](https://github.com/VividReality/luau-feelkit/actions/workflows/ci.yml/badge.svg)](https://github.com/VividReality/luau-feelkit/actions/workflows/ci.yml)

Small, engine-independent Luau modules for game feel: a closed-form damped
spring, easing curves, trauma-based camera shake, hit-stop (time-scale
scheduling), volume-preserving squash and stretch, and a camera rig that
combines them. The maths has no engine dependency and is tested offline with
[Lune](https://github.com/lune-org/lune). A thin adapter connects it to the
Roblox camera. That adapter has **not** been run inside Roblox Studio (see
[Known limitations](#known-limitations)).

![Spring, shake and easing curves sampled from the real modules](docs/curves.png)

The plot is drawn from numbers printed by the real modules
(`tools/sample_curves.luau` feeds `tools/plot_curves.py`). The dots are the
same spring and the same shake stepped at 30 fps. They sit on the 144 fps lines.

## Why frame-rate independence matters

Players run games at 30, 60, 144 fps or more, and frame times vary from frame
to frame. If an effect is updated with a fixed amount per frame (for example
`velocity *= 0.9` or `trauma -= 0.02`), it runs faster at high frame rates and
slower at low ones. A recoil feels different on a phone than on a 144 Hz
monitor, and a hitch can make it jump. Every integrator in this kit is an exact
function of elapsed time, so the result depends on how much time passed, not on
how that time was sliced into frames. The tests check this directly: the same
scenario stepped at 30, 60, 144 and 240 Hz, and with random 4 to 40 ms frames
plus a 250 ms hitch, must match an independent reference within 1e-9.

## Modules

| Module | What it does |
| --- | --- |
| `Spring` | Damped spring solved in closed form per step (under-, critically- and over-damped). Works on numbers, tables of numbers, or any type with `+`, `-` and scalar `*` (such as `Vector3`). |
| `Easing` | linear, quad, cubic, quart, sine, expo, back (each In/Out/InOut), elasticOut, bounceOut, `lerp`. Ends are exact: `f(0) = 0`, `f(1) = 1`. |
| `Shake` | Trauma-based shake: `amount = trauma ^ exponent`, smooth hashed value noise per axis, linear decay. Deterministic per seed. |
| `HitStop` | Overlapping time-scale requests (0 = frozen). The strongest active request wins. Returns the exact game time that passed inside a real-time step. |
| `Squash` | Stretch along one axis, compensate the others so volume (3D) or area (2D) stays constant. |
| `CameraRig` | Combines HitStop, Shake and a recoil Spring into one camera offset per frame. Shake runs on real time, recoil on game time. Rejects bad frame times (0, negative, NaN, infinite). |
| `FeelLoop` | Drives a rig from an adapter once per frame. Removes last frame's offset before other camera code runs, so offsets never accumulate. |
| `HeadlessAdapter` | Scripted-time adapter for tests and tools: `step(dt)`, `runFixed(hz, seconds)`, `runSequence(dts)`. |
| `RobloxAdapter` | The only module that touches the engine: `BindToRenderStep` at `Camera - 1` and `Camera + 1`, reads and writes `Camera.CFrame`. Client only. Not run in Studio. |

The kit modules never `require` each other. `CameraRig`, `FeelLoop` and the test
suites receive their dependencies as arguments, so the same files load under
Lune (string requires) and Roblox (ModuleScript requires).

## Install

Tools are pinned in `rokit.toml` (Lune 0.11.2, Rojo 7.7.1, selene 0.33.0).

```sh
rokit install
```

To use the kit in a Roblox project, copy `src/` into your project (for example
as `ReplicatedStorage.FeelKit` through Rojo). There is no package release.

## Usage

Headless (runs as is: `lune run examples/headless`):

```luau
local rig = CameraRig.new({ Spring = Spring, Shake = Shake, HitStop = HitStop })
local adapter = HeadlessAdapter.new()
local loop = FeelLoop.start(adapter, rig, function(dt, offset, rotation)
	-- offset in studs, rotation in radians (x = pitch, y = yaw, z = roll)
end)

rig:hit(0.8, 0.08, 0)              -- trauma 0.8, freeze game time for 80 ms
rig:kick({ x = 2, y = 0, z = 0 })  -- recoil impulse, rad/s
adapter.runFixed(60, 1)            -- one second at 60 fps
loop:stop()
```

The pieces also work on their own:

```luau
local s = Spring.new(0, 4, 0.5)    -- value, frequency (Hz), damping ratio
s:setTarget(10)
local x = s:step(dt)

local shake = Shake.new({ maxOffset = { x = 0.4, y = 0.4, z = 0 } })
shake:addTrauma(0.5)
local offset, rotation = shake:update(dt)

local k = Easing.lerp(0, 1, t, Easing.backOut)
```

Roblox client (written from the API reference, **not run in Studio**):

```luau
local FeelKit = game:GetService("ReplicatedStorage").FeelKit
local Spring, Shake, HitStop = require(FeelKit.Spring), require(FeelKit.Shake), require(FeelKit.HitStop)
local rig = require(FeelKit.CameraRig).new({ Spring = Spring, Shake = Shake, HitStop = HitStop })
local loop = require(FeelKit.FeelLoop).start(require(FeelKit.RobloxAdapter).new(), rig)
-- on a hit:
rig:hit(0.6, 0.06, 0)
```

`examples/roblox/StudioSmokeTest.client.luau` is a longer example that also runs
the test suites in-engine and checks the live camera against the analytic
reference. Build a place file for it with:

```sh
rojo build examples/roblox/example.project.json -o build/feelkit-example.rbxl
```

## Design notes

- **Closed form, not Euler.** `Spring.step(dt)` applies the exact solution of
  `x'' + 2ζωx' + ω²(x - target) = 0` over `dt`. `step(a)` then `step(b)` equals
  `step(a + b)` up to rounding, so the frame rate does not change the motion and
  large steps stay stable.
- **No dt clamp by default.** Because every integrator is exact, a 250 ms hitch
  is as stable as a 4 ms frame. A clamp would only make the camera fall behind
  real time. `CameraRig` accepts `maxDt` for callers who want that trade.
- **Bad frame times are no-ops.** `CameraRig` treats 0, negative, NaN and
  infinite `dt` as "nothing happened". `Spring.step(math.huge)` and
  `Shake.update(math.huge)` are not safe on their own, so this guard is the one
  place that protects them.
- **Hit-stop integrates the scale.** If a hit-stop ends part-way through a frame,
  only that part of the frame is slowed, so total game time is the same at any
  frame rate.
- **Offsets do not accumulate.** `FeelLoop` remembers the pose it based its write
  on and restores it before other camera code runs, instead of computing an
  inverse. Other camera scripts never see the shaken pose.
- **Exact rest.** Once shake and recoil die out, the offset is exactly zero and
  the camera holds exactly its base pose.

## Tests

All results below were measured on Windows 11 with Lune 0.11.2.

| Command | What it checks | Result |
| --- | --- | --- |
| `lune run tests/run_tests 4242 1000` | 25 properties of Spring, Easing, Shake, HitStop and Squash, 1000 random cases each, run twice (modules passed as a table, and as a folder path) | 25/25 passed in both forms, 25,000 cases per form, 6 to 11 s across my runs |
| `lune run tests/run_framerate` | 8 end-to-end tests through HeadlessAdapter, FeelLoop and CameraRig at 30/60/144/240 Hz, jittered frames, a 250 ms hitch and bad frame times, against a reference written independently of the kit | 8/8 passed, 200 cases each, 6 to 11 s across my runs |
| `python tools/mutation_check.py` | Plants 14 known bugs one at a time (Euler instead of closed form, damping not scaled by dt, decay per frame, dt clamps, missing restore, and more) and runs the frame-rate suite on each | 14/14 killed (the suite failed on every planted bug), about a minute |
| `lune run tests/run_example_standin` | Runs the Roblox example under strict stand-in engine objects with jittered frames and a hitch | `RESULT: PASS (12 checks passed, 0 failed)` |
| `python tools/example_controls.py` | Runs the example at several frame patterns (must pass) and against 6 mutated kits (must fail) | 7/7 expected passes, 6/6 expected failures |

Arguments: `run_tests [seed] [casesPerProperty] [moduleDir]` and
`run_framerate [seed] [casesPerTest] [moduleDir]`. `moduleDir` is relative to
the repository root and defaults to `src`.

A test that has never been seen to fail proves little. That is why the mutation
check exists: each planted bug must make the suite fail, and the run reports the
first failing check for each one.

## Layout

```
src/                     the kit (9 modules)
tests/
  PropertySuite.luau     25 property tests (pure Luau, also loadable in Roblox)
  FrameRateSuite.luau    8 frame-rate tests (pure Luau, also loadable in Roblox)
  run_tests.luau         Lune runner for the property suite
  run_framerate.luau     Lune runner for the frame-rate suite
  run_example_standin.luau  runs the Roblox example under stand-in engine objects
tools/
  mutants.py             the 14 planted bugs
  mutation_check.py      runs the frame-rate suite against each mutant
  example_controls.py    pass/fail controls for the Roblox example
  sample_curves.luau     prints CSV sampled from the real modules
  plot_curves.py         draws docs/curves.png from that CSV (numpy + Pillow)
examples/
  headless.luau          minimal Lune example
  roblox/                Rojo project + client smoke test (not run in Studio)
docs/curves.png
```

## Known limitations

- **Never run inside Roblox Studio.** `RobloxAdapter` and the Studio example
  were written from the official API reference and run only under Lune with
  stand-in engine objects. The stand-ins check that only documented member names
  are used, but they cannot show how the real engine orders render steps,
  stores `CFrame` values, or interacts with the default camera scripts.
- `HeadlessAdapter` poses add the six numbers. It is bookkeeping, not real 3D
  rotation composition; that is left to `RobloxAdapter` and `CFrame`.
- Lune's `Vector3` stores 32-bit components, so a `Vector3` spring agrees with
  the number spring to about 1e-7, not 1e-15. The Studio example allows for this.
- `Shake` uses its own hashed value noise, not `math.noise`, so it gives the same
  output on any Luau runtime. It has not been compared for look against other
  shake implementations.
- No package manager release (Wally or similar).
- CI runs on Ubuntu only; the Windows numbers above are from local runs.

## Future improvements

- Run the Studio example in a real place and record the output.
- Rotational spring for `CFrame` orientation (quaternion based).
- Publish as a Wally package.
- A mutation check for the property suite like the one for the frame-rate suite.

## How this was built

The code was largely written by AI agents (Claude Code) under my direction. I
set the scope, specified the behaviour and the tests I wanted (frame-rate
independence, exact rest, planted-bug checks), reviewed the output and the
test results, and rejected changes that did not meet the spec. The test numbers in this
README come from runs on my machine (Windows 11).

## License

MIT. See [LICENSE](LICENSE).
