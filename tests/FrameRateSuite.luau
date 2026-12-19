--[[
	FrameRateSuite: frame-rate independence tests for the feel kit, driven
	through HeadlessAdapter -> FeelLoop -> CameraRig -> (HitStop, Shake, Spring).

	Pure Luau, no require: the modules are passed in, so the same file runs
	under lune and inside Roblox.

	  local results = FrameRateSuite.run(D, seed, cases)
	  D = { Spring, Shake, HitStop, CameraRig, FeelLoop, HeadlessAdapter }
	  results = { { name, cases, ok, message, worst }, ... }
	  worst = largest error seen, as a fraction of that test's tolerance

	The reference (newReference) is written independently of the kit:
	  * recoil: the textbook under-damped solution, evaluated at game time
	  * game time: brute-force integral of the hit-stop intervals
	  * trauma: piecewise-linear decay, capped at 1 on every hit
	  * shake: maxOffset * trauma^exponent * intensity * noise(t * frequency)
	    (Shake.noise itself is taken from the kit: it is a pure function of
	    its input, and what is tested here is WHEN it is sampled)

	TOLERANCE (stated once, used everywhere): 1e-9 * scale, where
	  scale = 1 + (sum of |kick| over all kicks) / w      (w = 2*pi*recoil Hz)
	Offsets are studs, rotations radians.
]]

local FrameRateSuite = {}

FrameRateSuite.TOLERANCE = 1e-9
FrameRateSuite.RATES = { 30, 60, 144, 240 }
FrameRateSuite.JITTER_MIN = 0.004
FrameRateSuite.JITTER_MAX = 0.040
FrameRateSuite.HITCH = 0.250

local TAU = 2 * math.pi
local INF, NAN = math.huge, 0 / 0
local AXES = { "x", "y", "z" }
-- per-channel seed offsets used by Shake.update (offset x,y,z then rotation x,y,z)
local CHANNEL = { x = 0, y = 1009, z = 2003 }
local CHANNEL_ROT = { x = 3001, y = 4001, z = 5003 }

-- xorshift32 stream (same generator as the property suite)
local function newRng(seed: number)
	local s = bit32.bxor(seed % 0x100000000, 0x9E3779B9)
	if s == 0 then s = 1 end
	local self = {}
	local function nextU()
		s = bit32.bxor(s, bit32.lshift(s, 13))
		s = bit32.bxor(s, bit32.rshift(s, 17))
		s = bit32.bxor(s, bit32.lshift(s, 5))
		return s / 0x100000000
	end
	for _ = 1, 8 do nextU() end
	setmetatable(self, { __call = function(_, a, b)
		local u = nextU()
		if a then return a + (b - a) * u end
		return u
	end })
	function self:int(n) return math.floor(nextU() * n) + 1 end
	function self:log(a, b) return math.exp(math.log(a) + (math.log(b) - math.log(a)) * nextU()) end
	function self:pick(t) return t[self:int(#t)] end
	return self
end
FrameRateSuite.newRng = newRng

local function isFinite(v) return type(v) == "number" and v == v and v ~= INF and v ~= -INF end
local function check(cond, fmt, ...)
	if not cond then error(string.format(fmt, ...), 0) end
end

------------------------------------------------------------------ reference

-- cfg = { shake = Shake.Config, recoilFrequency, recoilDamping (< 1), hitStop = { maxDuration, minScale } }
-- Events are added in time order with ref.addEvent(t, ev):
--   ev = { trauma = number?, stop = { d = seconds, s = scale }?, kick = { x, y, z }? }
function FrameRateSuite.newReference(Shake: any, cfg: any)
	local sh = cfg.shake or {}
	local decay, exponent = sh.decay or 1, sh.exponent or 2
	local frequency, intensity = sh.frequency or 12, math.clamp(sh.intensity or 1, 0, 1)
	local maxOffset = sh.maxOffset or { x = 0.5, y = 0.5, z = 0 }
	local maxRotation = sh.maxRotation or { x = math.rad(2), y = math.rad(2), z = math.rad(4) }
	local seed = math.floor(sh.seed or 1) % 0x100000000
	local hs = cfg.hitStop or {}
	local maxDuration, minScale = hs.maxDuration or 0.5, hs.minScale or 0

	local zeta = cfg.recoilDamping or 0.45
	assert(zeta > 0 and zeta < 1, "reference covers under-damped recoil only")
	local w = TAU * (cfg.recoilFrequency or 7)
	local a = zeta * w
	local wd = w * math.sqrt(1 - zeta * zeta)

	local ref = { w = w, a = a, wd = wd, kickSum = 0, kickAbs = { x = 0, y = 0, z = 0 } }
	local traumaT, traumaV = 0, 0 -- time and value of trauma right after the last hit
	local stops: { { start: number, stop: number, scale: number } } = {}
	local g0 = 0 -- game time of the last kick
	local x0 = { x = 0, y = 0, z = 0 }
	local v0 = { x = 0, y = 0, z = 0 }

	local function scaleAt(t: number): number
		local s = 1
		for _, q in stops do
			if q.start <= t and t < q.stop and q.scale < s then s = q.scale end
		end
		return s
	end

	-- integral of the time scale over [0, t], by cutting at every interval edge
	function ref.gameTime(t: number): number
		local cuts = { 0, t }
		for _, q in stops do
			if q.start > 0 and q.start < t then table.insert(cuts, q.start) end
			if q.stop > 0 and q.stop < t then table.insert(cuts, q.stop) end
		end
		table.sort(cuts)
		local total = 0
		for i = 1, #cuts - 1 do
			local lo, hi = cuts[i], cuts[i + 1]
			if hi > lo then total += (hi - lo) * scaleAt((lo + hi) / 2) end
		end
		return total
	end

	function ref.trauma(t: number): number
		return math.max(0, traumaV - decay * (t - traumaT))
	end

	-- recoil position and velocity (per axis) at game time g >= g0
	local function recoilAt(g: number)
		local tau = g - g0
		local e, c, s = math.exp(-a * tau), math.cos(wd * tau), math.sin(wd * tau)
		local x, v = {}, {}
		for _, k in AXES do
			x[k] = e * (x0[k] * c + (v0[k] + a * x0[k]) / wd * s)
			v[k] = e * (v0[k] * c - (a * v0[k] + w * w * x0[k]) / wd * s)
		end
		return x, v
	end

	function ref.addEvent(t: number, ev: any)
		if ev.trauma and ev.trauma > 0 then
			traumaV = math.min(1, ref.trauma(t) + ev.trauma)
			traumaT = t
		end
		if ev.kick then
			local g = ref.gameTime(t)
			local x, v = recoilAt(g)
			for _, k in AXES do
				v[k] += ev.kick[k]
				ref.kickSum += math.abs(ev.kick[k])
				ref.kickAbs[k] += math.abs(ev.kick[k])
			end
			g0, x0, v0 = g, x, v
		end
		if ev.stop then
			local s = math.max(minScale, math.min(1, ev.stop.s))
			if ev.stop.d > 0 and s < 1 then
				table.insert(stops, { start = t, stop = t + math.min(ev.stop.d, maxDuration), scale = s })
			end
		end
	end

	-- Expected camera offset and rotation at real time t.
	function ref.at(t: number)
		local tr = ref.trauma(t)
		local amount = tr ^ exponent * intensity
		local x = t * frequency
		local recoil = recoilAt(ref.gameTime(t))
		local o, r = {}, {}
		for _, k in AXES do
			o[k] = maxOffset[k] * amount * Shake.noise(x, seed + CHANNEL[k])
			r[k] = maxRotation[k] * amount * Shake.noise(x, seed + CHANNEL_ROT[k]) + recoil[k]
		end
		return o, r, tr
	end

	function ref.scale(): number
		return 1 + ref.kickSum / w
	end

	-- hard bounds that hold at every instant, whatever the frame times were
	function ref.bounds()
		local bo, br = {}, {}
		for _, k in AXES do
			bo[k] = maxOffset[k] * intensity
			br[k] = maxRotation[k] * intensity + ref.kickAbs[k] / wd
		end
		return bo, br
	end

	-- real time after which shake is exactly zero
	function ref.shakeEnd(): number
		return traumaT + traumaV / decay
	end

	return ref
end

------------------------------------------------------------------ scenarios

-- Events sit on multiples of 1/6 s: the only times that are frame boundaries
-- at 30, 60, 144 and 240 Hz alike (gcd = 6).
local function randScenario(r, opts: any?)
	local o = opts or {}
	local cfg = {
		shake = {
			decay = r(0.4, 2), exponent = if r() < 0.8 then 2 else 3, frequency = r(2, 25),
			maxOffset = { x = r(0, 2), y = r(0, 2), z = r(0, 2) },
			maxRotation = { x = r(0, 0.3), y = r(0, 0.3), z = r(0, 0.3) },
			intensity = if r() < 0.5 then 1 else r(0.2, 1), seed = r:int(1e6),
		},
		recoilFrequency = if o.fastRecoil then r(2, 10) else r:log(1, 10),
		recoilDamping = if o.fastRecoil then r(0.4, 0.9) else r(0.1, 0.9),
	}
	local function kick() return { x = r(-3, 3), y = r(-3, 3), z = r(-3, 3) } end
	local function stop() return { d = r(0.03, 0.2), s = r:pick({ 0, 0.05, r(0, 0.6) }) } end
	local k1 = 1 + r:int(2) -- 2 or 3 sixths: leaves >= 1/3 s after t = 0
	local k2 = k1 + r:int(3)
	local events = {
		{ k = 0, trauma = r(0.3, 1), stop = stop(), kick = kick() },
		{ k = k1, trauma = r(0.1, 0.8), stop = if r() < 0.5 then stop() else nil, kick = if r() < 0.5 then kick() else nil },
		{ k = k2, trauma = if r() < 0.5 then r(0.1, 0.5) else nil, kick = kick() },
	}
	for _, ev in events do ev.t = ev.k / 6 end
	return { cfg = cfg, events = events, tailK = o.tailK or 9 } -- tail: 1.5 s after the last event
end

local function applyEvent(rig, ev)
	rig:hit(ev.trauma, if ev.stop then ev.stop.d else nil, if ev.stop then ev.stop.s else nil)
	if ev.kick then rig:kick(ev.kick) end
end

-- Appends frame times that sum to `length`: jittered 4..40 ms, and one
-- HITCH-long frame starting at the first frame boundary >= hitchAt (if given).
-- Returns the number of hitch frames written (0 or 1).
local function jitterSegment(r, length: number, out: { number }, hitchAt: number?): number
	local t, hitches = 0, 0
	while length - t > 1e-9 do
		local dt = r(FrameRateSuite.JITTER_MIN, FrameRateSuite.JITTER_MAX)
		if hitchAt and hitches == 0 and t >= hitchAt and t + FrameRateSuite.HITCH <= length then
			dt = FrameRateSuite.HITCH
			hitches = 1
		end
		if t + dt > length then dt = length - t end
		table.insert(out, dt)
		t += dt
	end
	return hitches
end

-- Runs one scenario through adapter -> loop -> rig and checks every frame
-- against the reference. plan(segmentIndex, length) returns the frame times
-- for the stretch between two events (or the tail). Returns worst error / tol,
-- plus rig, handle and reference for extra assertions.
local function drive(D: any, scn: any, label: string, plan: (number, number) -> { number }, exactTime: ((number) -> number)?, adapterOpts: any?)
	local adapter = D.HeadlessAdapter.new(adapterOpts)
	local rig = D.CameraRig.new(D, scn.cfg)
	local ref = FrameRateSuite.newReference(D.Shake, scn.cfg)
	local t, frame, worst = 0, 0, 0
	local tol, bo, br = 0, nil, nil
	local handle = D.FeelLoop.start(adapter, rig, function(dt, o, r)
		frame += 1
		if isFinite(dt) and dt > 0 then t += dt end
		local tRef = if exactTime then exactTime(frame) else t
		local eo, er = ref.at(tRef)
		for _, k in AXES do
			check(isFinite(o[k]) and isFinite(r[k]), "%s: frame %d (t=%.4f dt=%s) output not finite", label, frame, tRef, tostring(dt))
			check(math.abs(o[k]) <= bo[k] * (1 + 1e-12), "%s: frame %d offset.%s %.6g exceeds hard bound %.6g", label, frame, k, o[k], bo[k])
			check(math.abs(r[k]) <= br[k] * (1 + 1e-9) + 1e-12, "%s: frame %d rotation.%s %.6g exceeds hard bound %.6g", label, frame, k, r[k], br[k])
			local eo_, er_ = math.abs(o[k] - eo[k]), math.abs(r[k] - er[k])
			if not (eo_ <= tol and er_ <= tol) then
				error(string.format("%s: frame %d t=%.6f dt=%.6f %s: offset %.12g vs %.12g, rotation %.12g vs %.12g (tol %.3g)",
					label, frame, tRef, dt, k, o[k], eo[k], r[k], er[k], tol), 0)
			end
			worst = math.max(worst, eo_ / tol, er_ / tol)
		end
	end)
	local events = scn.events
	for i, ev in events do
		applyEvent(rig, ev)
		ref.addEvent(ev.t, ev)
		tol = FrameRateSuite.TOLERANCE * ref.scale()
		bo, br = ref.bounds()
		local nextT = if events[i + 1] then events[i + 1].t else ev.t + scn.tailK / 6
		adapter.runSequence(plan(i, nextT - ev.t))
		t = nextT -- land exactly on the event time (frame sums differ from it by rounding only)
	end
	return worst, rig, handle, ref, adapter
end

local function fixedPlan(hz: number)
	return function(_i: number, length: number): { number }
		local n = math.floor(length * hz + 0.5)
		return table.create(n, 1 / hz)
	end
end

local function totalTime(scn): number
	return scn.events[#scn.events].t + scn.tailK / 6
end

------------------------------------------------------------------ tests

function FrameRateSuite.build(D: any)
	local T = {}
	local function test(name, fn) table.insert(T, { name = name, fn = fn }) end
	local RATES = FrameRateSuite.RATES

	test("fixed step 30/60/144/240 Hz: camera offset and rotation match the analytic reference on EVERY frame (tol 1e-9 of scale); end state agrees across rates", function(r)
		local scn = randScenario(r)
		local worst = 0
		local ends = {}
		for _, hz in RATES do
			local w, rig = drive(D, scn, `{hz} Hz`, fixedPlan(hz), function(frame) return frame / hz end)
			worst = math.max(worst, w)
			local o, rot = rig:update(0) -- dt = 0: returns the current output
			table.insert(ends, { o.x, o.y, o.z, rot.x, rot.y, rot.z, rig.gameTime })
			check(rig.realTime > totalTime(scn) - 1e-9 and rig.realTime < totalTime(scn) + 1e-9, "%d Hz: real time %.12g, expected %.12g", hz, rig.realTime, totalTime(scn))
		end
		local tol = 2e-9 * (1 + 27 / TAU) -- 2 * tolerance at the largest possible scale
		for i = 2, #ends do
			for j, v in ends[i] do
				check(math.abs(v - ends[1][j]) <= tol, "end state channel %d differs between %d Hz and %d Hz: %.12g vs %.12g", j, RATES[i], RATES[1], v, ends[1][j])
			end
		end
		return worst
	end)

	test("jittered frames (4-40 ms, random): every frame matches the analytic reference (tol 1e-9 of scale)", function(r)
		local scn = randScenario(r)
		local worst = 0
		for run = 1, 3 do
			local lo, hi = INF, 0
			local w = drive(D, scn, `jitter run {run}`, function(_i, length)
				local dts = {}
				jitterSegment(r, length, dts)
				for _, dt in dts do lo = math.min(lo, dt); hi = math.max(hi, dt) end
				return dts
			end)
			check(hi > 0.030 and hi <= 0.040 and lo < 0.012, "jitter did not cover the range: min %.4f max %.4f", lo, hi)
			worst = math.max(worst, w)
		end
		return worst
	end)

	test("single 250 ms hitch inside jittered frames (at t=0 across the hit-stop, between events, or in the tail): finite, inside hard bounds, and still on the reference", function(r)
		local scn = randScenario(r)
		local where = r:int(3) -- 1: first frame, 2: before the second event, 3: after the last event
		local hitches = 0
		local worst, rig, handle = drive(D, scn, `hitch placement {where}`, function(i, length)
			local dts = {}
			if where == 1 and i == 1 then
				hitches += jitterSegment(r, length, dts, 0)
			elseif (where == 2 and i == 1) or (where == 3 and i == #scn.events) then
				hitches += jitterSegment(r, length, dts, r(0, length - 0.30))
			else
				jitterSegment(r, length, dts)
			end
			return dts
		end)
		check(hitches == 1, "test bug: %d hitch frames were generated", hitches)
		check(handle.maxDt == FrameRateSuite.HITCH, "loop saw max dt %.6f, expected the %.3f s hitch (was it clamped?)", handle.maxDt, FrameRateSuite.HITCH)
		check(rig.rejectedFrames == 0, "a valid frame was rejected")
		check(math.abs(rig.realTime - totalTime(scn)) <= 1e-9, "real time %.12g after the hitch, expected %.12g (time was lost)", rig.realTime, totalTime(scn))
		return worst
	end)

	test("hit-stop game time through the loop equals the exact integral at 30/60/144/240 Hz, jittered, and with a hitch (tol 1e-9 s)", function(r)
		local scn = randScenario(r)
		local expected
		local worst = 0
		local plans = {}
		for _, hz in RATES do table.insert(plans, { `{hz} Hz`, fixedPlan(hz) }) end
		table.insert(plans, { "jitter", function(_i, length) local d = {}; jitterSegment(r, length, d); return d end })
		table.insert(plans, { "hitch at t=0", function(i, length) local d = {}; jitterSegment(r, length, d, if i == 1 then 0 else nil); return d end })
		for _, p in plans do
			local _, rig, _, ref = drive(D, scn, p[1], p[2])
			expected = expected or ref.gameTime(totalTime(scn))
			local err = math.abs(rig.gameTime - expected)
			check(err <= 1e-9, "%s: game time %.12g, exact %.12g", p[1], rig.gameTime, expected)
			check(rig.gameTime <= rig.realTime + 1e-12, "%s: game time ran ahead of real time", p[1])
			check(expected < totalTime(scn) - 1e-3, "test bug: scenario has no effective hit-stop")
			worst = math.max(worst, err / 1e-9)
		end
		return worst
	end)

	test("repeated hits never stack past the cap: |offset| <= maxOffset * intensity on every frame, and output is exactly 0 from (last hit + trauma / decay) on", function(r)
		local scn = randScenario(r)
		local hits = 4 + r:int(12)
		local events = {}
		for i = 1, hits do
			events[i] = { k = i - 1, t = (i - 1) / 6, trauma = r(0.2, 1) }
		end
		scn.events = events
		scn.tailK = 18 -- 3 s: longer than 1 / decay (max 2.5 s)
		local plan = if r() < 0.5 then fixedPlan(r:pick(RATES)) else function(_i, length) local d = {}; jitterSegment(r, length, d); return d end
		local worst, rig, _, ref = drive(D, scn, "stacking", plan)
		check(ref.shakeEnd() < totalTime(scn) - 0.1, "test bug: scenario ends before the shake does")
		check(rig.shake.trauma == 0, "trauma %.17g left %.2f s after the shake should have ended", rig.shake.trauma, totalTime(scn) - ref.shakeEnd())
		local o, rot = rig:update(1 / 60)
		for _, k in AXES do
			check(o[k] == 0 and rot[k] == 0, "output not exactly zero after the shake ended (%s: %.17g, %.17g)", k, o[k], rot[k])
		end
		return worst
	end)

	test("returns to rest: once shake and recoil have died out the offset is EXACTLY zero, rig:isIdle() is true, and the camera holds exactly its base pose (static camera and a camera rewritten every frame)", function(r)
		local scn = randScenario(r, { fastRecoil = true, tailK = 60 }) -- 10 s tail
		local base = { x = r(-500, 500), y = r(0, 200), z = r(-500, 500), rx = r(-1, 1), ry = r(-3, 3), rz = 0 }
		local plan = function(_i, length) local d = {}; jitterSegment(r, length, d); return d end
		-- regime 1: nobody else writes the camera (CameraType Scriptable)
		local worst, rig, handle, _, adapter = drive(D, scn, "static camera", plan, nil, { pose = base })
		check(rig:isIdle(), "rig not idle 10 s after the last event")
		local o, rot = rig:update(1 / 60)
		for _, k in AXES do
			check(o[k] == 0 and rot[k] == 0, "idle output not exactly zero (%s: %.17g, %.17g)", k, o[k], rot[k])
		end
		check(adapter.samePose(adapter.readCamera(), base), "static camera did not return to its base pose (offset accumulated)")
		check(handle.foreign == 0, "static camera: loop reported %d foreign writes", handle.foreign)
		-- regime 2: other camera code moves the camera every frame, building on
		-- whatever pose it finds (worst case: any offset left behind would stick)
		local function controller(pose, dt)
			local step = if isFinite(dt) and dt > 0 then dt else 0
			pose.x += 3 * step; pose.ry += 0.5 * step
			return pose
		end
		local clean = D.HeadlessAdapter.new({ pose = base, controller = controller }) -- same controller, no feel loop
		local a2 = D.HeadlessAdapter.new({ pose = base, controller = controller })
		local rig2 = D.CameraRig.new(D, scn.cfg)
		local frames, moved = 0, false
		local h2 = D.FeelLoop.start(a2, rig2, function(_dt, o2, r2, basePose, written)
			frames += 1
			check(a2.samePose(basePose, clean.readCamera()), "frame %d: the other camera code saw the feel offset (base pose differs from a run without the loop)", frames)
			local expect = if o2.x ~= 0 or o2.y ~= 0 or o2.z ~= 0 or r2.x ~= 0 or r2.y ~= 0 or r2.z ~= 0
				then a2.offsetPose(basePose, o2.x, o2.y, o2.z, r2.x, r2.y, r2.z) else basePose
			check(a2.samePose(written, expect), "frame %d: camera was not base + offset", frames)
			if not a2.samePose(written, basePose) then moved = true end
		end)
		for i, ev in scn.events do
			applyEvent(rig2, ev)
			local nextT = if scn.events[i + 1] then scn.events[i + 1].t else ev.t + scn.tailK / 6
			for _, dt in plan(i, nextT - ev.t) do
				clean.step(dt)
				a2.step(dt)
			end
		end
		check(moved, "test bug: the offset never moved the camera")
		check(rig2:isIdle() and a2.samePose(a2.readCamera(), clean.readCamera()), "moving camera did not end on the clean pose")
		check(h2.restores == frames - 1 and h2.foreign == 0, "restores %d, foreign %d, frames %d", h2.restores, h2.foreign, frames)
		-- stop() in the middle of a shake takes the offset off the camera
		rig2:hit(1); rig2:kick({ x = 1, y = 1, z = 1 })
		clean.step(1 / 60); a2.step(1 / 60)
		check(not a2.samePose(a2.readCamera(), clean.readCamera()), "test bug: no offset to remove")
		h2:stop()
		check(a2.samePose(a2.readCamera(), clean.readCamera()), "stop() left an offset on the camera")
		local before = h2.frames
		a2.step(1 / 60)
		check(h2.frames == before, "loop still running after stop()")
		return worst
	end)

	test("bad frame times (0, negative, NaN, +inf, -inf) are no-op frames: nothing advances, output stays finite and on the reference", function(r)
		local scn = randScenario(r)
		local bad = 0
		local worst, rig, handle = drive(D, scn, "bad dt", function(_i, length)
			local dts = {}
			jitterSegment(r, length, dts)
			local out = {}
			for _, dt in dts do
				if r() < 0.2 then
					local b = r:pick({ 0, -r(0, 1), NAN, INF, -INF })
					if b ~= 0 then bad += 1 end
					table.insert(out, b)
				end
				table.insert(out, dt)
			end
			return out
		end)
		check(bad > 0, "test bug: no bad frames generated")
		check(rig.rejectedFrames == bad, "rig rejected %d frames, %d bad frames were sent", rig.rejectedFrames, bad)
		check(math.abs(rig.realTime - totalTime(scn)) <= 1e-9 and isFinite(rig.gameTime), "real time %.12g, expected %.12g", rig.realTime, totalTime(scn))
		check(isFinite(rig.shake.time) and isFinite(rig.hitStop.now), "a bad dt leaked into module state")
		check(isFinite(handle.elapsed) and handle.maxDt <= FrameRateSuite.JITTER_MAX, "loop statistics polluted by a bad dt")
		return worst
	end)

	test("headless driver bookkeeping: runFixed(hz, T) gives hz*T frames of exactly 1/hz; the loop's frame count, elapsed, min and max dt are exact; unbind stops the callbacks", function(r)
		local scn = randScenario(r)
		local k = r:int(12) -- T = k / 6 s
		for _, hz in RATES do
			local adapter = D.HeadlessAdapter.new()
			local rig = D.CameraRig.new(D, scn.cfg)
			local seen = 0
			local handle = D.FeelLoop.start(adapter, rig, function(dt)
				seen += 1
				check(dt == 1 / hz, "frame dt %.17g, expected %.17g", dt, 1 / hz)
			end)
			local n = adapter.runFixed(hz, k / 6)
			check(n == k * hz / 6 and seen == n and handle.frames == n and adapter.frameCount() == n, "%d Hz for %d/6 s: %d frames, expected %d", hz, k, seen, k * hz / 6)
			check(math.abs(handle.elapsed - k / 6) <= 1e-9 and math.abs(adapter.clock() - k / 6) <= 1e-9, "elapsed %.12g, expected %.12g", handle.elapsed, k / 6)
			check(handle.minDt == 1 / hz and handle.maxDt == 1 / hz, "min/max dt wrong")
			check(math.abs(rig.realTime - k / 6) <= 1e-9, "rig real time %.12g", rig.realTime)
			handle:stop()
			adapter.step(1 / hz)
			check(seen == n, "callback ran after stop()")
		end
		local dts, sum, hi = {}, 0, 0
		for i = 1, 5 + r:int(40) do dts[i] = r(0.004, 0.04); sum += dts[i]; hi = math.max(hi, dts[i]) end
		local adapter = D.HeadlessAdapter.new()
		local handle = D.FeelLoop.start(adapter, D.CameraRig.new(D, scn.cfg))
		check(adapter.runSequence(dts) == #dts and handle.frames == #dts, "runSequence frame count")
		check(math.abs(handle.elapsed - sum) <= 1e-12 and handle.maxDt == hi, "runSequence elapsed / max dt")
		return 0
	end)

	return T
end

-- Runs every test `cases` times; each test has its own random stream.
function FrameRateSuite.run(D: any, seed: number, cases: number)
	local ok, T = pcall(FrameRateSuite.build, D)
	if not ok then
		return { { name = "build frame-rate suite", cases = 0, ok = false, message = tostring(T), worst = 0 } }
	end
	local results = {}
	for index, t in T do
		local r = newRng(seed + index * 104729)
		local res = { name = t.name, cases = 0, ok = true, message = nil :: string?, worst = 0 }
		for i = 1, cases do
			local good, out = pcall(t.fn, r, i)
			res.cases = i
			if not good then
				res.ok = false
				res.message = `case {i}: {out}`
				break
			end
			if type(out) == "number" and out > res.worst then res.worst = out end
		end
		table.insert(results, res)
	end
	return results
end

return FrameRateSuite
