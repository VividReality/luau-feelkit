--[[
	HitStop: time-scale scheduler for hit pause / slow motion.

	request(duration, scale) asks for the game clock to run at `scale`
	(0 = frozen, 1 = normal) for `duration` real seconds. Requests may overlap;
	at any instant the strongest (lowest scale) active request wins.

	update(realDt) advances the real clock and returns
		scaledDt  -- how much game time passed during this real step
		scale     -- time scale in effect at the end of the step
	scaledDt is the exact integral of the scale over the step (requests that
	expire part-way through a frame only slow the part they cover), so total
	game time does not depend on frame rate.

	Guarantees: scale is always in [minScale, 1] with minScale >= 0, so time
	never runs backwards; every request expires after at most maxDuration real
	seconds, so the clock cannot get stuck.
]]

local HitStop = {}
HitStop.__index = HitStop

export type Config = {
	maxDuration: number?, -- cap for one request, seconds (default 0.5)
	minScale: number?, -- lowest allowed scale (default 0)
}

function HitStop.new(config: Config?)
	local c: Config = config or {}
	local self = setmetatable({}, HitStop)
	self.now = 0
	self.maxDuration = math.max(0, c.maxDuration or 0.5)
	self.minScale = math.clamp(c.minScale or 0, 0, 1)
	self._requests = {} :: { [number]: { expiry: number, scale: number } }
	self._nextId = 1
	return self
end

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Returns an id (for cancel), or nil when the request is a no-op or invalid.
function HitStop:request(duration: number, scale: number?): number?
	local s = if scale == nil then 0 else scale
	if not finite(duration) or not finite(s) or duration <= 0 then
		return nil
	end
	s = math.clamp(s, self.minScale, 1)
	if s >= 1 then
		return nil
	end
	local id = self._nextId
	self._nextId = id + 1
	self._requests[id] = {
		expiry = self.now + math.min(duration, self.maxDuration),
		scale = s,
	}
	return id
end

function HitStop:cancel(id: number?)
	if id ~= nil then
		self._requests[id] = nil
	end
end

function HitStop:clear()
	table.clear(self._requests)
end

-- Time scale in effect right now.
function HitStop:scale(): number
	local s = 1
	for _, r in self._requests do
		if r.expiry > self.now and r.scale < s then
			s = r.scale
		end
	end
	return s
end

function HitStop:activeCount(): number
	local n = 0
	for _, r in self._requests do
		if r.expiry > self.now then
			n += 1
		end
	end
	return n
end

function HitStop:update(realDt: number): (number, number)
	if not finite(realDt) or realDt <= 0 then
		return 0, self:scale()
	end
	local t = self.now
	local stop = t + realDt
	local scaled = 0
	local requests = self._requests
	if next(requests) == nil then
		-- nothing active: return realDt itself ((t + dt) - t is not always dt)
		self.now = stop
		return realDt, 1
	end
	while true do
		-- strongest active request, and the first expiry inside this step
		local s = 1
		local nextExpiry = stop
		for id, r in requests do
			if r.expiry <= t then
				requests[id] = nil
			else
				if r.scale < s then
					s = r.scale
				end
				if r.expiry < nextExpiry then
					nextExpiry = r.expiry
				end
			end
		end
		scaled += (nextExpiry - t) * s
		t = nextExpiry -- assign, never accumulate, so the loop always advances
		if t >= stop then
			break
		end
	end
	self.now = stop
	for id, r in requests do
		if r.expiry <= stop then
			requests[id] = nil
		end
	end
	if scaled > realDt then
		scaled = realDt -- rounding guard
	end
	return scaled, self:scale()
end

return HitStop
