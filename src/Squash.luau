--[[
	Squash: volume-preserving squash and stretch.

	A stretch factor s scales the object along one axis:
	  s > 1  stretch (moving fast)      s < 1  squash (impact)
	The other axes are scaled so volume (3D) or area (2D) is unchanged:
	  3D: across = 1 / sqrt(s)          2D: across = 1 / s

	s is always clamped to [Squash.MIN, Squash.MAX], so scales stay positive
	and finite whatever the input.
]]

local Squash = {}

Squash.MIN = 0.2
Squash.MAX = 5

local function sanitize(s: number): number
	if s ~= s then
		return 1
	end
	return math.clamp(s, Squash.MIN, Squash.MAX)
end

local function ratio(value: number, reference: number): number
	-- |value| / reference clamped to [0,1]; safe for NaN, inf, zero reference
	local v = math.abs(value)
	if v ~= v or not (reference > 0) then
		return 0
	end
	local k = v / reference
	if k < 1 then
		return k
	end
	return 1 -- also inf / inf
end

-- Returns along, across. dims = 3 (default) or 2.
function Squash.scales(s: number, dims: number?): (number, number)
	local along = sanitize(s)
	if dims == 2 then
		return along, 1 / along
	end
	return along, 1 / math.sqrt(along)
end

-- Stretch factor (>= 1) for an object moving at `speed`.
-- Reaches 1 + maxStretch at refSpeed and stays there.
function Squash.fromVelocity(speed: number, refSpeed: number, maxStretch: number?): number
	local m = math.clamp(maxStretch or 0.3, 0, Squash.MAX - 1)
	return 1 + m * ratio(speed, refSpeed)
end

-- Squash factor (<= 1) for landing/hitting at `impactSpeed`.
-- Reaches 1 - maxSquash at refSpeed and stays there.
function Squash.fromImpact(impactSpeed: number, refSpeed: number, maxSquash: number?): number
	local m = math.clamp(maxSquash or 0.35, 0, 1 - Squash.MIN)
	return 1 - m * ratio(impactSpeed, refSpeed)
end

-- Applies s along `axis` ("x", "y" or "z") of a size {x,y,z}; returns a new table.
function Squash.apply(size: { x: number, y: number, z: number }, axis: string, s: number)
	local along, across = Squash.scales(s, 3)
	local out = { x = size.x * across, y = size.y * across, z = size.z * across }
	out[axis] = size[axis] * along
	return out
end

return Squash
