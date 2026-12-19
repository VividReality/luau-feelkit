--[[
	CameraRig: pure composition of HitStop + Shake + a recoil Spring into one
	camera offset per frame. No runtime dependency: no require, no globals other
	than `math`, `setmetatable`. The three kit modules are passed in, so the same
	file loads under lune (string require by the caller) and Roblox (Instance
	require by the caller).

	  local rig = CameraRig.new({ Spring = Spring, Shake = Shake, HitStop = HitStop }, config)
	  rig:hit(trauma, stopDuration, stopScale)   -- shake + hit-stop
	  rig:kick({ x = pitch, y = yaw, z = roll }) -- recoil impulse, radians / second
	  local offset, rotation, scaledDt, scale = rig:update(dt)

	Time model
	  * shake runs on REAL time (it keeps moving during a hit-stop)
	  * the recoil spring runs on GAME time (it freezes during a hit-stop)
	  * once the recoil is within restEps (1e-10 rad) of rest it is snapped to
	    exactly 0, so the output is exactly zero when nothing is happening

	dt handling
	  * dt that is not a finite number > 0 (0, negative, NaN, +-inf) is treated
	    as 0: nothing advances, the last output is returned. Spring.step(inf)
	    and Shake.update(inf) are NOT safe on their own, so this guard is the
	    one place that protects them.
	  * there is NO clamp on large dt by default (maxDt = math.huge). Every
	    integrator in the kit is a closed form, so a 250 ms hitch is as stable
	    and as exact as a 4 ms frame. A clamp would only make the camera lag
	    behind real time after a hitch. config.maxDt exists for callers who
	    want that trade on purpose.

	offset and rotation are tables owned by the rig and reused every call.
]]

local CameraRig = {}
CameraRig.__index = CameraRig

export type Vec3 = { x: number, y: number, z: number }
export type Deps = { Spring: any, Shake: any, HitStop: any }
export type Config = {
	shake: any?, -- Shake.Config
	hitStop: any?, -- HitStop.Config
	recoilFrequency: number?, -- Hz (default 7)
	recoilDamping: number?, -- damping ratio (default 0.45)
	maxDt: number?, -- optional clamp, seconds (default math.huge = off)
	restEps: number?, -- recoil below this (radians) is snapped to exactly 0 (default 1e-10; 0 = never)
}

local function sanitizeDt(dt: any, maxDt: number): number
	if type(dt) ~= "number" or not (dt > 0) or dt == math.huge then
		return 0 -- also catches NaN (NaN > 0 is false)
	end
	if dt > maxDt then
		return maxDt
	end
	return dt
end
CameraRig.sanitizeDt = sanitizeDt

function CameraRig.new(deps: Deps, config: Config?)
	local c: Config = config or {}
	local self = setmetatable({}, CameraRig)
	self.hitStop = deps.HitStop.new(c.hitStop)
	self.shake = deps.Shake.new(c.shake)
	self.recoil = deps.Spring.new({ x = 0, y = 0, z = 0 }, c.recoilFrequency or 7, c.recoilDamping or 0.45)
	local maxDt = c.maxDt
	self.maxDt = if type(maxDt) == "number" and maxDt > 0 then maxDt else math.huge
	self.realTime = 0 -- seconds of real time consumed
	self.gameTime = 0 -- seconds of game (hit-stop scaled) time consumed
	self.rejectedFrames = 0 -- frames whose dt was not a finite number > 0
	local restEps = c.restEps
	self.restEps = if type(restEps) == "number" and restEps >= 0 then restEps else 1e-10
	self._recoilAtRest = true
	self.scale = 1
	self._offset = { x = 0, y = 0, z = 0 }
	self._rotation = { x = 0, y = 0, z = 0 }
	return self
end

-- A hit: adds trauma and (optionally) asks for a hit-stop.
function CameraRig:hit(trauma: number?, stopDuration: number?, stopScale: number?)
	if trauma ~= nil then
		self.shake:addTrauma(trauma)
	end
	if stopDuration ~= nil then
		return self.hitStop:request(stopDuration, stopScale)
	end
	return nil
end

-- Recoil impulse in radians per second ({x = pitch, y = yaw, z = roll}).
function CameraRig:kick(impulse: Vec3)
	self.recoil:impulse(impulse)
	self._recoilAtRest = false
end

-- Advances by one frame of `dt` real seconds.
-- Returns offset {x,y,z} (studs), rotation {x,y,z} (radians), scaledDt, scale.
function CameraRig:update(dt: number): (Vec3, Vec3, number, number)
	local step = sanitizeDt(dt, self.maxDt)
	if step == 0 and dt ~= 0 then
		self.rejectedFrames += 1
	end
	local scaledDt, scale = self.hitStop:update(step)
	local o, r = self.shake:update(step)
	local recoil = self.recoil
	local k = recoil:step(scaledDt)
	if not self._recoilAtRest and self.restEps > 0 then
		-- Rest snap: a spring only approaches its target, it never reaches it.
		-- Once the recoil is below restEps it is set to exactly 0, so an idle rig
		-- returns an exactly zero offset and the camera is left untouched.
		local eps = self.restEps
		if recoil:isSettled(eps, eps * 2 * math.pi * recoil.frequency) then
			k.x, k.y, k.z = 0, 0, 0
			local v = recoil.velocity
			v.x, v.y, v.z = 0, 0, 0
			self._recoilAtRest = true
		end
	end
	self.realTime += step
	self.gameTime += scaledDt
	self.scale = scale
	local offset, rotation = self._offset, self._rotation
	offset.x, offset.y, offset.z = o.x, o.y, o.z
	rotation.x, rotation.y, rotation.z = r.x + k.x, r.y + k.y, r.z + k.z
	return offset, rotation, scaledDt, scale
end

-- True when the rig is producing (and will keep producing) a zero offset.
function CameraRig:isIdle(eps: number?): boolean
	return self.shake.trauma == 0 and self.hitStop:scale() == 1 and self.recoil:isSettled(eps or 1e-6, eps or 1e-6)
end

return CameraRig
