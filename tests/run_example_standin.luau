--[[
	Runs examples/roblox/StudioSmokeTest.client.luau under Lune with STAND-IN
	engine objects. This proves the script parses, runs to the end and that its
	checks can pass and fail. It does NOT prove anything about the real engine:
	the stand-ins are written from the documentation, not from Roblox itself.

	Usage, from the repository root:
	  lune run tests/run_example_standin [kitDir] [frames] [flipAt]
	    kitDir  module folder, relative to the repository root (default src)
	    frames  "jitter" (4-40 ms + one 250 ms hitch, default), or a rate: 30, 60, 144, 240
	    flipAt  seconds of frame time after which the stand-in engine switches the
	            camera back to Custom and a stand-in default camera starts moving it
	            (default: never)

	Strictness
	  * every script is loaded with an explicit environment (injectGlobals = false).
	    A global that is not in the table below is nil, so using it raises.
	  * the 10 engine-free modules (8 kit modules + the 2 test suites) get an environment with NO engine globals and
	    NO require: if one of them touched the runtime it would fail to load/run.
	  * stand-in Instances, services, Camera and RunService raise on any member
	    that is not in the list of names checked against the official docs.
	  * CFrame, Vector3 and Enum are lune's own implementations (@lune/roblox).
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local kitDir = process.args[1] or "src"
local frameMode = process.args[2] or "jitter"
local flipAt = tonumber(process.args[3])

local PURE = { "Spring", "Easing", "Shake", "HitStop", "Squash", "CameraRig", "FeelLoop", "HeadlessAdapter", "PropertySuite", "FrameRateSuite" }
local ENGINE = { "RobloxAdapter" }

------------------------------------------------------------------ strict stand-ins
local function strict(label: string, read: { [string]: any }, write: { [string]: (any) -> () }?)
	return setmetatable({}, {
		__index = function(_, k)
			local v = read[k]
			if v == nil then
				error(`stand-in: {label}.{tostring(k)} is not in the confirmed API list`, 2)
			end
			if type(v) == "table" and rawget(v, "__get") then
				return rawget(v, "__get")()
			end
			return v
		end,
		__newindex = function(_, k, v)
			local setter = write and write[k]
			if not setter then
				error(`stand-in: writing {label}.{tostring(k)} is not in the confirmed API list`, 2)
			end
			setter(v)
		end,
		__tostring = function() return label end,
	})
end

local function instance(name: string, className: string)
	local children: { [string]: any } = {}
	local parent: any = nil
	local self
	self = strict(name, {
		Name = name,
		ClassName = className,
		Parent = { __get = function() return parent end },
		FindFirstChild = function(me, childName)
			assert(me == self, "call with ':'")
			return children[childName]
		end,
		WaitForChild = function(me, childName, timeout)
			assert(me == self, "call with ':'")
			assert(timeout == nil or type(timeout) == "number", "WaitForChild timeout must be a number")
			return children[childName] -- stand-in: never yields; nil = timed out
		end,
	})
	local function add(child, setParent)
		children[tostring(child)] = child
		setParent(self)
	end
	return self, add, function(p) parent = p end
end

-- time and frames
local clockNow = 1000 -- arbitrary baseline, like os.clock
local frameTime = 0
local rngState = 0x2545F491
local function rnd()
	rngState = bit32.bxor(rngState, bit32.lshift(rngState, 13))
	rngState = bit32.bxor(rngState, bit32.rshift(rngState, 17))
	rngState = bit32.bxor(rngState, bit32.lshift(rngState, 5))
	return rngState / 0x100000000
end
local hitchDone = false
local function nextDt(): number
	if frameMode == "jitter" then
		if not hitchDone and frameTime > 1.3 then
			hitchDone = true
			return 0.25
		end
		return 0.004 + 0.036 * rnd()
	end
	return 1 / (tonumber(frameMode) :: number)
end

-- Camera
local Enum = roblox.Enum
local cameraCFrame = roblox.CFrame.new(12, 20, 28) * roblox.CFrame.Angles(-0.4, 0.6, 0)
local cameraType = Enum.CameraType.Custom
local cameraWrites = 0
local camera = strict("Camera", {
	CFrame = { __get = function() return cameraCFrame end },
	CameraType = { __get = function() return cameraType end },
}, {
	CFrame = function(v)
		assert(typeof(v) == "CFrame", "Camera.CFrame must be a CFrame")
		cameraCFrame = v
		cameraWrites += 1
	end,
	CameraType = function(v)
		assert(typeof(v) == "EnumItem", "Camera.CameraType must be an EnumItem")
		cameraType = v
	end,
})
local workspace = strict("workspace", { CurrentCamera = camera })

-- RunService
local function signal(label: string)
	local handlers: { (number) -> () } = {}
	local sig = strict(label, {
		Connect = function(_, fn)
			assert(type(fn) == "function", "Connect expects a function")
			table.insert(handlers, fn)
			local connected = true
			return strict(label .. " connection", {
				Disconnect = function()
					if connected then
						connected = false
						table.remove(handlers, table.find(handlers, fn) :: number)
					end
				end,
			})
		end,
	})
	return sig, function(dt) for _, fn in table.clone(handlers) do fn(dt) end end
end
local preRender, firePreRender = signal("RunService.PreRender")
local preSimulation, firePreSimulation = signal("RunService.PreSimulation")
local postSimulation, firePostSimulation = signal("RunService.PostSimulation")
local bindings: { { name: string, priority: number, fn: (number) -> () } } = {}
local bindLog: { string } = {}
local RunService = strict("RunService", {
	IsClient = function() return true end,
	BindToRenderStep = function(_, name, priority, fn)
		assert(type(name) == "string" and type(priority) == "number" and type(fn) == "function", "BindToRenderStep(name, priority, function)")
		for _, b in bindings do assert(b.name ~= name, "duplicate render step name " .. name) end
		table.insert(bindings, { name = name, priority = priority, fn = fn })
		table.insert(bindLog, `{name}@{priority}`)
	end,
	UnbindFromRenderStep = function(_, name)
		for i, b in bindings do
			if b.name == name then
				table.remove(bindings, i)
				return
			end
		end
		error("UnbindFromRenderStep: nothing bound as " .. tostring(name))
	end,
	PreRender = preRender,
	PreSimulation = preSimulation,
	PostSimulation = postSimulation,
})

local defaultCameraFrames = 0
local function runFrame(): number
	local dt = nextDt()
	clockNow += dt
	frameTime += dt
	if flipAt and frameTime >= flipAt and cameraType == Enum.CameraType.Scriptable then
		cameraType = Enum.CameraType.Custom -- stand-in for the engine or another script resetting the camera
	end
	local steps = table.clone(bindings)
	table.insert(steps, { name = "(stand-in default camera)", priority = 200, fn = function(d)
		if cameraType ~= Enum.CameraType.Scriptable then
			-- builds on whatever pose it finds, like camera code that reads Camera.CFrame
			cameraCFrame = cameraCFrame * roblox.CFrame.Angles(0, 0.3 * d, 0) * roblox.CFrame.new(0, 0, -2 * d)
			defaultCameraFrames += 1
		end
	end })
	table.sort(steps, function(x, y) return x.priority < y.priority end)
	for _, b in steps do
		b.fn(dt)
	end
	firePreRender(dt)
	firePreSimulation(dt)
	firePostSimulation(dt)
	return dt
end

-- Instances and services
local replicatedStorage, addToRS = instance("ReplicatedStorage", "ReplicatedStorage")
local kitFolder, addToKit, setKitParent = instance("FeelKit", "Folder")
addToRS(kitFolder, setKitParent)
local services = { RunService = RunService, ReplicatedStorage = replicatedStorage }
local game = strict("game", {
	GetService = function(_, name)
		local s = services[name]
		if not s then error(`stand-in: service {tostring(name)} is not in the confirmed list`, 2) end
		return s
	end,
})

------------------------------------------------------------------ environments
local lines: { string } = {}
local function out(prefix: string)
	return function(...)
		local parts = {}
		for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
		local line = prefix .. table.concat(parts, " ")
		table.insert(lines, line)
		print(line)
	end
end

local function pureEnv()
	return {
		math = math, string = string, table = table, bit32 = bit32,
		type = type, setmetatable = setmetatable, getmetatable = getmetatable, next = next, select = select,
		pcall = pcall, error = error, tostring = tostring, assert = assert,
	}
end
local function engineEnv()
	local env = pureEnv()
	env.game = game
	env.workspace = workspace
	env.Enum = strict("Enum", {
		RenderPriority = strict("Enum.RenderPriority", { Camera = Enum.RenderPriority.Camera }),
		CameraType = strict("Enum.CameraType", { Scriptable = Enum.CameraType.Scriptable }),
	})
	env.CFrame = strict("CFrame", { new = roblox.CFrame.new, Angles = roblox.CFrame.Angles })
	env.Vector3 = strict("Vector3", { new = roblox.Vector3.new, zero = roblox.Vector3.zero })
	env.os = strict("os", { clock = function() return clockNow end })
	env.task = strict("task", { wait = function(seconds)
		assert(seconds == nil, "stand-in task.wait takes no duration here")
		return runFrame()
	end })
	env.print = out("")
	env.warn = out("WARN ")
	return env
end

local moduleFile: { [any]: { path: string, env: () -> any } } = {}
local cache: { [any]: any } = {}
local SUITES = { PropertySuite = true, FrameRateSuite = true }
for _, name in PURE do
	local m, _, setParent = instance(name, "ModuleScript")
	addToKit(m, setParent)
	-- the two test suites live in tests/, the kit modules in kitDir
	local path = if SUITES[name] then `tests/{name}.luau` else `{kitDir}/{name}.luau`
	moduleFile[m] = { path = path, env = pureEnv }
end
for _, name in ENGINE do
	local m, _, setParent = instance(name, "ModuleScript")
	addToKit(m, setParent)
	moduleFile[m] = { path = `{kitDir}/{name}.luau`, env = engineEnv }
end
local function requireStandIn(module)
	local entry = moduleFile[module]
	if not entry then error("stand-in require: not a known ModuleScript: " .. tostring(module), 2) end
	if cache[module] == nil then
		local chunk = luau.load(fs.readFile(entry.path), { debugName = tostring(module), environment = entry.env(), injectGlobals = false })
		cache[module] = chunk()
	end
	return cache[module]
end

local scriptInstance, _, setScriptParent = instance("StudioSmokeTest", "Script")
addToKit(scriptInstance, setScriptParent)

local env = engineEnv()
env.script = scriptInstance
env.require = requireStandIn
local source = fs.readFile("examples/roblox/StudioSmokeTest.client.luau")
local chunk = luau.load(source, { debugName = "StudioSmokeTest", environment = env, injectGlobals = false })
chunk()

print(string.format("STANDIN kit=%s frames=%s flipAt=%s | frame time %.3f s, camera writes %d, default-camera frames %d, render steps bound: %s, still bound at exit: %d",
	kitDir, frameMode, tostring(flipAt), frameTime, cameraWrites, defaultCameraFrames, table.concat(bindLog, " "), #bindings))
local last = lines[#lines] or ""
process.exit(if string.find(last, "RESULT: PASS", 1, true) and #bindings == 0 then 0 else 1)
