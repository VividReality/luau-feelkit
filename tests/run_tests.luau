--[[
	Property tests for the pure FeelKit modules (Spring, Easing, Shake, HitStop, Squash).

	Usage, from the repository root:
	  lune run tests/run_tests [seed] [casesPerProperty] [moduleDir]

	  seed              integer seed for the xorshift generator (default 20261216)
	  casesPerProperty  random cases per property (default 1000)
	  moduleDir         folder holding the modules, relative to the repository root
	                    (default src). Used by tools/mutation_check.py.

	The suite runs twice: once with the modules passed in as a table (the form a
	Roblox script uses after requiring ModuleScripts) and once with a folder path
	(string requires under Lune). Both must pass.
]]
local process = require("@lune/process")
local PropertySuite = require("./PropertySuite")

local seed = tonumber(process.args[1]) or 20261216
local cases = tonumber(process.args[2]) or 1000
local moduleDir = process.args[3] or "src"
-- requires are resolved relative to the file in tests/, so step up to the root
local dir = "../" .. moduleDir

local modules = {}
for _, name in { "Spring", "Easing", "Shake", "HitStop", "Squash" } do
	modules[name] = require(dir .. "/" .. name)
end

local t0 = os.clock()
local failedTotal = 0
for _, form in { { "table", modules }, { "path", dir } } do
	local results = PropertySuite.run(form[2], seed, cases)
	local passed, failed, total = 0, 0, 0
	for _, res in results do
		total += res.cases
		if res.ok then
			passed += 1
			if form[1] == "table" then
				print(`PASS  {res.cases} cases  {res.name}`)
			end
		else
			failed += 1
			print(`FAIL  [{form[1]} form] {res.name}\n      {res.message}`)
		end
	end
	failedTotal += failed
	print(string.format("SUMMARY properties (%s form) dir=%s seed=%d properties=%d passed=%d failed=%d cases_run=%d",
		form[1], moduleDir, seed, #results, passed, failed, total))
end
print(string.format("TIME %.1fs", os.clock() - t0))
process.exit(if failedTotal == 0 then 0 else 1)
