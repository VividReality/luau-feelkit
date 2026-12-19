--[[
	Minimal headless use of the kit: a camera rig driven by the headless adapter
	at a fixed 60 fps, with one hit (shake + hit-stop) and one recoil kick.

	Usage, from the repository root:  lune run examples/headless
]]
local Spring = require("../src/Spring")
local Shake = require("../src/Shake")
local HitStop = require("../src/HitStop")
local CameraRig = require("../src/CameraRig")
local FeelLoop = require("../src/FeelLoop")
local HeadlessAdapter = require("../src/HeadlessAdapter")

local rig = CameraRig.new({ Spring = Spring, Shake = Shake, HitStop = HitStop })
local adapter = HeadlessAdapter.new()

local frame = 0
local loop = FeelLoop.start(adapter, rig, function(dt, offset, rotation)
	frame += 1
	if frame % 6 == 0 then
		print(string.format("frame %3d  dt %.4f  offset (%+.4f, %+.4f)  pitch %+.5f rad",
			frame, dt, offset.x, offset.y, rotation.x))
	end
end)

rig:hit(0.8, 0.08, 0) -- trauma 0.8, freeze game time for 80 ms
rig:kick({ x = 2, y = 0, z = 0 }) -- recoil: 2 rad/s upward pitch impulse
adapter.runFixed(60, 1) -- one second at 60 fps

loop:stop()
print(string.format("after 1 s: idle = %s, frames = %d", tostring(rig:isIdle()), loop.frames))
