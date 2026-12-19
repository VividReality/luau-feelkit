--[[
	Spring: closed-form damped spring (under-, critically- and over-damped).

	Engine independent. Every step is the exact solution of
		x'' + 2*zeta*w*x' + w^2*(x - target) = 0
	over the step, so the result does not depend on how time is sliced
	(30 Hz and 240 Hz give the same position up to floating point rounding).

	Values may be:
	  * numbers
	  * plain tables of numbers ({x=..,y=..} or {1,2,3}); stepped per key
	  * any type with +, - and scalar * (for example a vector type)

	frequency is in Hz (undamped oscillations per second), damping is the
	damping ratio zeta: 0 = no damping, <1 bouncy, 1 = critical, >1 sluggish.
]]

local Spring = {}
Spring.__index = Spring

local TAU = 2 * math.pi
local CRITICAL_BAND = 1e-7 -- |zeta - 1| below this uses the critical formula (error ~1e-6 of the motion)

-- Returns A, B, C, D such that, with x = position - target:
--   x' = A*x + B*v      v' = C*x + D*v
function Spring.coefficients(dt: number, frequency: number, damping: number): (number, number, number, number)
	if not (dt > 0) or not (frequency > 0) then
		return 1, 0, 0, 1
	end
	local w = TAU * frequency
	local zeta = if damping > 0 then damping else 0
	local t = dt
	if math.abs(zeta - 1) < CRITICAL_BAND then
		local e = math.exp(-w * t)
		return e * (1 + w * t), e * t, -e * w * w * t, e * (1 - w * t)
	elseif zeta < 1 then
		local a = zeta * w
		local wd = w * math.sqrt(1 - zeta * zeta)
		local e = math.exp(-a * t)
		local c = math.cos(wd * t)
		local s = math.sin(wd * t)
		return e * (c + a * s / wd), e * s / wd, -e * s * w * w / wd, e * (c - a * s / wd)
	else
		local z = w * math.sqrt(zeta * zeta - 1)
		local r2 = -zeta * w - z -- fast root
		local r1 = w * w / r2 -- slow root; r1*r2 = w^2 avoids cancellation
		local e1 = math.exp(r1 * t)
		local e2 = math.exp(r2 * t)
		local inv = 1 / (r2 - r1)
		return (r2 * e1 - r1 * e2) * inv, (e2 - e1) * inv, w * w * (e1 - e2) * inv, (r2 * e2 - r1 * e1) * inv
	end
end

-- Peak overshoot of a step response from rest, as a fraction of the step.
function Spring.overshoot(damping: number): number
	if damping >= 1 then
		return 0
	end
	local zeta = if damping > 0 then damping else 0
	return math.exp(-math.pi * zeta / math.sqrt(1 - zeta * zeta))
end

local function isPlainTable(v: any): boolean
	return type(v) == "table" and getmetatable(v) == nil
end

local function copy(v: any): any
	if isPlainTable(v) then
		return table.clone(v)
	end
	return v
end

local function zeroLike(v: any): any
	if isPlainTable(v) then
		local z = {}
		for k in v do
			z[k] = 0
		end
		return z
	end
	return v * 0
end

function Spring.new(initial: any, frequency: number?, damping: number?)
	local self = setmetatable({}, Spring)
	self.position = copy(initial)
	self.target = copy(initial)
	self.velocity = zeroLike(initial)
	self.frequency = frequency or 4
	self.damping = damping or 1
	return self
end

function Spring:setTarget(target: any)
	self.target = copy(target)
end

-- Adds velocity (a kick). delta must have the same shape as the value.
function Spring:impulse(delta: any)
	local v = self.velocity
	if isPlainTable(v) then
		for k, d in delta do
			v[k] += d
		end
	else
		self.velocity = v + delta
	end
end

-- Jumps to a value and stops.
function Spring:snap(value: any)
	self.position = copy(value)
	self.target = copy(value)
	self.velocity = zeroLike(value)
end

-- Advances by dt seconds and returns the new position.
-- For table values the returned table is the spring's own; do not mutate it.
function Spring:step(dt: number): any
	if not (dt > 0) then
		return self.position
	end
	local A, B, C, D = Spring.coefficients(dt, self.frequency, self.damping)
	local p, v, g = self.position, self.velocity, self.target
	if isPlainTable(p) then
		for k, pk in p do
			local x = pk - g[k]
			local vk = v[k]
			p[k] = g[k] + A * x + B * vk
			v[k] = C * x + D * vk
		end
	else
		local x = p - g
		self.position = g + x * A + v * B
		self.velocity = x * C + v * D
	end
	return self.position
end

-- True when every component is within posEps of the target and slower than velEps.
function Spring:isSettled(posEps: number?, velEps: number?): boolean
	local pe = posEps or 1e-3
	local ve = velEps or 1e-3
	local p, v, g = self.position, self.velocity, self.target
	if isPlainTable(p) then
		for k, pk in p do
			if math.abs(pk - g[k]) > pe or math.abs(v[k]) > ve then
				return false
			end
		end
		return true
	elseif type(p) == "number" then
		return math.abs(p - g) <= pe and math.abs(v) <= ve
	end
	local d = p - g
	local dm = (d :: any).Magnitude or (d :: any).magnitude
	local vm = (v :: any).Magnitude or (v :: any).magnitude
	if dm == nil or vm == nil then
		error("Spring:isSettled needs a number, a plain table or a type with .Magnitude", 2)
	end
	return dm <= pe and vm <= ve
end

return Spring
