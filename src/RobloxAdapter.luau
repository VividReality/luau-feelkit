--!strict
--[[
	RobloxAdapter: the only kit module that touches the Roblox engine.
	CLIENT ONLY (the render step does not exist on the server).

	NOT YET RUN IN ROBLOX STUDIO. Every engine name used here was checked
	against the official API reference (create.roblox.com/docs) in December 2026:

	  game:GetService("RunService")
	  RunService:IsClient()
	  RunService:BindToRenderStep(name, priority, fn)   fn receives deltaTime
	  RunService:UnbindFromRenderStep(name)
	  RunService.PreRender / PreSimulation / PostSimulation  (:Connect -> :Disconnect)
	  Enum.RenderPriority.Camera.Value                  (200)
	  workspace.CurrentCamera, Camera.CFrame
	  CFrame.new(x, y, z), CFrame.Angles(rx, ry, rz), CFrame * CFrame, CFrame:GetComponents()
	  os.clock()

	Why BindToRenderStep and not a plain PreRender connection for the camera:
	the docs say "For strict control over order, use BindToRenderStep() instead
	of PreRender", and the default camera scripts run at priority 200. The
	adapter binds at Camera - 1 (remove last frame's offset before the default
	camera runs) and Camera + 1 (apply this frame's offset after it).
]]

local RunService = game:GetService("RunService")

local RobloxAdapter = {}

-- documented per-frame events, by role
local STEP_EVENTS = {
	render = "PreRender", -- client only; replaces RenderStepped
	preSimulation = "PreSimulation", -- replaces Stepped
	postSimulation = "PostSimulation",
}

function RobloxAdapter.new()
	if not RunService:IsClient() then
		error("RobloxAdapter must run on the client (LocalScript, or Script with RunContext = Client)", 2)
	end

	local adapter = { name = "roblox" }

	function adapter.clock(): number
		return os.clock()
	end

	function adapter.bindFrame(name: string, beforeCamera: () -> (), afterCamera: (number) -> ())
		local cameraPriority = Enum.RenderPriority.Camera.Value
		local beforeName, afterName = name .. ".before", name .. ".after"
		RunService:BindToRenderStep(beforeName, cameraPriority - 1, function(_deltaTime: number)
			beforeCamera()
		end)
		RunService:BindToRenderStep(afterName, cameraPriority + 1, function(deltaTime: number)
			afterCamera(deltaTime)
		end)
		local bound = true
		return function()
			if bound then
				bound = false
				RunService:UnbindFromRenderStep(beforeName)
				RunService:UnbindFromRenderStep(afterName)
			end
		end
	end

	-- Plain per-frame event for work that is not camera ordering sensitive.
	-- kind: "render" (PreRender), "preSimulation", "postSimulation".
	-- fn receives the event's delta time. Returns a disconnect function.
	function adapter.onStep(kind: string, fn: (number) -> ())
		local eventName = STEP_EVENTS[kind]
		if eventName == nil then
			error(`RobloxAdapter.onStep: unknown kind "{kind}"`, 2)
		end
		local connection = (RunService :: any)[eventName]:Connect(fn)
		return function()
			connection:Disconnect()
		end
	end

	function adapter.readCamera(): CFrame
		return workspace.CurrentCamera.CFrame
	end

	function adapter.writeCamera(pose: CFrame)
		workspace.CurrentCamera.CFrame = pose
	end

	-- Exact comparison of the 12 stored components.
	function adapter.samePose(a: CFrame, b: CFrame): boolean
		local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12 = a:GetComponents()
		local b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, b11, b12 = b:GetComponents()
		return a1 == b1 and a2 == b2 and a3 == b3 and a4 == b4 and a5 == b5 and a6 == b6
			and a7 == b7 and a8 == b8 and a9 == b9 and a10 == b10 and a11 == b11 and a12 == b12
	end

	-- pose moved by (ox, oy, oz) studs and rotated by (rx, ry, rz) radians, in
	-- the camera's own space. CFrame.Angles applies X, then Y, then Z.
	function adapter.offsetPose(pose: CFrame, ox: number, oy: number, oz: number, rx: number, ry: number, rz: number): CFrame
		return pose * CFrame.new(ox, oy, oz) * CFrame.Angles(rx, ry, rz)
	end

	return adapter
end

return RobloxAdapter
