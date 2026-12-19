--[[
	StudioSmokeTest (CLIENT script) for the feel kit.

	STATUS: NOT RUN IN ROBLOX STUDIO. It was written without Studio. It parses
	and runs to the end under Lune with stand-in engine objects
	(tests/run_example_standin.luau), which says nothing about real engine
	behaviour. Treat it as an unverified usage example.

	Easiest setup: rojo build examples/roblox/example.project.json -o build/feelkit-example.rbxl
	then open that file in Studio. By hand, in a new empty place:
	  ReplicatedStorage
	    FeelKit                (Folder)
	      Spring, Easing, Shake, HitStop, Squash, CameraRig, FeelLoop,
	      HeadlessAdapter, RobloxAdapter, PropertySuite, FrameRateSuite   (ModuleScripts)
	      StudioSmokeTest      (Script, RunContext = Client)   <- this file
	  With Script Sync the file name "StudioSmokeTest.client.luau" becomes exactly
	  that Script. Pasted by hand it also works as a LocalScript in
	  StarterPlayer > StarterPlayerScripts (it then finds ReplicatedStorage.FeelKit).

	What it does, in order (about 10 seconds after Play):
	  1. requires the 11 kit modules
	  2. runs the 25 pure property tests in-engine (PROPERTY_CASES cases each)
	  3. runs the 8 frame-rate tests in-engine through the headless adapter
	  4. LIVE: drives the real camera through RobloxAdapter for LIVE_SECONDS and
	     checks every frame against the analytic reference
	  5. INFO only: 2 more seconds with the default camera mode
	Every line starts with "[FeelKit]". The last line is "[FeelKit] RESULT: PASS"
	or "[FeelKit] RESULT: FAIL".

	Engine names used (each checked against the official API reference):
	  game:GetService, RunService:IsClient, ReplicatedStorage, script.Parent,
	  Instance:FindFirstChild, Instance:WaitForChild, require(ModuleScript),
	  workspace.CurrentCamera, Camera.CFrame, Camera.CameraType,
	  Enum.CameraType.Scriptable, Vector3.new, Vector3.zero, Vector3.X/Y/Z,
	  Vector3:Dot, CFrame:ToObjectSpace, CFrame:ToEulerAnglesXYZ, CFrame.Position,
	  CFrame.LookVector, task.wait, os.clock, print, warn
	  (RunService:BindToRenderStep / UnbindFromRenderStep / PreRender /
	  PreSimulation / PostSimulation and CFrame.new / CFrame.Angles /
	  CFrame:GetComponents are used inside RobloxAdapter)
]]

local SEED = 20261217
local PROPERTY_CASES = 200 -- per property (25 properties)
local FRAMERATE_CASES = 10 -- per test (8 tests)
local LIVE_SECONDS = 5
local INFO_SECONDS = 2

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local passed, failed = 0, 0
local function pass(text: string)
	passed += 1
	print("[FeelKit] PASS  " .. text)
end
local function fail(text: string)
	failed += 1
	warn("[FeelKit] FAIL  " .. text)
end
local function report(ok: boolean, text: string)
	if ok then pass(text) else fail(text) end
end
local function info(text: string)
	print("[FeelKit] INFO  " .. text)
end
-- largest absolute value seen; a NaN counts as infinitely bad (math.max may drop a NaN)
local function worse(current: number, ...: number): number
	for i = 1, select("#", ...) do
		local v = math.abs((select(i, ...)))
		if v ~= v then
			return math.huge
		elseif v > current then
			current = v
		end
	end
	return current
end

local function main()
	if not RunService:IsClient() then
		fail("this script must run on the client (Script with RunContext = Client, or a LocalScript)")
		return
	end

	---------------------------------------------------------------- 1. require
	local kit = script.Parent
	if kit == nil or kit:FindFirstChild("Spring") == nil then
		kit = ReplicatedStorage:WaitForChild("FeelKit", 10)
	end
	if kit == nil then
		fail("no FeelKit folder next to this script or in ReplicatedStorage")
		return
	end
	local NAMES = { "Spring", "Easing", "Shake", "HitStop", "Squash", "CameraRig", "FeelLoop",
		"HeadlessAdapter", "RobloxAdapter", "PropertySuite", "FrameRateSuite" }
	local M = {}
	local loaded = 0
	for _, name in NAMES do
		local module = kit:WaitForChild(name, 10)
		if module == nil then
			fail(`ModuleScript "{name}" not found in FeelKit`)
		else
			local ok, result = pcall(require, module)
			if ok then
				M[name] = result
				loaded += 1
			else
				fail(`require({name}) raised: {result}`)
			end
		end
	end
	report(loaded == #NAMES, `{loaded} of {#NAMES} kit modules required`)
	if loaded ~= #NAMES then
		return
	end

	---------------------------------------------------------------- 2. property tests
	local t0 = os.clock()
	local results = M.PropertySuite.run(M, SEED, PROPERTY_CASES)
	local good, cases = 0, 0
	for _, res in results do
		cases += res.cases
		if res.ok then
			good += 1
		else
			fail(`property: {res.name} -- {res.message}`)
		end
	end
	report(good == #results and #results == 25,
		string.format("pure property tests in-engine: %d of %d properties, %d cases, %.2f s", good, #results, cases, os.clock() - t0))
	task.wait()

	---------------------------------------------------------------- 3. frame-rate tests (headless adapter, in-engine)
	t0 = os.clock()
	results = M.FrameRateSuite.run(M, SEED, FRAMERATE_CASES)
	good, cases = 0, 0
	local worst = 0
	for _, res in results do
		cases += res.cases
		worst = math.max(worst, res.worst)
		if res.ok then
			good += 1
		else
			fail(`frame-rate: {res.name} -- {res.message}`)
		end
	end
	report(good == #results and #results == 8,
		string.format("frame-rate tests in-engine (30/60/144/240 Hz, jitter, 250 ms hitch): %d of %d tests, %d cases, worst error %.3g of tolerance, %.2f s",
			good, #results, cases, worst, os.clock() - t0))
	task.wait()

	---------------------------------------------------------------- 4. live: real camera, real frames
	local camera = workspace.CurrentCamera
	if camera == nil then
		fail("workspace.CurrentCamera is nil")
		return
	end
	local okAdapter, adapter = pcall(M.RobloxAdapter.new)
	if not okAdapter then
		fail(`RobloxAdapter.new raised: {adapter}`)
		return
	end

	local cfg = {
		shake = { decay = 1, exponent = 2, frequency = 12, intensity = 1, seed = 7,
			maxOffset = { x = 0.5, y = 0.5, z = 0.25 },
			maxRotation = { x = math.rad(2), y = math.rad(2), z = math.rad(4) } },
		recoilFrequency = 3,
		recoilDamping = 0.5,
	}
	local EVENT_0 = { trauma = 1, stop = { d = 0.10, s = 0 }, kick = { x = 1.5, y = -0.8, z = 0.4 } }
	local EVENT_1 = { trauma = 0.6, stop = { d = 0.15, s = 0.05 }, kick = { x = -1.0, y = 0.6, z = -0.3 } }
	local function apply(rig, ref, t: number, ev)
		rig:hit(ev.trauma, ev.stop.d, ev.stop.s)
		rig:kick(ev.kick)
		ref.addEvent(t, ev)
	end

	-- two plain springs stepped with the live frame times, against the textbook solution
	local F, Z = 2, 0.3
	local w = 2 * math.pi * F
	local a, wd = Z * w, w * math.sqrt(1 - Z * Z)
	local function analytic(t: number): number -- x0 = 1, v0 = 0, target 0
		return math.exp(-a * t) * (math.cos(wd * t) + a / wd * math.sin(wd * t))
	end
	local V0 = Vector3.new(1, -2, 0.5)

	local function live(seconds: number, label: string)
		local rig = M.CameraRig.new(M, cfg)
		local ref = M.FrameRateSuite.newReference(M.Shake, cfg)
		local scalar = M.Spring.new(1, F, Z)
		scalar:setTarget(0)
		local vector = M.Spring.new(V0, F, Z)
		vector:setTarget(Vector3.zero)

		local s = {
			t = 0, errRig = 0, errScalar = 0, errVector = 0, errPosition = 0, errRotation = 0,
			baseChanges = 0, firstBase = nil :: CFrame?, lastBase = nil :: CFrame?, done = false, secondHit = false,
			lastOffset = { 0, 0, 0, 0, 0, 0 }, moved = false, rig = rig, ref = ref,
			leftScriptable = 0, -- frames on which CameraType was not Scriptable
		}
		apply(rig, ref, 0, EVENT_0)
		s.handle = M.FeelLoop.start(adapter, rig, function(dt: number, o, r, base: CFrame, written: CFrame)
			if s.done then
				return
			end
			if dt > 0 then
				s.t += dt
			end
			local t = s.t
			-- rig output against the reference
			local eo, er = ref.at(t)
			s.errRig = worse(s.errRig, o.x - eo.x, o.y - eo.y, o.z - eo.z, r.x - er.x, r.y - er.y, r.z - er.z)
			-- plain springs against the analytic solution
			local expected = analytic(t)
			s.errScalar = worse(s.errScalar, scalar:step(dt) - expected)
			local v: Vector3 = vector:step(dt)
			s.errVector = worse(s.errVector, v.X - V0.X * expected, v.Y - V0.Y * expected, v.Z - V0.Z * expected)
			-- what the engine stored: written should be base moved by o and rotated by r
			local rel = base:ToObjectSpace(written)
			local p = rel.Position
			local rx, ry, rz = rel:ToEulerAnglesXYZ()
			s.errPosition = worse(s.errPosition, p.X - o.x, p.Y - o.y, p.Z - o.z)
			s.errRotation = worse(s.errRotation, rx - r.x, ry - r.y, rz - r.z)
			if o.x ~= 0 or r.x ~= 0 then
				s.moved = true
			end
			if s.lastBase ~= nil and not adapter.samePose(base, s.lastBase) then
				s.baseChanges += 1
			end
			if camera.CameraType ~= Enum.CameraType.Scriptable then
				s.leftScriptable += 1
			end
			s.firstBase = s.firstBase or base
			s.lastBase = base
			s.lastOffset = { o.x, o.y, o.z, r.x, r.y, r.z }
			if not s.secondHit and t >= 2 and seconds > 4 then
				s.secondHit = true
				apply(rig, ref, t, EVENT_1)
			end
			if t >= seconds then
				s.done = true
			end
		end, label)
		local started = os.clock()
		while not s.done and os.clock() - started < seconds + 20 do
			task.wait()
		end
		s.wall = os.clock() - started
		s.handle:stop()
		return s
	end

	-- 4a. Scriptable camera: nothing else should write the camera
	local originalType = camera.CameraType
	camera.CameraType = Enum.CameraType.Scriptable
	local startPose = camera.CFrame

	local counts = { render = 0, preSimulation = 0, postSimulation = 0 }
	local sums = { render = 0, preSimulation = 0, postSimulation = 0 }
	local disconnects = {}
	for kind in counts do
		table.insert(disconnects, adapter.onStep(kind, function(dt: number)
			counts[kind] += 1
			sums[kind] += dt
		end))
	end

	local s = live(LIVE_SECONDS, "FeelKitSmoke")
	for _, disconnect in disconnects do
		disconnect()
	end
	local h = s.handle
	local scale = s.ref.scale()

	report(s.done and h.frames >= 30,
		string.format("live frames: %d render-step frames in %.3f s of frame time (%.1f Hz average), wall clock %.3f s", h.frames, h.elapsed, h.frames / math.max(h.elapsed, 1e-9), s.wall))
	report(h.badFrames == 0 and h.minDt > 0,
		string.format("live frame times: min dt %.5f s, max dt %.5f s, %d unusable (0, negative, NaN or inf)", h.minDt, h.maxDt, h.badFrames))
	if h.maxDt > 0.1 then
		info(string.format("a hitch of %.3f s happened during the run; the kit does not clamp dt, so the checks below include it", h.maxDt))
	end
	report(s.errScalar <= 1e-9,
		string.format("number spring vs analytic solution: max error %.3g (limit 1e-9)", s.errScalar))
	report(s.errVector <= 1e-3,
		string.format("Vector3 spring vs analytic solution: max error %.3g (limit 1e-3; Vector3 components are expected to be 32-bit)", s.errVector))
	report(s.errRig <= 1e-9 * scale,
		string.format("camera rig (hit-stop + shake + recoil) vs reference on every live frame: max error %.3g (limit %.3g)", s.errRig, 1e-9 * scale))
	report(s.moved and s.errPosition <= 1e-3 and s.errRotation <= 1e-4,
		string.format("Camera.CFrame read back = base * offset: max position error %.3g studs (limit 1e-3), max rotation error %.3g rad (limit 1e-4)", s.errPosition, s.errRotation))
	local lo = s.lastOffset
	report(s.rig:isIdle() and lo[1] == 0 and lo[2] == 0 and lo[3] == 0 and lo[4] == 0 and lo[5] == 0 and lo[6] == 0,
		string.format("final offsets back to zero: offset (%.3g, %.3g, %.3g) studs, rotation (%.3g, %.3g, %.3g) rad, idle = %s",
			lo[1], lo[2], lo[3], lo[4], lo[5], lo[6], tostring(s.rig:isIdle())))
	report(s.lastBase ~= nil and adapter.samePose(camera.CFrame, s.lastBase),
		"no offset left on the camera after stop()")
	if s.leftScriptable == 0 then
		-- Scriptable for the whole run: the docs say the default camera scripts do
		-- not touch the camera, so the base pose must never have moved.
		report(s.baseChanges == 0 and h.foreign == 0 and adapter.samePose(camera.CFrame, startPose),
			string.format("camera is exactly at its start pose, nothing accumulated (base pose changed on %d frames, %d foreign writes)", s.baseChanges, h.foreign))
	else
		info(string.format("CameraType was changed away from Scriptable by something else on %d frames (base changed on %d frames, %d foreign writes); start-pose comparison skipped",
			s.leftScriptable, s.baseChanges, h.foreign))
	end
	info(string.format("CameraType at the end of the Scriptable run: %s", tostring(camera.CameraType)))
	info(string.format("events over the same window: PreRender %d (dt sum %.3f s), PreSimulation %d (%.3f s), PostSimulation %d (%.3f s), render-step binding %d (%.3f s)",
		counts.render, sums.render, counts.preSimulation, sums.preSimulation, counts.postSimulation, sums.postSimulation, h.frames, h.elapsed))

	-- 4b. INFO only: default camera mode, so the owner can see whether the
	-- default camera scripts and the feel offset get along. Nothing here can FAIL.
	camera.CameraType = originalType
	task.wait()
	local d = live(INFO_SECONDS, "FeelKitSmokeDefault")
	local turn = 0
	if d.firstBase ~= nil and d.lastBase ~= nil then
		turn = math.deg(math.acos(math.clamp(d.firstBase.LookVector:Dot(d.lastBase.LookVector), -1, 1)))
	end
	info(string.format("default camera mode (%s) for %.1f s: %d frames, base pose changed on %d, foreign writes %d, look direction turned %.4f deg (expect 0 if the mouse and character were still)",
		tostring(originalType), INFO_SECONDS, d.handle.frames, d.baseChanges, d.handle.foreign, turn))
end

local ok, err = pcall(main)
if not ok then
	fail("script error: " .. tostring(err))
end
if failed == 0 then
	print(string.format("[FeelKit] RESULT: PASS  (%d checks passed, 0 failed)", passed))
else
	warn(string.format("[FeelKit] RESULT: FAIL  (%d checks passed, %d failed)", passed, failed))
end
