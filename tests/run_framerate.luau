--[[
	Frame-rate independence tests: the same scenario stepped at different frame
	rates (and with irregular frame times) must give the same result within a
	stated tolerance.

	Usage, from the repository root:
	  lune run tests/run_framerate [seed] [casesPerTest] [moduleDir]

	  seed          integer seed (default 20261217)
	  casesPerTest  random scenarios per test (default 200)
	  moduleDir     folder holding the modules, relative to the repository root
	                (default src). Used by tools/mutation_check.py.
]]
local process = require("@lune/process")
local FrameRateSuite = require("./FrameRateSuite")

local seed = tonumber(process.args[1]) or 20261217
local cases = tonumber(process.args[2]) or 200
local moduleDir = process.args[3] or "src"
-- requires are resolved relative to this file, so step up to the root
local dir = "../" .. moduleDir

local t0 = os.clock()
local D = {}
for _, name in { "Spring", "Shake", "HitStop", "CameraRig", "FeelLoop", "HeadlessAdapter" } do
	D[name] = require(dir .. "/" .. name)
end
local results = FrameRateSuite.run(D, seed, cases)
local passed, failed, total = 0, 0, 0
for _, res in results do
	total += res.cases
	if res.ok then
		passed += 1
		print(string.format("PASS  %d cases  worst error %.3g of tolerance  %s", res.cases, res.worst, res.name))
	else
		failed += 1
		print(`FAIL  {res.name}\n      {res.message}`)
	end
end
print(string.format("SUMMARY framerate dir=%s seed=%d tests=%d passed=%d failed=%d cases_run=%d time=%.1fs",
	moduleDir, seed, #results, passed, failed, total, os.clock() - t0))
process.exit(if failed == 0 then 0 else 1)
