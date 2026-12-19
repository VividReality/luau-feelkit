--[[
	HeadlessAdapter: the adapter for runtimes with no engine (lune, unit tests,
	and the in-engine self test). It is a fixed-step / scripted-step driver:
	nothing happens until the caller steps it, and time is whatever the caller
	says it is. Pure Luau, no require, no engine globals.

	  local adapter = HeadlessAdapter.new({ controller = fn? })
	  adapter.step(dt)                 -- one frame
	  adapter.runFixed(hz, seconds)    -- round(hz * seconds) frames of exactly 1 / hz
	  adapter.runSequence({ dt, ... }) -- one frame per entry

	The camera is a stand-in pose { x, y, z, rx, ry, rz }. offsetPose ADDS the
	six numbers (it is bookkeeping, not 3D rotation; real CFrame composition is
	the RobloxAdapter's job).

	opts.controller(pose, dt, frame) -> pose?  stands in for "other camera code"
	(the default Roblox camera scripts). It runs between beforeCamera and
	afterCamera, exactly where RenderPriority.Camera sits in the Roblox adapter.
]]

local HeadlessAdapter = {}

export type Pose = { x: number, y: number, z: number, rx: number, ry: number, rz: number }

local function clonePose(p: Pose): Pose
	return { x = p.x, y = p.y, z = p.z, rx = p.rx, ry = p.ry, rz = p.rz }
end

function HeadlessAdapter.new(opts: { controller: ((Pose, number, number) -> Pose?)?, pose: Pose? }?)
	local o = opts or {}
	local adapter = { name = "headless" }
	local now = 0
	local frame = 0
	local camera: Pose = clonePose(o.pose or { x = 0, y = 0, z = 0, rx = 0, ry = 0, rz = 0 })
	local bindings: { [string]: { before: () -> (), after: (number) -> () } } = {}
	local order: { string } = {}

	adapter.controller = o.controller

	function adapter.clock(): number
		return now
	end

	function adapter.frameCount(): number
		return frame
	end

	function adapter.bindFrame(name: string, beforeCamera: () -> (), afterCamera: (number) -> ())
		if bindings[name] ~= nil then
			error(`HeadlessAdapter: "{name}" is already bound`, 2)
		end
		bindings[name] = { before = beforeCamera, after = afterCamera }
		table.insert(order, name)
		return function()
			if bindings[name] ~= nil then
				bindings[name] = nil
				table.remove(order, table.find(order, name) :: number)
			end
		end
	end

	function adapter.readCamera(): Pose
		return clonePose(camera) -- a copy, like reading a CFrame property
	end

	function adapter.writeCamera(pose: Pose)
		camera = clonePose(pose)
	end

	function adapter.samePose(a: Pose, b: Pose): boolean
		return a.x == b.x and a.y == b.y and a.z == b.z and a.rx == b.rx and a.ry == b.ry and a.rz == b.rz
	end

	function adapter.offsetPose(p: Pose, ox: number, oy: number, oz: number, rx: number, ry: number, rz: number): Pose
		return { x = p.x + ox, y = p.y + oy, z = p.z + oz, rx = p.rx + rx, ry = p.ry + ry, rz = p.rz + rz }
	end

	-- One frame. dt is passed through untouched (bad values included) so that
	-- tests can check how the layers above cope with them.
	function adapter.step(dt: number)
		frame += 1
		if type(dt) == "number" and dt > 0 and dt ~= math.huge then
			now += dt
		end
		local names = table.clone(order)
		for _, name in names do
			local b = bindings[name]
			if b then
				b.before()
			end
		end
		local controller = adapter.controller
		if controller then
			local replaced = controller(clonePose(camera), dt, frame)
			if replaced ~= nil then
				camera = clonePose(replaced)
			end
		end
		for _, name in names do
			local b = bindings[name]
			if b then
				b.after(dt)
			end
		end
	end

	function adapter.runFixed(hz: number, seconds: number): number
		local n = math.floor(hz * seconds + 0.5)
		local dt = 1 / hz
		for _ = 1, n do
			adapter.step(dt)
		end
		return n
	end

	function adapter.runSequence(dts: { number }): number
		for _, dt in dts do
			adapter.step(dt)
		end
		return #dts
	end

	return adapter
end

return HeadlessAdapter
