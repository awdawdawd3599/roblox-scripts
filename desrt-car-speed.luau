--[[
	Car Speed Changer (A-Chassis / Powertrain) - GUI toggle

	Click the ON/OFF button or press P to toggle.
	Type a number in "Acceleration" and "Top speed" (multipliers).

	How it works (all client-side, only affects your car):
	  * Acceleration xN  -> raises the engine's rated hp and feeds N x hp
	    into the powertrain every frame, so wheel torque scales by N.
	  * Top speed xN     -> divides the tune's FinalDrive by N (taller
	    gearing), so the car reaches N x its normal top speed.
	Original values are restored when you toggle OFF or leave the car.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TOGGLE_KEY = Enum.KeyCode.P
local DEFAULT_ACCEL = "2.0"
local DEFAULT_SPEED = "1.5"
local MAX_MULT = 10

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

if env.__CarTune and env.__CarTune.destroy then
	env.__CarTune.destroy()
end

local state = {
	enabled = false,
	base = nil,
	accel = 2.0,
	speed = 1.5,
	conns = {},
	retargetAt = 0,
}

-- ---------------------------------------------------------------- helpers ---

local function getEngine(car)
	local details = car:FindFirstChild("details")
	local engineRef = details and details:FindFirstChild("engine")
	local detail = engineRef and engineRef:FindFirstChild("detail")
	local engine = detail and detail:IsA("ValueBase") and detail.Value
	if engine and engine:IsA("Model") and engine:FindFirstChild("hp") then
		return engine
	end
	for _, d in ipairs(car:GetDescendants()) do
		if d:IsA("Model") and d:FindFirstChild("hp") then
			return d
		end
	end
	return nil
end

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

-- ---------------------------------------------------------- GUI / state ---

local gui = Instance.new("ScreenGui")
gui.Name = "CarTuneGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 9999
gui.Parent = player:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(238, 168)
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
title.Size = UDim2.new(1, -28, 0, 18)
title.Font = Enum.Font.GothamBold
title.Text = "CAR SPEED"
title.TextSize = 13
title.TextColor3 = Color3.fromRGB(235, 238, 245)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = panel

local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(14, 30)
status.Size = UDim2.new(1, -28, 0, 16)
status.Font = Enum.Font.Gotham
status.Text = "Sit in a car to tune it"
status.TextSize = 11
status.TextColor3 = Color3.fromRGB(150, 156, 168)
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextTruncate = Enum.TextTruncate.AtEnd
status.Parent = panel

local button = Instance.new("TextButton")
button.Name = "Toggle"
button.Position = UDim2.new(1, -78, 0, 10)
button.Size = UDim2.fromOffset(64, 32)
button.BackgroundColor3 = Color3.fromRGB(70, 72, 82)
button.BorderSizePixel = 0
button.Font = Enum.Font.GothamBold
button.Text = "OFF"
button.TextSize = 13
button.TextColor3 = Color3.fromRGB(240, 242, 248)
button.Parent = panel

local buttonCorner = Instance.new("UICorner")
buttonCorner.CornerRadius = UDim.new(0, 8)
buttonCorner.Parent = button

local function makeRow(y, labelText, defaultValue)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(14, y)
	label.Size = UDim2.new(1, -120, 0, 22)
	label.Font = Enum.Font.Gotham
	label.Text = labelText
	label.TextSize = 12
	label.TextColor3 = Color3.fromRGB(205, 210, 220)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = panel

	local box = Instance.new("TextBox")
	box.Position = UDim2.new(1, -104, 0, y)
	box.Size = UDim2.fromOffset(62, 24)
	box.BackgroundColor3 = Color3.fromRGB(32, 35, 41)
	box.BorderSizePixel = 0
	box.Font = Enum.Font.GothamBold
	box.Text = defaultValue
	box.PlaceholderText = defaultValue
	box.TextSize = 12
	box.TextColor3 = Color3.fromRGB(240, 242, 248)
	box.ClearTextOnFocus = false
	box.Parent = panel

	local boxCorner = Instance.new("UICorner")
	boxCorner.CornerRadius = UDim.new(0, 6)
	boxCorner.Parent = box

	local suffix = Instance.new("TextLabel")
	suffix.BackgroundTransparency = 1
	suffix.Position = UDim2.new(1, -38, 0, y)
	suffix.Size = UDim2.fromOffset(24, 24)
	suffix.Font = Enum.Font.GothamBold
	suffix.Text = "x"
	suffix.TextSize = 12
	suffix.TextColor3 = Color3.fromRGB(120, 126, 138)
	suffix.Parent = panel

	return box
end

local accelBox = makeRow(56, "Acceleration", DEFAULT_ACCEL)
local speedBox = makeRow(86, "Top speed", DEFAULT_SPEED)

local hint = Instance.new("TextLabel")
hint.BackgroundTransparency = 1
hint.Position = UDim2.fromOffset(14, 120)
hint.Size = UDim2.new(1, -28, 0, 34)
hint.Font = Enum.Font.Gotham
hint.Text = "Toggle: click or " .. TOGGLE_KEY.Name .. "  |  enter a number, then click away"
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

-- ------------------------------------------------------------- behaviour ---

local function parseMultiplier(box)
	local n = tonumber(box.Text)
	if not n or n ~= n then return nil end
	return math.clamp(n, 0.1, MAX_MULT)
end

local function readInputs()
	state.accel = parseMultiplier(accelBox) or state.accel
	state.speed = parseMultiplier(speedBox) or state.speed
	accelBox.Text = tostring(state.accel)
	speedBox.Text = tostring(state.speed)
end

accelBox.FocusLost:Connect(readInputs)
speedBox.FocusLost:Connect(readInputs)

local function restoreBase()
	local base = state.base
	if not base then return end
	pcall(function()
		base.hpChild.Value = base.hp
		base.valuesHp.Value = base.valuesHpValue
		base.tune.FinalDrive = base.finalDrive
	end)
	state.base = nil
end

local function snapshot(car, driving)
	local engine = getEngine(car)
	local values = car:FindFirstChild("Values")
	local hpChild = engine and engine:FindFirstChild("hp")
	local valuesHp = values and values:FindFirstChild("hp")
	local tuneInst = car:FindFirstChild("A-Chassis Tune")
	local tune

	if tuneInst then
		local ok, result = pcall(require, tuneInst)
		if ok and type(result) == "table" then
			tune = result
		end
	end

	if not (engine and hpChild and valuesHp and tune and type(tune.FinalDrive) == "number") then
		status.Text = (car.Name) .. " - no engine/tune found"
		return false
	end

	state.base = {
		car = car,
		driving = driving,
		engine = engine,
		hpChild = hpChild,
		valuesHp = valuesHp,
		tune = tune,
		hp = hpChild.Value,
		valuesHpValue = valuesHp.Value,
		finalDrive = tune.FinalDrive,
	}

	status.Text = (driving and "Driving: " or "Nearby: ") .. car.Name
	return true
end

local function ensureTarget()
	local now = os.clock()
	if now < state.retargetAt then return end
	state.retargetAt = now + 0.5

	local car, driving = resolveCar()
	if not car then
		restoreBase()
		status.Text = "Sit in a car to tune it"
		return
	end

	if state.base and state.base.car == car then
		state.base.driving = driving
		status.Text = (driving and "Driving: " or "Nearby: ") .. car.Name
		return
	end

	restoreBase()
	snapshot(car, driving)
end

local function apply()
	local base = state.base
	if not base then return end
	pcall(function()
		local boosted = base.hp * state.accel
		base.hpChild.Value = boosted
		base.valuesHp.Value = boosted
		base.tune.FinalDrive = base.finalDrive / state.speed
	end)
end

local function paint()
	button.Text = state.enabled and "ON" or "OFF"
	button.BackgroundColor3 = state.enabled and Color3.fromRGB(46, 170, 96) or Color3.fromRGB(70, 72, 82)
end

local function setEnabled(on)
	state.enabled = on
	if on then
		readInputs()
		state.retargetAt = 0
		pcall(ensureTarget)
		apply()
		print("[CarSpeed] ON")
	else
		restoreBase()
		print("[CarSpeed] OFF")
	end
	paint()
end

local function toggle()
	setEnabled(not state.enabled)
end

button.MouseButton1Click:Connect(function()
	readInputs()
	toggle()
end)

table.insert(state.conns, UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == TOGGLE_KEY then
		readInputs()
		toggle()
	end
end))

table.insert(state.conns, RunService.Heartbeat:Connect(function()
	pcall(ensureTarget)
	if state.enabled then
		apply()
	end
end))

env.__CarTune = {
	toggle = toggle,
	setEnabled = setEnabled,
	isEnabled = function() return state.enabled end,
	getTarget = function() return state.base and state.base.car.Name or nil end,
	setMultipliers = function(accel, speed)
		if type(accel) == "number" then
			state.accel = math.clamp(accel, 0.1, MAX_MULT)
			accelBox.Text = tostring(state.accel)
		end
		if type(speed) == "number" then
			state.speed = math.clamp(speed, 0.1, MAX_MULT)
			speedBox.Text = tostring(state.speed)
		end
		apply()
	end,
	destroy = function()
		setEnabled(false)
		for _, c in ipairs(state.conns) do
			c:Disconnect()
		end
		table.clear(state.conns)
		gui:Destroy()
	end,
}

paint()
print("[CarSpeed] Loaded. Click the panel button or press " .. TOGGLE_KEY.Name .. ".")
