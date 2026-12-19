--[[
	FeelLoop: drives a CameraRig from an adapter, once per frame. Pure Luau: all
	engine access goes through the adapter table that is passed in.

	Adapter contract (HeadlessAdapter and RobloxAdapter both implement it):
	  adapter.name                      string
	  adapter.clock()                   -> seconds, monotonic
	  adapter.bindFrame(name, beforeCamera, afterCamera) -> unbind()
	        beforeCamera()   runs before other camera code this frame
	        afterCamera(dt)  runs after other camera code, before the frame is drawn
	  adapter.readCamera()              -> pose (opaque to this module)
	  adapter.writeCamera(pose)
	  adapter.samePose(a, b)            -> boolean, exact comparison
	  adapter.offsetPose(pose, ox, oy, oz, rx, ry, rz) -> pose
	        pose moved by (ox, oy, oz) and rotated by (rx, ry, rz) in its own space

	How the offset is applied without accumulating
	  beforeCamera: if the camera still holds exactly what this loop wrote last
	                frame, put back the pose it was based on. Other camera code
	                therefore never sees (or builds on) the shake.
	  afterCamera:  read the pose, remember it as the base, write base + offset,
	                read back what the engine stored.
	The base pose is remembered, never recomputed by an inverse, so there is no
	rounding drift either.
]]

local FeelLoop = {}

export type Handle = {
	frames: number,
	elapsed: number, -- sum of the usable dt passed in (finite and > 0)
	minDt: number,
	maxDt: number,
	badFrames: number, -- frames whose dt was 0, negative, NaN or infinite
	restores: number, -- frames on which the previous offset was removed before other camera code ran
	foreign: number, -- frames on which the camera did not hold what this loop wrote (someone else wrote it)
	running: boolean,
	stop: (Handle) -> (),
}

function FeelLoop.start(adapter: any, rig: any, onFrame: ((dt: number, offset: any, rotation: any, base: any, written: any) -> ())?, name: string?): Handle
	local lastBase: any = nil
	local lastWritten: any = nil
	local handle = {
		frames = 0,
		elapsed = 0,
		minDt = math.huge,
		maxDt = 0,
		restores = 0,
		foreign = 0,
		badFrames = 0,
		running = true,
	}

	local function restore()
		if lastWritten ~= nil then
			if adapter.samePose(adapter.readCamera(), lastWritten) then
				adapter.writeCamera(lastBase)
				handle.restores += 1
			else
				handle.foreign += 1
			end
			lastBase, lastWritten = nil, nil
		end
	end

	local function beforeCamera()
		restore()
	end

	local function afterCamera(dt: number)
		restore() -- no-op when beforeCamera already ran this frame
		local base = adapter.readCamera()
		local o, r = rig:update(dt)
		local pose = base
		if o.x ~= 0 or o.y ~= 0 or o.z ~= 0 or r.x ~= 0 or r.y ~= 0 or r.z ~= 0 then
			pose = adapter.offsetPose(base, o.x, o.y, o.z, r.x, r.y, r.z)
		end
		adapter.writeCamera(pose)
		lastBase = base
		lastWritten = adapter.readCamera()
		handle.frames += 1
		if type(dt) == "number" and dt > 0 and dt ~= math.huge then
			handle.elapsed += dt
			if dt < handle.minDt then
				handle.minDt = dt
			end
			if dt > handle.maxDt then
				handle.maxDt = dt
			end
		else
			handle.badFrames += 1
		end
		if onFrame then
			onFrame(dt, o, r, base, lastWritten)
		end
	end

	local unbind = adapter.bindFrame(name or "FeelLoop", beforeCamera, afterCamera)

	-- Unbinds and removes any offset still on the camera.
	function handle.stop(_self: any)
		if handle.running then
			handle.running = false
			unbind()
			restore()
		end
	end

	return handle :: any
end

return FeelLoop
