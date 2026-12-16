--[[
	Car Boost - Slow / Medium / Fast presets (GUI) + Anti-Drift

	Click a preset (SLOW / MEDIUM / FAST) or press O to toggle.
	ANTI-DRIFT is a separate toggle (on by default): it cancels sideways
	slip and damps yaw, so the car tracks straight instead of fishtailing.

	The boost is a pure forward force applied to the car you are driving.
	It does NOT touch the engine, gearbox, final drive, hp or any other
	component, so the car still drives, shifts and climbs like stock.

	Speed readout is in km/h (1 stud/s ~= 1.008 km/h here).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TOGGLE_KEY = Enum.KeyCode.O
local DRIFT_KEY = Enum.KeyCode.L

local PRESETS = {
	slow = { label = "SLOW", cap = 200, accel = 20, color = Color3.fromRGB(84, 140, 210) },
	medium = { label = "MEDIUM", cap = 280, accel = 40, color = Color3.fromRGB(220, 165, 60) },
	fast = { label = "FAST", cap = 400, accel = 75, color = Color3.fromRGB(220, 80, 80) },
}
local PRESET_ORDER = { "slow", "medium", "fast" }

-- Anti-drift tuning
local DRIFT_GRIP = 12          -- how hard sideways speed is cancelled (1/s)
local DRIFT_MAX_G = 2.5        -- max sideways correction, in gravities
local DRIFT_TAU = 0.8          -- yaw damping time constant (s)
local DRIFT_SPEED_MIN = 8      -- only help once actually rolling
local DRIFT_SLIP_START = 0.25  -- slip ratio where boost starts backing off

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

if env.__CarBoost and env.__CarBoost.destroy then
	env.__CarBoost.destroy()
end

local state = {
	enabled = false,
	preset = "medium",
	antiDrift = true,
	car = nil,
	force = nil,
	torque = nil,
	attachment = nil,
	speed = 0,
	conns = {},
	retargetAt = 0,
}

-- ---------------------------------------------------------------- target ---

local function carHasTune(model)
	return model and model:IsA("Model") and model:FindFirstChild("A-Chassis Tune") ~= nil
end

local function carFromSeat()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	if not seat then return nil end
	local node = seat
	while node and node ~= workspace do
		if node:IsA("Model") and carHasTune(node) then
			return node, true
		end
		node = node.Parent
	end
	return nil
end

local function carFromDriverValue()
	for _, m in ipairs(workspace:GetChildren()) do
		if carHasTune(m) then
			local driver = m:FindFirstChild("driver")
			if driver and driver:IsA("ObjectValue") and driver.Value == player then
				return m, true
			end
		end
	end
	return nil
end

local function resolveCar()
	return carFromSeat() or carFromDriverValue()
end

local function chassisPart(car)
	local body = car:FindFirstChild("Body")
	local center = body and body:FindFirstChild("center")
	if center and center:IsA("BasePart") then
		return center
	end
	if car.PrimaryPart then
		return car.PrimaryPart
	end
	for _, d in ipairs(car:GetDescendants()) do
		if d:IsA("BasePart") and not d.Anchored then
			return d
		end
	end
	return nil
end

-- ------------------------------------------------------------ force setup ---

local function detachForce()
	if state.torque then
		state.torque:Destroy()
		state.torque = nil
	end
	if state.force then
		state.force:Destroy()
		state.force = nil
	end
	if state.attachment then
		state.attachment:Destroy()
		state.attachment = nil
	end
end

local function attachForce(car)
	detachForce()
	local part = chassisPart(car)
	if not part then return false end

	local attachment = Instance.new("Attachment")
	attachment.Name = "CarBoostAtt"
	attachment.Parent = part

	local force = Instance.new("VectorForce")
	force.Name = "CarBoostForce"
	force.Attachment0 = attachment
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Force = Vector3.zero
	force.Parent = part

	local torque = Instance.new("Torque")
	torque.Name = "CarBoostTorque"
	torque.Attachment0 = attachment
	torque.RelativeTo = Enum.ActuatorRelativeTo.World
	torque.Torque = Vector3.zero
	torque.Parent = part

	state.force = force
	state.torque = torque
	state.attachment = attachment
	return true
end

-- -------------------------------------------------------------------- GUI ---

local gui = Instance.new("ScreenGui")
gui.Name = "CarBoostGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 9999
gui.Parent = player:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(238, 204)
panel.Position = UDim2.fromOffset(24, 140)
panel.BackgroundColor3 = Color3.fromRGB(18, 20, 24)
panel.BackgroundTransparency = 0.08
panel.BorderSizePixel = 0
panel.Active = true
panel.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 10)
corner.Parent = panel

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(60, 66, 78)
stroke.Thickness = 1
stroke.Parent = panel

local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.Position = UDim2.fromOffset(14, 10)
title.Size = UDim2.new(1, -100, 0, 18)
title.Font = Enum.Font.GothamBold
title.Text = "CAR BOOST"
title.TextSize = 13
title.TextColor3 = Color3.fromRGB(235, 238, 245)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = panel

local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(14, 30)
status.Size = UDim2.new(1, -28, 0, 16)
status.Font = Enum.Font.Gotham
status.Text = "Sit in a car to boost"
status.TextSize = 11
status.TextColor3 = Color3.fromRGB(150, 156, 168)
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextTruncate = Enum.TextTruncate.AtEnd
status.Parent = panel

local toggleButton = Instance.new("TextButton")
toggleButton.Name = "Toggle"
toggleButton.Position = UDim2.new(1, -78, 0, 10)
toggleButton.Size = UDim2.fromOffset(64, 32)
toggleButton.BackgroundColor3 = Color3.fromRGB(70, 72, 82)
toggleButton.BorderSizePixel = 0
toggleButton.Font = Enum.Font.GothamBold
toggleButton.Text = "OFF"
toggleButton.TextSize = 13
toggleButton.TextColor3 = Color3.fromRGB(240, 242, 248)
toggleButton.Parent = panel

local toggleCorner = Instance.new("UICorner")
toggleCorner.CornerRadius = UDim.new(0, 8)
toggleCorner.Parent = toggleButton

local presetButtons = {}

for index, key in ipairs(PRESET_ORDER) do
	local preset = PRESETS[key]
	local b = Instance.new("TextButton")
	b.Name = key
	b.Position = UDim2.fromOffset(14 + (index - 1) * 70, 54)
	b.Size = UDim2.fromOffset(64, 30)
	b.BackgroundColor3 = Color3.fromRGB(40, 43, 50)
	b.BorderSizePixel = 0
	b.Font = Enum.Font.GothamBold
	b.Text = preset.label
	b.TextSize = 11
	b.TextColor3 = Color3.fromRGB(215, 220, 230)
	b.Parent = panel

	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 7)
	c.Parent = b

	presetButtons[key] = b
end

local driftButton = Instance.new("TextButton")
driftButton.Name = "AntiDrift"
driftButton.Position = UDim2.fromOffset(14, 92)
driftButton.Size = UDim2.fromOffset(210, 26)
driftButton.BackgroundColor3 = Color3.fromRGB(40, 43, 50)
driftButton.BorderSizePixel = 0
driftButton.Font = Enum.Font.GothamBold
driftButton.Text = "ANTI-DRIFT"
driftButton.TextSize = 11
driftButton.TextColor3 = Color3.fromRGB(215, 220, 230)
driftButton.Parent = panel

local driftCorner = Instance.new("UICorner")
driftCorner.CornerRadius = UDim.new(0, 7)
driftCorner.Parent = driftButton

local speedLabel = Instance.new("TextLabel")
speedLabel.BackgroundTransparency = 1
speedLabel.Position = UDim2.fromOffset(14, 124)
speedLabel.Size = UDim2.new(1, -28, 0, 18)
speedLabel.Font = Enum.Font.GothamBold
speedLabel.Text = "Speed: 0 km/h"
speedLabel.TextSize = 12
speedLabel.TextColor3 = Color3.fromRGB(200, 206, 216)
speedLabel.TextXAlignment = Enum.TextXAlignment.Left
speedLabel.Parent = panel

local hint = Instance.new("TextLabel")
hint.BackgroundTransparency = 1
hint.Position = UDim2.fromOffset(14, 148)
hint.Size = UDim2.new(1, -28, 0, 44)
hint.Font = Enum.Font.Gotham
hint.Text = "Pick a preset, then drive. " .. TOGGLE_KEY.Name .. " = boost, " .. DRIFT_KEY.Name .. " = anti-drift.\nNo engine/gear changes - stock handling."
hint.TextSize = 10
hint.TextColor3 = Color3.fromRGB(110, 116, 128)
hint.TextWrapped = true
hint.TextXAlignment = Enum.TextXAlignment.Left
hint.TextYAlignment = Enum.TextYAlignment.Top
hint.Parent = panel

-- Dragging
local dragging = false
local dragStart, startPos

panel.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		startPos = panel.Position
	end
end)

table.insert(state.conns, UserInputService.InputChanged:Connect(function(input)
	if not dragging then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		local delta = input.Position - dragStart
		panel.Position = UDim2.new(
			startPos.X.Scale, startPos.X.Offset + delta.X,
			startPos.Y.Scale, startPos.Y.Offset + delta.Y
		)
	end
end))

table.insert(state.conns, UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end))

-- -------------------------------------------------------------- behaviour ---

local function paint()
	toggleButton.Text = state.enabled and "ON" or "OFF"
	toggleButton.BackgroundColor3 = state.enabled and Color3.fromRGB(46, 170, 96) or Color3.fromRGB(70, 72, 82)

	for key, b in pairs(presetButtons) do
		if state.preset == key then
			b.BackgroundColor3 = PRESETS[key].color
			b.TextColor3 = Color3.fromRGB(255, 255, 255)
		else
			b.BackgroundColor3 = Color3.fromRGB(40, 43, 50)
			b.TextColor3 = Color3.fromRGB(215, 220, 230)
		end
	end

	driftButton.BackgroundColor3 = state.antiDrift and Color3.fromRGB(56, 120, 190) or Color3.fromRGB(40, 43, 50)
	driftButton.TextColor3 = state.antiDrift and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(150, 156, 168)
	driftButton.Text = state.antiDrift and "ANTI-DRIFT: ON" or "ANTI-DRIFT: OFF"
end

local function ensureTarget()
	local now = os.clock()
	if now < state.retargetAt then return end
	state.retargetAt = now + 0.4

	local car = resolveCar()
	if car == state.car then
		if car then
			status.Text = "Driving: " .. car.Name
		else
			status.Text = "Sit in a car to boost"
		end
		return
	end

	state.car = car
	detachForce()
	if car then
		attachForce(car)
		status.Text = "Driving: " .. car.Name
	else
		status.Text = "Sit in a car to boost"
		state.speed = 0
	end
end

local function zeroForces()
	if state.force then
		state.force.Force = Vector3.zero
	end
	if state.torque then
		state.torque.Torque = Vector3.zero
	end
end

local function apply()
	local car = state.car
	if not car or not car.Parent then
		zeroForces()
		return
	end

	if not state.force or not state.force.Parent then
		if not attachForce(car) then return end
	end

	local part = chassisPart(car)
	if not part then return end

	local velocity = part.AssemblyLinearVelocity
	local horizontal = Vector3.new(velocity.X, 0, velocity.Z)
	state.speed = horizontal.Magnitude

	local cframe = part.CFrame
	local look = cframe.LookVector
	local forward = Vector3.new(look.X, 0, look.Z)
	if forward.Magnitude < 0.01 then
		zeroForces()
		return
	end
	forward = forward.Unit

	local right = cframe.RightVector
	local rightFlat = Vector3.new(right.X, 0, right.Z)
	if rightFlat.Magnitude > 0.01 then
		rightFlat = rightFlat.Unit
	else
		rightFlat = Vector3.zero
	end

	local mass = part.AssemblyMass
	local gravity = workspace.Gravity
	local totalForce = Vector3.zero

	local values = car:FindFirstChild("Values")
	local throttleValue = values and values:FindFirstChild("Throttle")
	local gearValue = values and values:FindFirstChild("gear")
	local gasValue = values and values:FindFirstChild("gas")

	local throttle = throttleValue and tonumber(throttleValue.Value) or 0
	if throttle < 0.05 and gasValue and gasValue.Value == true then
		throttle = 1
	end
	local gear = gearValue and tonumber(gearValue.Value) or 1

	-- boost force (only while you press throttle, in gear, under the cap)
	if state.enabled and throttle >= 0.05 and gear >= 1 and state.speed < PRESETS[state.preset].cap then
		local traction = 1
		if state.speed > 2 and rightFlat.Magnitude > 0.5 then
			local lateralSpeed = horizontal:Dot(rightFlat)
			local slip = math.abs(lateralSpeed) / state.speed
			if slip > DRIFT_SLIP_START then
				traction = math.clamp(1 - (slip - DRIFT_SLIP_START) * 1.8, 0.15, 1)
			end
		end
		local scale = math.clamp(throttle, 0, 1) * traction
		totalForce = totalForce + forward * (mass * PRESETS[state.preset].accel * scale)
	end

	-- anti-drift: cancel sideways velocity so the car tracks straight
	if state.antiDrift and state.speed > DRIFT_SPEED_MIN and rightFlat.Magnitude > 0.5 then
		local lateralSpeed = horizontal:Dot(rightFlat)
		local maxLat = gravity * DRIFT_MAX_G
		local latAccel = math.clamp(-lateralSpeed * DRIFT_GRIP, -maxLat, maxLat)
		totalForce = totalForce + rightFlat * (latAccel * mass)
	end

	state.force.Force = totalForce

	-- anti-drift: damp yaw so the rear stops stepping out
	if state.torque then
		if state.antiDrift and state.speed > DRIFT_SPEED_MIN then
			local ang = part.AssemblyAngularVelocity
			local inertiaY = mass * 25
			local torqueY = -ang.Y * inertiaY / DRIFT_TAU
			local maxTorque = inertiaY * 8
			state.torque.Torque = Vector3.new(0, math.clamp(torqueY, -maxTorque, maxTorque), 0)
		else
			state.torque.Torque = Vector3.zero
		end
	end
end

local function setPreset(key)
	if not PRESETS[key] then return end
	state.preset = key
	state.enabled = true
	paint()
end

local function setEnabled(on)
	state.enabled = on
	if not on then
		if state.force then state.force.Force = Vector3.zero end
	end
	paint()
end

local function setAntiDrift(on)
	state.antiDrift = on and true or false
	if not state.antiDrift then
		if state.force then state.force.Force = Vector3.zero end
		if state.torque then state.torque.Torque = Vector3.zero end
	end
	paint()
end

local function toggle()
	setEnabled(not state.enabled)
end

for key, b in pairs(presetButtons) do
	b.MouseButton1Click:Connect(function()
		setPreset(key)
	end)
end

toggleButton.MouseButton1Click:Connect(toggle)

driftButton.MouseButton1Click:Connect(function()
	setAntiDrift(not state.antiDrift)
end)

table.insert(state.conns, UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == TOGGLE_KEY then
		toggle()
	elseif input.KeyCode == DRIFT_KEY then
		setAntiDrift(not state.antiDrift)
	end
end))

table.insert(state.conns, RunService.Heartbeat:Connect(function()
	pcall(ensureTarget)
	pcall(apply)
	speedLabel.Text = "Speed: " .. tostring(math.floor(state.speed * 1.008 + 0.5)) .. " km/h"
end))

env.__CarBoost = {
	toggle = toggle,
	setEnabled = setEnabled,
	setPreset = setPreset,
	setAntiDrift = setAntiDrift,
	isEnabled = function() return state.enabled end,
	isAntiDrift = function() return state.antiDrift end,
	getPreset = function() return state.preset end,
	getTarget = function() return state.car and state.car.Name or nil end,
	getSpeed = function() return state.speed end,
	destroy = function()
		setEnabled(false)
		setAntiDrift(false)
		detachForce()
		for _, c in ipairs(state.conns) do
			c:Disconnect()
		end
		table.clear(state.conns)
		gui:Destroy()
	end,
}

paint()
print("[CarBoost] Loaded. Pick SLOW / MEDIUM / FAST, " .. TOGGLE_KEY.Name .. " = boost, " .. DRIFT_KEY.Name .. " = anti-drift.")
