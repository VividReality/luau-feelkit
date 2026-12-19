--[[
	Easing: compact easing set. Every function maps t in [0,1] to a progress
	value with f(0) = 0 and f(1) = 1 exactly. Input is clamped to [0,1]
	(NaN is treated as 0).

	Families: linear, quad, cubic, quart, sine, expo, back (overshoots),
	plus elasticOut and bounceOut. Each family has In, Out and InOut built
	from one "in" curve, so Out(t) = 1 - In(1 - t) by construction.
]]

local Easing = {}

local function clamp01(t: number): number
	if t >= 1 then
		return 1
	elseif t > 0 then
		return t
	end
	return 0 -- also catches NaN
end

local function makeIn(f: (number) -> number)
	return function(t: number): number
		return f(clamp01(t))
	end
end

local function makeOut(f: (number) -> number)
	return function(t: number): number
		return 1 - f(1 - clamp01(t))
	end
end

local function makeInOut(f: (number) -> number)
	return function(t: number): number
		t = clamp01(t)
		if t < 0.5 then
			return 0.5 * f(2 * t)
		end
		return 1 - 0.5 * f(2 - 2 * t)
	end
end

local BACK = 1.70158 -- about 10% overshoot

local base: { [string]: (number) -> number } = {
	quad = function(t)
		return t * t
	end,
	cubic = function(t)
		return t * t * t
	end,
	quart = function(t)
		return t * t * t * t
	end,
	sine = function(t)
		return 1 - math.cos(t * math.pi / 2)
	end,
	expo = function(t)
		-- normalised so the ends are exact (plain 2^(10(t-1)) is 1/1024 at t=0)
		return (2 ^ (10 * t) - 1) / 1023
	end,
	back = function(t)
		return t * t * (t + BACK * (t - 1)) -- this form is exactly 1 at t = 1
	end,
}

Easing.linear = clamp01

for name, f in base do
	Easing[name .. "In"] = makeIn(f)
	Easing[name .. "Out"] = makeOut(f)
	Easing[name .. "InOut"] = makeInOut(f)
end

-- sine: pin the ends exactly (cos(pi/2) is not exactly 0 in floating point)
do
	local sineIn = Easing.sineIn
	Easing.sineIn = function(t: number): number
		t = clamp01(t)
		if t == 1 then
			return 1
		end
		return sineIn(t)
	end
	local sineOut = Easing.sineOut
	Easing.sineOut = function(t: number): number
		t = clamp01(t)
		if t == 0 then
			return 0
		end
		return sineOut(t)
	end
end

-- Decaying sine that overshoots the target a few times. Stays in [-0.4, 1.4].
function Easing.elasticOut(t: number): number
	t = clamp01(t)
	if t == 0 or t == 1 then
		return t
	end
	return 2 ^ (-10 * t) * math.sin((t * 10 - 0.75) * (2 * math.pi / 3)) + 1
end

-- Four bounces, never leaves [0, 1].
function Easing.bounceOut(t: number): number
	t = clamp01(t)
	local n, d = 7.5625, 2.75
	if t < 1 / d then
		return n * t * t
	elseif t < 2 / d then
		t -= 1.5 / d
		return n * t * t + 0.75
	elseif t < 2.5 / d then
		t -= 2.25 / d
		return n * t * t + 0.9375
	end
	t -= 2.625 / d
	return n * t * t + 0.984375
end

-- Interpolates a..b with an easing function (numbers only).
function Easing.lerp(a: number, b: number, t: number, ease: ((number) -> number)?): number
	local k = if ease then ease(t) else clamp01(t)
	if k == 1 then
		return b -- a + (b - a) is not always b in floating point
	end
	return a + (b - a) * k
end

return Easing
