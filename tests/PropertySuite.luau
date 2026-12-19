-- Property suite for the feel kit (25 properties). `dir` is a module directory (lune) or a table
-- { Spring =, Easing =, Shake =, HitStop =, Squash = } of loaded modules (Roblox).
-- suite.run(dir, seed, cases) -> { {name, cases, ok, message} }
local suite = {}

-- xorshift32 stream; r() -> [0,1), r(a,b) -> uniform in [a,b), r:int(n) -> 1..n
local function newRng(seed: number)
	local s = bit32.bxor(seed % 0x100000000, 0x9E3779B9)
	if s == 0 then s = 1 end
	local self = {}
	local function nextU()
		s = bit32.bxor(s, bit32.lshift(s, 13))
		s = bit32.bxor(s, bit32.rshift(s, 17))
		s = bit32.bxor(s, bit32.lshift(s, 5))
		return s / 0x100000000
	end
	for _ = 1, 8 do nextU() end
	setmetatable(self, { __call = function(_, a, b)
		local u = nextU()
		if a then return a + (b - a) * u end
		return u
	end })
	function self:int(n) return math.floor(nextU() * n) + 1 end
	function self:log(a, b) return math.exp(math.log(a) + (math.log(b) - math.log(a)) * nextU()) end
	function self:pick(t) return t[self:int(#t)] end
	return self
end
suite.newRng = newRng

local INF, NAN = math.huge, 0 / 0
local RATES = { 30, 60, 144, 240 }

local function isFinite(v) return type(v) == "number" and v == v and v ~= INF and v ~= -INF end
local function check(cond, fmt, ...)
	if not cond then error(string.format(fmt, ...), 0) end
end
local function near(a, b, tol, what)
	if not (math.abs(a - b) <= tol) then
		error(string.format("%s: %.17g vs %.17g (diff %.3g > tol %.3g)", what, a, b, math.abs(a - b), tol), 0)
	end
end

function suite.build(dir: any)
	local Spring = if type(dir) == "table" then dir.Spring else require(dir .. "/Spring")
	local Easing = if type(dir) == "table" then dir.Easing else require(dir .. "/Easing")
	local Shake = if type(dir) == "table" then dir.Shake else require(dir .. "/Shake")
	local HitStop = if type(dir) == "table" then dir.HitStop else require(dir .. "/HitStop")
	local Squash = if type(dir) == "table" then dir.Squash else require(dir .. "/Squash")
	local P = {} -- ordered list of { name, fn(r, i) }
	local function prop(name, fn) table.insert(P, { name = name, fn = fn }) end

	---------------------------------------------------------------- Spring
	local TAU = 2 * math.pi
	local function randZeta(r)
		local u = r()
		if u < 0.40 then return r(0.02, 0.98)
		elseif u < 0.50 then return 1 + r(-0.02, 0.02)
		elseif u < 0.55 then return 1 + r(-2e-4, 2e-4)
		elseif u < 0.58 then return 1 + r(-3e-7, 3e-7) -- straddles the critical band
		elseif u < 0.62 then return 1
		elseif u < 0.90 then return r(1.02, 3)
		elseif u < 0.95 then return r(0, 0.02)
		else return r(3, 10) end
	end
	local function randCase(r)
		local c = { f = r:log(0.5, 15), zeta = randZeta(r), x0 = r(-100, 100), v0 = r(-500, 500), g = r(-100, 100) }
		c.w = TAU * c.f
		c.scale = math.abs(c.x0 - c.g) + math.abs(c.v0) / c.w + 1e-6
		return c
	end
	local function mk(c)
		local s = Spring.new(c.x0, c.f, c.zeta)
		s.velocity = c.v0
		s:setTarget(c.g)
		return s
	end

	prop("spring: same state at t=1s when stepped at 30/60/144/240 Hz (tol 1e-9 of scale)", function(r)
		local c = randCase(r)
		local ref = mk(c); ref:step(1)
		for _, hz in RATES do
			local s = mk(c)
			for _ = 1, hz do s:step(1 / hz) end
			near(s.position, ref.position, 1e-9 * c.scale, `position at {hz} Hz (f={c.f}, zeta={c.zeta})`)
			near(s.velocity, ref.velocity, 1e-9 * c.scale * c.w, `velocity at {hz} Hz (f={c.f}, zeta={c.zeta})`)
		end
	end)

	prop("spring: closed form matches an independent RK4 integration of the ODE at t=0.5s (tol 1e-5 of scale)", function(r)
		local c = randCase(r)
		local s = mk(c); s:step(0.5)
		local w, z = c.w, c.zeta
		local x, v = c.x0 - c.g, c.v0
		local h = 0.5 / 4000
		local function acc(xx, vv) return -2 * z * w * vv - w * w * xx end
		for _ = 1, 4000 do
			local k1x, k1v = v, acc(x, v)
			local k2x, k2v = v + 0.5 * h * k1v, acc(x + 0.5 * h * k1x, v + 0.5 * h * k1v)
			local k3x, k3v = v + 0.5 * h * k2v, acc(x + 0.5 * h * k2x, v + 0.5 * h * k2v)
			local k4x, k4v = v + h * k3v, acc(x + h * k3x, v + h * k3v)
			x += h / 6 * (k1x + 2 * k2x + 2 * k3x + k4x)
			v += h / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
		end
		near(s.position - c.g, x, 1e-5 * c.scale, `position (f={c.f}, zeta={c.zeta})`)
		near(s.velocity, v, 1e-5 * c.scale * w, `velocity (f={c.f}, zeta={c.zeta})`)
	end)

	prop("spring: step response never exceeds theoretical overshoot exp(-pi*z/sqrt(1-z^2)); exact at the peak; none for zeta>=1", function(r)
		local c = randCase(r)
		c.v0 = 0
		c.zeta = if r() < 0.7 then r(0.05, 0.98) else r(1, 5)
		if math.abs(c.x0 - c.g) < 1e-3 then c.x0 = c.g + 1 end
		local x0 = c.x0 - c.g
		local os = Spring.overshoot(c.zeta)
		local s = mk(c)
		local hz = r:pick(RATES)
		local worst = 0
		local steps = math.min(4000, math.ceil(hz * 6 / c.f))
		for _ = 1, steps do
			local rel = (s:step(1 / hz) - c.g) / x0
			if -rel > worst then worst = -rel end
		end
		check(worst <= os * (1 + 1e-9) + 1e-12, "overshoot %.12g > bound %.12g (zeta=%.6g f=%.6g hz=%d)", worst, os, c.zeta, c.f, hz)
		if c.zeta < 1 then
			local p = mk(c)
			p:step(math.pi / (c.w * math.sqrt(1 - c.zeta * c.zeta)))
			near((p.position - c.g) / x0, -os, 1e-9, `peak value (zeta={c.zeta})`)
			check(os > 0 and os < 1, "overshoot() out of range")
		else
			check(os == 0, "overshoot() must be 0 for zeta >= 1")
		end
	end)

	prop("spring: stays inside the decay envelope and converges to the target (settled after 40 time constants)", function(r)
		local c = randCase(r)
		c.zeta = if r() < 0.5 then r(0.05, 0.98) else r(0.05, 5)
		local w, z = c.w, c.zeta
		local x0 = c.x0 - c.g
		if z < 0.98 then
			local a, wd = z * w, w * math.sqrt(1 - z * z)
			local amp = math.sqrt(x0 * x0 + ((c.v0 + a * x0) / wd) ^ 2)
			local s = mk(c)
			local hz = r:pick(RATES)
			local t = 0
			for _ = 1, 300 do
				s:step(1 / hz); t += 1 / hz
				check(math.abs(s.position - c.g) <= amp * math.exp(-a * t) * (1 + 1e-9) + 1e-9 * c.scale,
					"outside envelope at t=%.4f (zeta=%.6g f=%.6g)", t, z, c.f)
			end
		end
		local rate = if z <= 1 then z * w else w * (z - math.sqrt(z * z - 1))
		local T = 40 / rate
		local s = mk(c)
		for _ = 1, 600 do s:step(T / 600) end
		check(isFinite(s.position) and isFinite(s.velocity), "not finite")
		near(s.position, c.g, 1e-9 * c.scale, `converged position (zeta={z}, f={c.f})`)
		near(s.velocity, 0, 1e-9 * c.scale * w, "converged velocity")
		check(s:isSettled(1e-6 * c.scale, 1e-6 * c.scale * w), "isSettled false after convergence")
		local one = mk(c); one:step(T)
		near(one.position, c.g, 1e-9 * c.scale, "converged position in one big step")
	end)

	prop("spring: step(a) then step(b) equals step(a+b)", function(r)
		local c = randCase(r)
		local a, b = r(0, 0.5), r(0, 0.5)
		local s1 = mk(c); s1:step(a); s1:step(b)
		local s2 = mk(c); s2:step(a + b)
		near(s1.position, s2.position, 1e-9 * c.scale, `position (zeta={c.zeta})`)
		near(s1.velocity, s2.velocity, 1e-9 * c.scale * c.w, `velocity (zeta={c.zeta})`)
	end)

	local Vec = {}
	Vec.__index = function(t, k)
		if k == "Magnitude" then return math.sqrt(t.x * t.x + t.y * t.y) end
		return nil
	end
	local function vec(x, y) return setmetatable({ x = x, y = y }, Vec) end
	Vec.__add = function(a, b) return vec(a.x + b.x, a.y + b.y) end
	Vec.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y) end
	Vec.__mul = function(a, b)
		if type(a) == "number" then return vec(a * b.x, a * b.y) end
		return vec(a.x * b, a.y * b)
	end

	prop("spring: table and vector-type values match per-component scalar springs; inputs are not mutated", function(r)
		local f, zeta = r:log(0.5, 15), randZeta(r)
		local p0 = { x = r(-50, 50), y = r(-50, 50), z = r(-50, 50) }
		local g0 = { x = r(-50, 50), y = r(-50, 50), z = r(-50, 50) }
		local imp = { x = r(-99, 99), y = r(-99, 99), z = r(-99, 99) }
		local keepP, keepG = table.clone(p0), table.clone(g0)
		local ts = Spring.new(p0, f, zeta); ts:setTarget(g0); ts:impulse(imp)
		local arr = Spring.new({ p0.x, p0.y }, f, zeta); arr:setTarget({ g0.x, g0.y }); arr:impulse({ imp.x, imp.y })
		local vs = Spring.new(vec(p0.x, p0.y), f, zeta); vs:setTarget(vec(g0.x, g0.y)); vs:impulse(vec(imp.x, imp.y))
		local sc = {}
		for _, k in { "x", "y", "z" } do
			sc[k] = Spring.new(p0[k], f, zeta); sc[k]:setTarget(g0[k]); sc[k]:impulse(imp[k])
		end
		for _ = 1, 20 do
			local dt = r(0.001, 0.05)
			local tp = ts:step(dt); local ap = arr:step(dt); local vp = vs:step(dt)
			for _, k in { "x", "y", "z" } do
				local e = sc[k]:step(dt)
				near(tp[k], e, 1e-10 * (1 + math.abs(e)), "table component " .. k)
			end
			near(ap[1], sc.x.position, 1e-10 * (1 + math.abs(ap[1])), "array component 1")
			near(ap[2], sc.y.position, 1e-10 * (1 + math.abs(ap[2])), "array component 2")
			near(vp.x, sc.x.position, 1e-10 * (1 + math.abs(vp.x)), "vector component x")
			near(vp.y, sc.y.position, 1e-10 * (1 + math.abs(vp.y)), "vector component y")
		end
		for _, k in { "x", "y", "z" } do
			check(p0[k] == keepP[k] and g0[k] == keepG[k], "caller's table was mutated")
		end
		-- the spring must own copies: editing the caller's tables later changes nothing
		local before = ts.target.x
		g0.x += 1000; p0.y += 1000
		check(ts.target.x == before and ts.target ~= g0 and ts.position ~= p0, "spring aliases the caller's table")
		ts:snap(g0); vs:snap(vec(1, 2))
		check(ts:isSettled() and vs:isSettled() and ts.position ~= g0, "snap/isSettled")
	end)

	prop("spring: robust to dt<=0, NaN dt, zero frequency, huge dt; zeta=0 conserves energy", function(r)
		local c = randCase(r)
		local s = mk(c)
		for _, bad in { 0, -r(0, 1), NAN, -INF } do
			s:step(bad)
			check(s.position == c.x0 and s.velocity == c.v0, "state changed for dt=%s", tostring(bad))
		end
		local z0 = Spring.new(c.x0, 0, c.zeta); z0:setTarget(c.g); z0:step(0.1)
		check(z0.position == c.x0, "zero frequency must not move")
		c.zeta = math.max(c.zeta, 0.05)
		local big = mk(c); big:step(1e6)
		check(isFinite(big.position) and isFinite(big.velocity), "huge dt not finite")
		near(big.position, c.g, 1e-9 * c.scale, "huge dt lands on target")
		c.zeta = if r() < 0.5 then 0 else -r(0, 2) -- negative damping is treated as 0
		local u = mk(c)
		local x = c.x0 - c.g
		local e0 = c.w * c.w * x * x + c.v0 * c.v0
		for _ = 1, 50 do u:step(r(0.001, 0.1)) end
		local xe = u.position - c.g
		local e1 = c.w * c.w * xe * xe + u.velocity * u.velocity
		near(e1 / (e0 + 1e-12), 1, 1e-9, "energy ratio")
	end)

	---------------------------------------------------------------- Easing
	local families = { "quad", "cubic", "quart", "sine", "expo", "back" }
	local all, monotone = { "linear", "elasticOut", "bounceOut" }, { "linear" }
	for _, fam in families do
		for _, suffix in { "In", "Out", "InOut" } do
			table.insert(all, fam .. suffix)
			if fam ~= "back" then table.insert(monotone, fam .. suffix) end
		end
	end

	prop("easing: f(0)=0 and f(1)=1 exactly; input clamped (t<0, t>1, NaN, inf)", function(r)
		for _, name in all do
			local f = Easing[name]
			check(type(f) == "function", "missing %s", name)
			check(f(0) == 0, "%s(0) = %.17g", name, f(0))
			check(f(1) == 1, "%s(1) = %.17g", name, f(1))
			local lo, hi = -r:log(1e-9, 1e6), 1 + r:log(1e-9, 1e6)
			check(f(lo) == 0 and f(-INF) == 0 and f(NAN) == 0, "%s not clamped below", name)
			check(f(hi) == 1 and f(INF) == 1, "%s not clamped above (t=%.17g)", name, hi)
			check(isFinite(f(r())), "%s not finite", name)
		end
	end)

	prop("easing: non-overshooting curves are monotone and stay in [0,1]", function(r)
		local a, b = r(), r()
		if a > b then a, b = b, a end
		for _, name in monotone do
			local f = Easing[name]
			local fa, fb = f(a), f(b)
			check(fa >= 0 and fb <= 1, "%s out of [0,1]", name)
			check(fa <= fb + 1e-15, "%s not monotone: f(%.17g)=%.17g > f(%.17g)=%.17g", name, a, fa, b, fb)
		end
	end)

	prop("easing: Out(t) = 1 - In(1-t); InOut is point-symmetric about (0.5, 0.5)", function(r)
		local t = r()
		for _, fam in families do
			local fin, fout, fio = Easing[fam .. "In"], Easing[fam .. "Out"], Easing[fam .. "InOut"]
			near(fout(t) + fin(1 - t), 1, 1e-12, fam .. " duality")
			near(fio(t) + fio(1 - t), 1, 1e-12, fam .. " InOut symmetry")
			check(fio(0.5) == 0.5, "%sInOut(0.5) = %.17g", fam, fio(0.5))
			if fam ~= "back" then
				check(fin(t) <= fout(t) + 1e-12, "%s: In should lag Out", fam)
			end
		end
	end)

	prop("easing: continuous (Lipschitz 40) and overshoot curves stay inside their documented range", function(r)
		local t = r()
		local h = r:log(1e-9, 1e-4)
		for _, name in all do
			local f = Easing[name]
			check(math.abs(f(t + h) - f(t)) <= 40 * h + 1e-13, "%s jumps near t=%.9f", name, t)
		end
		check(Easing.backIn(t) >= -0.1001 and Easing.backIn(t) <= 1, "backIn range")
		check(Easing.backOut(t) <= 1.1001 and Easing.backOut(t) >= 0, "backOut range")
		check(Easing.backInOut(t) >= -0.0501 and Easing.backInOut(t) <= 1.0501, "backInOut range")
		check(Easing.elasticOut(t) >= -0.4 and Easing.elasticOut(t) <= 1.4, "elasticOut range")
		check(Easing.bounceOut(t) >= 0 and Easing.bounceOut(t) <= 1, "bounceOut range")
	end)

	prop("easing: lerp hits both ends exactly and is bounded by its ends for monotone curves", function(r)
		local a = r:pick({ -1, 1 }) * r:log(1e-6, 1e6) -- wide magnitudes: a + (b - a) ~= b shows up here
		local b = r:pick({ -1, 1 }) * r:log(1e-6, 1e6)
		local name = r:pick(monotone)
		local f = Easing[name]
		check(Easing.lerp(a, b, 0, f) == a, "lerp(a,b,0) ~= a")
		check(Easing.lerp(a, b, 1, f) == b, "lerp(a,b,1) = %.17g, b = %.17g (%s)", Easing.lerp(a, b, 1, f), b, name)
		check(Easing.lerp(a, b, 1) == b and Easing.lerp(a, b, 7) == b and Easing.lerp(a, b, -1) == a, "lerp clamp")
		local v = Easing.lerp(a, b, r(), f)
		local span = math.abs(a) + math.abs(b)
		check(v >= math.min(a, b) - 1e-12 * span and v <= math.max(a, b) + 1e-12 * span, "lerp out of range")
	end)

	---------------------------------------------------------------- Shake
	local AXES = { "x", "y", "z" }
	local function randShakeCfg(r)
		return {
			decay = r(0.2, 3), exponent = if r() < 0.8 then 2 else 3, frequency = r(1, 30),
			maxOffset = { x = r(0, 5), y = r(0, 5), z = r(0, 5) },
			maxRotation = { x = r(0, 0.5), y = r(0, 0.5), z = r(0, 0.5) },
			intensity = if r() < 0.5 then 1 else r(), seed = r:int(1e6),
		}
	end
	local function with(cfg, overrides)
		local c = table.clone(cfg)
		for k, v in overrides do c[k] = v end
		return c
	end

	prop("shake: |offset| and |rotation| <= max * intensity * trauma^2 (trauma^exponent); trauma stays in [0,1]", function(r)
		local cfg = randShakeCfg(r)
		local sh = Shake.new(cfg)
		for _ = 1, 40 do
			local u = r()
			if u < 0.25 then sh:addTrauma(r(0, 0.7))
			elseif u < 0.30 then sh:addTrauma(r:pick({ -1, NAN, 0, 5 })) end
			local o, rot = sh:update(r:pick({ 1 / 240, 1 / 60, 1 / 30, 0.05, 0, -1, NAN }))
			local tr = sh.trauma
			check(tr >= 0 and tr <= 1, "trauma %.17g out of [0,1]", tr)
			local amt = if cfg.exponent == 2 then tr * tr * cfg.intensity else tr ^ cfg.exponent * cfg.intensity
			for _, k in AXES do
				check(isFinite(o[k]) and isFinite(rot[k]), "not finite")
				check(math.abs(o[k]) <= cfg.maxOffset[k] * amt * (1 + 1e-12), "offset.%s %.9g > bound %.9g (trauma %.4f)", k, math.abs(o[k]), cfg.maxOffset[k] * amt, tr)
				check(math.abs(rot[k]) <= cfg.maxRotation[k] * amt * (1 + 1e-12), "rotation.%s over bound (trauma %.4f)", k, tr)
			end
		end
	end)

	prop("shake: motion is smooth: per-step change <= NOISE_SLOPE * frequency * dt * max; noise in [-1,1]", function(r)
		local cfg = with(randShakeCfg(r), { decay = 0, intensity = 1 })
		local sh = Shake.new(cfg)
		sh:addTrauma(1)
		local o, rot = sh:update(r(0, 10))
		local po, pr = table.clone(o), table.clone(rot)
		for _ = 1, 40 do
			local dt = r(1 / 240, 1 / 30)
			o, rot = sh:update(dt)
			local lim = Shake.NOISE_SLOPE * cfg.frequency * dt
			for _, k in AXES do
				check(math.abs(o[k] - po[k]) <= cfg.maxOffset[k] * lim * (1 + 1e-9) + 1e-12, "offset.%s jumped %.6g > %.6g in dt=%.5f", k, math.abs(o[k] - po[k]), cfg.maxOffset[k] * lim, dt)
				check(math.abs(rot[k] - pr[k]) <= cfg.maxRotation[k] * lim * (1 + 1e-9) + 1e-12, "rotation.%s jumped", k)
			end
			po, pr = table.clone(o), table.clone(rot)
		end
		local x, h, seed = r(-1e4, 1e4), r:log(1e-6, 0.2), r:int(1e6)
		local n0, n1 = Shake.noise(x, seed), Shake.noise(x + h, seed)
		check(math.abs(n0) <= 1 and math.abs(n1) <= 1, "noise out of [-1,1]")
		check(math.abs(n1 - n0) <= Shake.NOISE_SLOPE * h + 1e-9, "noise slope too steep")
	end)

	prop("shake: trauma decays linearly to exactly 0 and output becomes exactly 0; never rises without a hit", function(r)
		local cfg = randShakeCfg(r)
		local sh = Shake.new(cfg)
		local a = r(0.05, 1)
		sh:addTrauma(a)
		local t, prev = 0, sh.trauma
		local life = a / cfg.decay
		while t < life + 0.2 do
			local dt = r(1 / 240, 1 / 20)
			local o, rot = sh:update(dt); t += dt
			check(sh.trauma <= prev, "trauma rose without a hit")
			near(sh.trauma, math.max(0, a - cfg.decay * t), 1e-9, "linear decay")
			prev = sh.trauma
			if t > life + 1e-6 then
				check(sh.trauma == 0, "trauma %.17g after its lifetime", sh.trauma)
				for _, k in AXES do check(o[k] == 0 and rot[k] == 0, "non-zero output with zero trauma") end
			end
		end
	end)

	prop("shake: same output at t=0.5s when stepped at 30/60/144/240 Hz", function(r)
		local cfg = with(randShakeCfg(r), { decay = r(0.2, 1.5) })
		local ref
		for _, hz in RATES do
			local sh = Shake.new(cfg)
			sh:addTrauma(1)
			local o, rot
			for _ = 1, hz / 2 do o, rot = sh:update(1 / hz) end
			local snap = { o.x, o.y, o.z, rot.x, rot.y, rot.z, sh.trauma }
			if ref then
				for i, v in snap do near(v, ref[i], 1e-9, `channel {i} at {hz} Hz`) end
			else
				ref = snap
			end
		end
	end)

	prop("shake: deterministic per seed; seeds and axes are independent; intensity scales output and 0 disables it", function(r)
		local one = { x = 1, y = 1, z = 1 }
		local cfg = with(randShakeCfg(r), { decay = 0.1, intensity = 1, maxOffset = one, maxRotation = one })
		local k = r(0.05, 0.95)
		local a, b = Shake.new(cfg), Shake.new(cfg)
		local other = Shake.new(with(cfg, { seed = cfg.seed + r:int(1000) }))
		local scaled = Shake.new(with(cfg, { intensity = k }))
		local off = Shake.new(with(cfg, { intensity = 0 }))
		local seedDiff, moved = false, false
		for _, s in { a, b, other, scaled, off } do s:addTrauma(1) end
		for _ = 1, 20 do
			local dt = r(0.005, 0.05)
			local oa, ra = a:update(dt)
			local ob, rb = b:update(dt)
			local oo = other:update(dt)
			local os, rs = scaled:update(dt)
			local oz, rz = off:update(dt)
			for _, ax in AXES do
				check(oa[ax] == ob[ax] and ra[ax] == rb[ax], "same seed gave different output")
				near(os[ax], k * oa[ax], 1e-12, "intensity scaling (offset)")
				near(rs[ax], k * ra[ax], 1e-12, "intensity scaling (rotation)")
				check(oz[ax] == 0 and rz[ax] == 0, "intensity 0 must give zero output")
				if oa[ax] ~= oo[ax] then seedDiff = true end
				if oa[ax] ~= 0 then moved = true end
			end
			local vals = { oa.x, oa.y, oa.z, ra.x, ra.y, ra.z }
			for i = 1, 6 do
				for j = i + 1, 6 do
					check(vals[i] ~= vals[j], "channels %d and %d are identical", i, j)
				end
			end
		end
		check(seedDiff, "different seeds gave identical shake")
		check(moved, "no motion")
	end)

	prop("shake: noise is not degenerate (covers +-0.5, mean near 0) and is correlated at short lags", function(r)
		local seed = r:int(1e6)
		local n, sum, lo, hi = 1500, 0, 1, -1
		local sxy, sxx, syy = 0, 0, 0
		local x0 = r(-1000, 1000)
		for i = 1, n do
			local x = x0 + i * 0.37
			local v = Shake.noise(x, seed)
			local w = Shake.noise(x + 0.02, seed)
			sum += v; lo = math.min(lo, v); hi = math.max(hi, v)
			sxy += v * w; sxx += v * v; syy += w * w
		end
		check(hi > 0.5 and lo < -0.5, "noise range [%.3f, %.3f] too small", lo, hi)
		check(math.abs(sum / n) < 0.15, "noise mean %.3f", sum / n)
		check(sxy / math.sqrt(sxx * syy) > 0.98, "short-lag correlation %.3f (white noise?)", sxy / math.sqrt(sxx * syy))
	end)

	---------------------------------------------------------------- HitStop
	-- Reference model: plain list of intervals; scale at time t by brute force.
	local function refScale(list, t)
		local s = 1
		for _, q in list do
			if q.start <= t and t < q.stop and q.scale < s then s = q.scale end
		end
		return s
	end
	local function refIntegral(list, t0, t1)
		local cuts = { t0, t1 }
		for _, q in list do
			if q.start > t0 and q.start < t1 then table.insert(cuts, q.start) end
			if q.stop > t0 and q.stop < t1 then table.insert(cuts, q.stop) end
		end
		table.sort(cuts)
		local total = 0
		for i = 1, #cuts - 1 do
			local a, b = cuts[i], cuts[i + 1]
			if b > a then total += (b - a) * refScale(list, (a + b) / 2) end
		end
		return total
	end
	local function randReq(r)
		local d = r:pick({ r(0, 0.4), r(0, 0.4), r(0, 0.05), r(0.4, 3), 1e9, 0, -r(0, 1), NAN, INF })
		local s = r:pick({ 0, r(0, 1), r(0, 1), r(0, 0.2), -r(0, 2), 1, r(1, 3), NAN, INF, -INF })
		return d, s
	end
	local function refAdd(list, hs, now, d, s, id)
		-- mirror of the documented rules, written independently
		local valid = isFinite(d) and isFinite(s) and d > 0
		if valid then
			s = math.max(hs.minScale, math.min(1, s))
			if s >= 1 then valid = false end
		end
		check((id ~= nil) == valid, "request(%s, %s) returned %s", tostring(d), tostring(s), tostring(id))
		if valid then
			table.insert(list, { start = now, stop = now + math.min(d, hs.maxDuration), scale = s, id = id })
		end
	end

	prop("hitstop: under random request/cancel/update interleavings scale = strongest active request, stays in [minScale,1], scaledDt in [0,dt] and equals the exact integral", function(r)
		local hs = HitStop.new({ maxDuration = r:pick({ 0.5, 0.25, 1 }), minScale = r:pick({ 0, 0, 0.05 }) })
		local list, now, total = {}, 0, 0
		for _ = 1, 60 do
			local u = r()
			if u < 0.35 then
				local d, s = randReq(r)
				refAdd(list, hs, now, d, s, hs:request(d, s))
			elseif u < 0.45 and #list > 0 then
				local q = r:pick(list)
				hs:cancel(q.id)
				if q.stop > now then q.stop = now end
			else
				local dt = r:pick({ r(0, 0.1), r(0, 0.02), 1 / 60, 1 / 240, 0, -0.01, NAN, INF })
				local scaled, scale = hs:update(dt)
				if isFinite(dt) and dt > 0 then
					check(scaled >= 0 and scaled <= dt, "scaledDt %.17g outside [0, %.17g]", scaled, dt)
					near(scaled, refIntegral(list, now, now + dt), 1e-12, "scaledDt vs exact integral")
					now += dt
				else
					check(scaled == 0, "bad dt must give 0 scaled time")
				end
				total += scaled
				check(scale >= hs.minScale and scale <= 1, "scale %.17g out of range", scale)
				check(scale == refScale(list, now), "scale %.6g ~= strongest active %.6g", scale, refScale(list, now))
			end
			check(hs:scale() == refScale(list, now), "scale() %.6g ~= strongest active %.6g", hs:scale(), refScale(list, now))
			check(hs.now == now, "clock drifted")
		end
		check(total <= now + 1e-12, "game time ran ahead of real time")
	end)

	prop("hitstop: never stuck: maxDuration after the last request, in any chunking, scale is 1 and time runs 1:1", function(r)
		local hs = HitStop.new({ maxDuration = r:pick({ 0.5, 0.25, 1 }) })
		for _ = 1, 30 do
			local u = r()
			if u < 0.6 then hs:request(randReq(r))
			elseif u < 0.7 then hs:cancel(r:int(30))
			else hs:update(r(0, 0.05)) end
		end
		local left = hs.maxDuration + 1e-9
		while left > 0 do
			local dt = math.min(left, r:pick({ 1 / 240, 1 / 30, 0.2, 1 }))
			local _, scale = hs:update(dt)
			check(scale >= 0 and scale <= 1, "scale out of range")
			left -= dt
			if left < 1e-12 then left = 0 end
		end
		check(hs:scale() == 1, "scale %.6g after every request should have expired", hs:scale())
		check(hs:activeCount() == 0, "requests still active")
		local dt = r(0.001, 0.1)
		local scaled, scale = hs:update(dt)
		check(scaled == dt and scale == 1, "time not 1:1 after expiry")
		check(next(hs._requests) == nil, "expired requests not released")
	end)

	prop("hitstop: total game time over 1s is the same at 30/60/120/240 Hz (and 144 Hz when all requests start at t=0)", function(r)
		local n = r:int(5)
		local plan = {}
		local startOnly = r() < 0.5
		for i = 1, n do
			plan[i] = { at = if startOnly then 0 else (r:int(20) - 1), d = r(0.01, 0.45), s = r:pick({ 0, 0.05, r(0, 1) }) }
		end
		local list = {}
		for _, p in plan do
			if p.s < 1 then table.insert(list, { start = p.at / 30, stop = p.at / 30 + p.d, scale = p.s }) end
		end
		local expected = refIntegral(list, 0, 1)
		local rates = if startOnly then { 30, 60, 120, 144, 240 } else { 30, 60, 120, 240 }
		for _, hz in rates do
			local hs = HitStop.new()
			local total = 0
			for frame = 0, hz - 1 do
				for _, p in plan do
					if p.at * hz == frame * 30 then hs:request(p.d, p.s) end
				end
				total += (hs:update(1 / hz))
			end
			near(total, expected, 1e-9, `game time at {hz} Hz`)
		end
	end)

	prop("hitstop: overlapping weak-long and strong-short requests: strong wins while active, then weak resumes, then 1", function(r)
		local hs = HitStop.new()
		local weak, strong = r(0.3, 0.9), r(0, 0.25)
		local dShort, dLong = r(0.02, 0.2), r(0.42, 0.5) -- long must outlive both updates below (<= 1.9 * dShort)
		if r() < 0.5 then
			hs:request(dLong, weak); hs:request(dShort, strong)
		else
			hs:request(dShort, strong); hs:request(dLong, weak)
		end
		check(hs:scale() == strong, "strongest should win immediately")
		local _, s1 = hs:update(dShort * r(0.1, 0.9))
		check(s1 == strong, "strong request lost while still active")
		local _, s2 = hs:update(dShort)
		check(s2 == weak, "weak request should resume after the strong one expires (got %.6g)", s2)
		local _, s3 = hs:update(dLong)
		check(s3 == 1, "should be back to 1")
		local id = hs:request(0.3, 0)
		hs:cancel(id)
		check(hs:scale() == 1, "cancel did not restore scale")
		hs:request(0.3, 0); hs:clear()
		check(hs:scale() == 1 and (hs:update(0.1)) == 0.1, "clear did not restore scale")
	end)

	---------------------------------------------------------------- Squash
	local function randS(r)
		return r:pick({ r:log(1e-3, 1e3), r(0.2, 5), r(0.5, 2), 0, -r(0, 5), NAN, INF, -INF, 1 })
	end
	local function randSpeed(r)
		return r:pick({ r(0, 200), r(0, 200), r(0, 10), -r(0, 200), 0, NAN, INF, -INF })
	end
	local function randRef(r)
		return r:pick({ r(0.1, 200), r(0.1, 200), r(0.1, 200), 0, -1, NAN, INF })
	end

	prop("squash: scales are finite, positive, clamped, and preserve volume (3D) / area (2D) within 1e-12", function(r)
		local s = randS(r)
		local along, across = Squash.scales(s)
		check(isFinite(along) and isFinite(across) and along > 0 and across > 0, "bad scales for s=%s", tostring(s))
		check(along >= Squash.MIN and along <= Squash.MAX, "along %.6g not clamped", along)
		near(along * across * across, 1, 1e-12, "3D volume")
		local a2, c2 = Squash.scales(s, 2)
		check(isFinite(a2) and isFinite(c2) and a2 > 0 and c2 > 0, "bad 2D scales")
		near(a2 * c2, 1, 1e-12, "2D area")
		if isFinite(s) and s >= Squash.MIN and s <= Squash.MAX then
			check(along == s, "in-range s must pass through unchanged")
			check(s == 1 or (s > 1) == (across < 1), "stretch must thin, squash must widen")
		end
	end)

	prop("squash: fromVelocity in [1, 1+max] and monotone; fromImpact in [1-max, 1] and monotone; safe for NaN/inf/negative", function(r)
		local ref = randRef(r)
		local m = r:pick({ r(0, 1), r(0, 1), 0.3, 0, 10, -1 })
		local v1, v2 = randSpeed(r), randSpeed(r)
		local mv = math.clamp(m, 0, Squash.MAX - 1)
		local mi = math.clamp(m, 0, 1 - Squash.MIN)
		local a1, a2 = Squash.fromVelocity(v1, ref, m), Squash.fromVelocity(v2, ref, m)
		local b1, b2 = Squash.fromImpact(v1, ref, m), Squash.fromImpact(v2, ref, m)
		for _, a in { a1, a2 } do
			check(isFinite(a) and a >= 1 and a <= 1 + mv + 1e-12, "fromVelocity %s out of [1, %.4f] (v=%s/%s ref=%s)", tostring(a), 1 + mv, tostring(v1), tostring(v2), tostring(ref))
		end
		for _, b in { b1, b2 } do
			check(isFinite(b) and b <= 1 and b >= 1 - mi - 1e-12 and b >= Squash.MIN - 1e-12, "fromImpact %s out of [%.4f, 1] (v=%s/%s ref=%s)", tostring(b), 1 - mi, tostring(v1), tostring(v2), tostring(ref))
		end
		if isFinite(v1) and isFinite(v2) and isFinite(ref) and ref > 0 then
			if math.abs(v1) <= math.abs(v2) then
				check(a1 <= a2 and b1 >= b2, "not monotone in speed")
			end
			check(Squash.fromVelocity(0, ref, m) == 1 and Squash.fromImpact(0, ref, m) == 1, "zero speed must give 1")
			near(Squash.fromVelocity(ref, ref, m), 1 + mv, 1e-12, "full stretch at refSpeed")
			near(Squash.fromImpact(ref * 3, ref, m), 1 - mi, 1e-12, "full squash beyond refSpeed")
			check(Squash.fromVelocity(-v1, ref, m) == a1, "sign of speed must not matter")
		end
		local al, ac = Squash.scales(a1); near(al * ac * ac, 1, 1e-12, "volume after fromVelocity")
		al, ac = Squash.scales(b1); near(al * ac * ac, 1, 1e-12, "volume after fromImpact")
	end)

	prop("squash: apply() keeps x*y*z volume within 1e-12 relative, scales only the chosen axis by `along`, does not mutate", function(r)
		local size = { x = r:log(0.01, 100), y = r:log(0.01, 100), z = r:log(0.01, 100) }
		local keep = table.clone(size)
		local axis = r:pick(AXES)
		local s = randS(r)
		local out = Squash.apply(size, axis, s)
		local along, across = Squash.scales(s)
		local v0, v1 = size.x * size.y * size.z, out.x * out.y * out.z
		near(v1 / v0, 1, 1e-12, `volume ratio (s={s}, axis={axis})`)
		for _, k in AXES do
			check(size[k] == keep[k], "input mutated")
			near(out[k] / size[k], if k == axis then along else across, 1e-12, "axis " .. k)
		end
		check(out ~= size, "must return a new table")
	end)

	return P
end

-- Runs every property `cases` times. Each property has its own random stream.
function suite.run(dir: any, seed: number, cases: number)
	local ok, P = pcall(suite.build, dir)
	if not ok then
		return { { name = "load modules", cases = 0, ok = false, message = tostring(P) } }
	end
	local results = {}
	for index, p in P do
		local r = newRng(seed + index * 7919)
		local res = { name = p.name, cases = 0, ok = true, message = nil :: string? }
		for i = 1, cases do
			local good, err = pcall(p.fn, r, i)
			res.cases = i
			if not good then
				res.ok = false
				res.message = `case {i}: {err}`
				break
			end
		end
		table.insert(results, res)
	end
	return results
end

return suite
