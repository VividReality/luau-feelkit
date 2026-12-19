--[[
	Samples the real FeelKit modules and prints CSV (series,x,y) to stdout.
	tools/plot_curves.py turns this into docs/curves.png.

	Usage, from the repository root:  lune run tools/sample_curves
]]
local Spring = require("../src/Spring")
local Shake = require("../src/Shake")
local Easing = require("../src/Easing")

print("series,x,y")
local function emit(series: string, x: number, y: number)
	print(string.format("%s,%.6f,%.9f", series, x, y))
end

-- Spring: released from 1 towards 0, 1.5 Hz, several damping ratios, 144 Hz steps
local SECONDS = 2
for _, zeta in { 0.15, 0.4, 1, 2 } do
	local s = Spring.new(1, 1.5, zeta)
	s:setTarget(0)
	emit(`spring_{zeta}_144`, 0, 1)
	for i = 1, 144 * SECONDS do
		emit(`spring_{zeta}_144`, i / 144, s:step(1 / 144))
	end
end
-- the same bouncy spring stepped at 30 Hz: should land on the 144 Hz curve
do
	local s = Spring.new(1, 1.5, 0.15)
	s:setTarget(0)
	emit("spring_0.15_30", 0, 1)
	for i = 1, 30 * SECONDS do
		emit("spring_0.15_30", i / 30, s:step(1 / 30))
	end
end

-- Shake: one full-trauma hit, offset.x over time at 144 Hz and at 30 Hz, plus the bound
for _, hz in { 144, 30 } do
	local sh = Shake.new({ seed = 7 })
	sh:addTrauma(1)
	for i = 1, math.floor(hz * 1.2) do
		local o = sh:update(1 / hz)
		emit(`shake_{hz}`, i / hz, o.x)
		if hz == 144 then
			emit("shake_bound", i / hz, sh.maxOffset.x * sh:amount())
		end
	end
end

-- Easing
for _, name in { "quadOut", "cubicInOut", "backOut", "elasticOut", "bounceOut" } do
	local f = (Easing :: any)[name]
	for i = 0, 200 do
		emit(`ease_{name}`, i / 200, f(i / 200))
	end
end
