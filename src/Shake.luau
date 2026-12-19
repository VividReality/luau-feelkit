--[[
	Shake: trauma-based camera shake.

	  * trauma is a number in [0,1]; hits add to it, it decays linearly
	  * shake amount = trauma ^ exponent (default 2), so small hits stay small
	  * motion comes from smooth value noise sampled over time (not a new
	    random number every frame), one independent channel per axis
	  * update(dt) returns an offset {x,y,z} and a rotation {x,y,z}
	    (x = pitch, y = yaw, z = roll, radians) to add on top of the camera

	Guarantee: |offset.k| <= maxOffset.k * intensity * trauma^exponent, and the
	same for rotation. Output depends on elapsed time only, not on frame rate.

	Engine independent: the noise is implemented here with bit32 hashing, so the
	same seed gives the same shake on any Luau runtime.
]]

local Shake = {}
Shake.__index = Shake

local function mul32(a: number, b: number): number
	-- (a * b) mod 2^32 without losing bits in a double
	local lo = bit32.band(a, 0xFFFF)
	local hi = bit32.rshift(a, 16)
	return ((hi * b) % 0x10000 * 0x10000 + lo * b) % 0x100000000
end

-- Lattice value in [-1, 1] for integer i.
local function lattice(i: number, seed: number): number
	local h = bit32.bxor(i % 0x100000000, seed)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = mul32(h, 0x7FEB352D % 0x8000000)
	h = bit32.bxor(h, bit32.rshift(h, 15))
	h = mul32(h, 0x846CA68B % 0x8000000)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h / 2147483647.5 - 1
end

local function valueNoise(x: number, seed: number): number
	local i = math.floor(x)
	local f = x - i
	local a = lattice(i, seed)
	local b = lattice(i + 1, seed)
	local u = f * f * (3 - 2 * f)
	return a + (b - a) * u
end

-- Smooth 1D noise in [-1, 1]. Two octaves. |d/dx| <= Shake.NOISE_SLOPE.
function Shake.noise(x: number, seed: number): number
	return (2 * valueNoise(x, seed) + valueNoise(2 * x + 0.5, seed + 101)) / 3
end

-- Largest possible slope of Shake.noise per unit x:
-- smoothstep slope 1.5 * lattice span 2 = 3 per octave; (2*3 + 2*3) / 3 = 4.
Shake.NOISE_SLOPE = 4

local function clamp01(v: number): number
	if v >= 1 then
		return 1
	elseif v > 0 then
		return v
	end
	return 0 -- also catches NaN
end

export type Config = {
	decay: number?, -- trauma lost per second (default 1)
	exponent: number?, -- shake = trauma ^ exponent (default 2)
	frequency: number?, -- noise lattice points per second (default 12)
	maxOffset: { x: number, y: number, z: number }?,
	maxRotation: { x: number, y: number, z: number }?, -- radians
	intensity: number?, -- 0..1 user setting (accessibility); 0 disables
	seed: number?,
}

function Shake.new(config: Config?)
	local c: Config = config or {}
	local self = setmetatable({}, Shake)
	self.trauma = 0
	self.time = 0
	self.decay = c.decay or 1
	self.exponent = c.exponent or 2
	self.frequency = c.frequency or 12
	self.maxOffset = c.maxOffset or { x = 0.5, y = 0.5, z = 0 }
	self.maxRotation = c.maxRotation or { x = math.rad(2), y = math.rad(2), z = math.rad(4) }
	self.intensity = clamp01(c.intensity or 1)
	self.seed = math.floor(c.seed or 1) % 0x100000000
	self._offset = { x = 0, y = 0, z = 0 }
	self._rotation = { x = 0, y = 0, z = 0 }
	return self
end

function Shake:addTrauma(amount: number)
	if amount > 0 then
		self.trauma = clamp01(self.trauma + amount)
	end
end

function Shake:setIntensity(intensity: number)
	self.intensity = clamp01(intensity)
end

function Shake:stop()
	self.trauma = 0
end

-- Current shake amount in [0,1] (trauma ^ exponent * intensity).
function Shake:amount(): number
	return self.trauma ^ self.exponent * self.intensity
end

-- Advances time by dt seconds. Returns offset, rotation (tables owned by the
-- shake object and reused every call; copy them if you keep them).
function Shake:update(dt: number)
	if dt > 0 then
		self.time += dt
		self.trauma = clamp01(self.trauma - self.decay * dt)
	end
	local amount = self:amount()
	local o, r = self._offset, self._rotation
	if amount <= 0 then
		o.x, o.y, o.z = 0, 0, 0
		r.x, r.y, r.z = 0, 0, 0
		return o, r
	end
	local x = self.time * self.frequency
	local s = self.seed
	local mo, mr = self.maxOffset, self.maxRotation
	o.x = mo.x * amount * Shake.noise(x, s)
	o.y = mo.y * amount * Shake.noise(x, s + 1009)
	o.z = mo.z * amount * Shake.noise(x, s + 2003)
	r.x = mr.x * amount * Shake.noise(x, s + 3001)
	r.y = mr.y * amount * Shake.noise(x, s + 4001)
	r.z = mr.z * amount * Shake.noise(x, s + 5003)
	return o, r
end

return Shake
