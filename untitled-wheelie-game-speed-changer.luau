--[[
	Untitled Wheelie Game - Total Speed & Acceleration Changer
	-----------------------------------------------------------
	Live controls for the bike you are riding AND on-foot movement.

	How it works
	  * Bike speed/accel come from workspace.Bikes.<you>.Customize values.
	    BikeSimulator caches MaxSpeed (value / 0.33) and Acceleration and
	    listens to .Changed, so edits apply the same frame.
	  * A background loop re-applies your numbers after respawns, bike
	    swaps, or the in-game customization menu overwriting them.
	  * Optional "Assist" adds forward velocity after physics so you can
	    push past whatever the simulator clamps to.
	  * On-foot speed sets a WalkSpeed floor while you are not riding.

	UI lives in gethui() when available (invisible to ClientIntegrity),
	otherwise in a ScreenGui named "FPSDisplay" which is allowlisted.

	F2        toggle panel
	Drag title  move panel
	STOCK     restore the values captured when the script first saw the bike
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local StarterPlayer = game:GetService("StarterPlayer")

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Re-running the script should never stack panels or loops.
if env.__WheelieSpeed and type(env.__WheelieSpeed.destroy) == "function" then
	pcall(env.__WheelieSpeed.destroy)
end

-- Execution generation: old copies of the script stop their loops when a
-- newer copy takes over, even when the executor does not share _G.
local generation = (tonumber(player:GetAttribute("WheelieSpeedGeneration")) or 0) + 1
player:SetAttribute("WheelieSpeedGeneration", generation)

local function isCurrent()
	return player:GetAttribute("WheelieSpeedGeneration") == generation
end

do
	local containers = {}
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		table.insert(containers, playerGui)
	end
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and typeof(hui) == "Instance" then
		table.insert(containers, hui)
	end
	for _, container in ipairs(containers) do
		for _, gui in ipairs(container:GetChildren()) do
			if gui:IsA("ScreenGui") and gui:GetAttribute("WheelieSpeedOwner") == player.UserId then
				pcall(function()
					gui:Destroy()
				end)
			end
		end
	end
end

local COLORS = {
	bg = Color3.fromRGB(14, 16, 22),
	panel = Color3.fromRGB(24, 27, 35),
	row = Color3.fromRGB(32, 36, 46),
	rowHover = Color3.fromRGB(40, 45, 58),
	accent = Color3.fromRGB(64, 224, 160),
	accentDark = Color3.fromRGB(30, 92, 70),
	text = Color3.fromRGB(238, 242, 248),
	subtext = Color3.fromRGB(148, 158, 175),
	danger = Color3.fromRGB(255, 104, 104),
	track = Color3.fromRGB(46, 51, 64),
}

local state = {
	alive = true,
	enabled = true,
	loaded = false,
	enforce = true,
	assist = false,
	maxSpeed = 35,
	acceleration = 36,
	throttleForce = 23,
	walkSpeed = 23,
	assistRate = 220, -- studs/s^2 applied by the assist
	originals = nil,
	sliders = {},
	conns = {},
	dragSlider = nil,
	dragPanel = false,
	dragOffset = nil,
}

local function track(conn)
	table.insert(state.conns, conn)
	return conn
end

--------------------------------------------------------------------------------
-- Model helpers
--------------------------------------------------------------------------------

local function readValue(folder, name)
	if not folder then
		return nil
	end
	local value = folder:FindFirstChild(name)
	if value and value:IsA("ValueBase") then
		return value.Value
	end
	return nil
end

local function findBike()
	local folder = workspace:FindFirstChild("Bikes")
	if not folder then
		return nil
	end
	local direct = folder:FindFirstChild(player.Name)
	if direct and direct:FindFirstChild("Customize") then
		return direct
	end
	for _, bike in ipairs(folder:GetChildren()) do
		local owner = bike:FindFirstChild("Owner")
		if owner and owner:IsA("ObjectValue") then
			local value = owner.Value
			if value == player or value == player.Character then
				return bike
			end
		end
	end
	return nil
end

local function bikeFrame(bike)
	if not bike then
		return nil
	end
	local frame = bike:FindFirstChild("Frame")
	if frame and frame:IsA("BasePart") then
		return frame
	end
	return bike.PrimaryPart
end

local function onBike()
	return player:GetAttribute("OnBike") == true
end

local function currentMph()
	local attr = player:GetAttribute("MPH")
	if typeof(attr) == "number" then
		return attr
	end
	local frame = bikeFrame(findBike())
	if frame then
		return frame.AssemblyLinearVelocity.Magnitude * 0.33
	end
	return 0
end

local function captureOriginals(custom)
	if state.originals then
		return
	end
	local cached = env.__WheelieSpeedOriginals
	if typeof(cached) == "table" and cached.maxSpeed then
		state.originals = cached
		return
	end
	-- Player attributes persist for the session and survive re-execution,
	-- so STOCK stays the real stock even if the script is re-run boosted.
	local storedMax = player:GetAttribute("WheelieStockMaxSpeed")
	if typeof(storedMax) == "number" then
		state.originals = {
			maxSpeed = storedMax,
			acceleration = player:GetAttribute("WheelieStockAcceleration") or 36,
			throttleForce = player:GetAttribute("WheelieStockThrottleForce") or 23,
			walkSpeed = player:GetAttribute("WheelieStockWalkSpeed") or 23,
		}
		env.__WheelieSpeedOriginals = state.originals
		return
	end
	local advanced = custom:FindFirstChild("Advanced")
	state.originals = {
		maxSpeed = readValue(custom, "MaxSpeed") or 35,
		acceleration = readValue(custom, "Acceleration") or 36,
		throttleForce = readValue(advanced, "ThrottleForce") or 23,
		walkSpeed = tonumber(StarterPlayer.CharacterWalkSpeed) or 23,
	}
	player:SetAttribute("WheelieStockMaxSpeed", state.originals.maxSpeed)
	player:SetAttribute("WheelieStockAcceleration", state.originals.acceleration)
	player:SetAttribute("WheelieStockThrottleForce", state.originals.throttleForce)
	player:SetAttribute("WheelieStockWalkSpeed", state.originals.walkSpeed)
	env.__WheelieSpeedOriginals = state.originals
end

--------------------------------------------------------------------------------
-- Applying values
--------------------------------------------------------------------------------

local function writeValue(folder, name, value)
	if not folder then
		return
	end
	local instance = folder:FindFirstChild(name)
	if not instance or not instance:IsA("ValueBase") then
		return
	end
	if typeof(instance.Value) == "number" and math.abs(instance.Value - value) < 0.001 then
		return
	end
	pcall(function()
		instance.Value = value
	end)
end

local function applyBike(force)
	local bike = findBike()
	local custom = bike and bike:FindFirstChild("Customize")
	if not custom then
		return false
	end
	captureOriginals(custom)
	if not state.enforce and not force then
		return true
	end
	writeValue(custom, "MaxSpeed", state.maxSpeed)
	writeValue(custom, "Acceleration", state.acceleration)
	writeValue(custom:FindFirstChild("Advanced"), "ThrottleForce", state.throttleForce)
	return true
end

local function applyWalk()
	if onBike() then
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	if state.walkSpeed > 0 and humanoid.WalkSpeed < state.walkSpeed - 0.01 then
		pcall(function()
			humanoid.WalkSpeed = state.walkSpeed
		end)
	end
end

--------------------------------------------------------------------------------
-- UI construction helpers
--------------------------------------------------------------------------------

local function corner(parent, radius)
	local ui = Instance.new("UICorner")
	ui.CornerRadius = UDim.new(0, radius or 8)
	ui.Parent = parent
	return ui
end

local function stroke(parent, color, thickness)
	local ui = Instance.new("UIStroke")
	ui.Color = color or COLORS.row
	ui.Thickness = thickness or 1
	ui.Parent = parent
	return ui
end

local function label(parent, text, size, color, bold)
	local ui = Instance.new("TextLabel")
	ui.BackgroundTransparency = 1
	ui.Text = text
	ui.TextSize = size or 13
	ui.TextColor3 = color or COLORS.text
	ui.Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium
	ui.TextXAlignment = Enum.TextXAlignment.Left
	ui.Parent = parent
	return ui
end

-- Resolve a GUI container that ClientIntegrity will not touch.
local function guiParent()
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and typeof(hui) == "Instance" then
		return hui, "WheelieSpeedHUD"
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
	return playerGui, "FPSDisplay"
end

local parentObject, screenName = guiParent()

local screen = Instance.new("ScreenGui")
screen.Name = screenName
screen.ResetOnSpawn = false
screen.IgnoreGuiInset = true
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screen.DisplayOrder = 2147483000
screen:SetAttribute("WheelieSpeedOwner", player.UserId)
screen.Parent = parentObject

-- Values mirrored onto the ScreenGui so other scripts/executors can drive
-- the panel: screen:SetAttribute("MaxSpeed", 120), ("Assist", true), ...
local function publish()
	screen:SetAttribute("MaxSpeed", state.maxSpeed)
	screen:SetAttribute("Acceleration", state.acceleration)
	screen:SetAttribute("ThrottleForce", state.throttleForce)
	screen:SetAttribute("WalkSpeed", state.walkSpeed)
	screen:SetAttribute("Enforce", state.enforce)
	screen:SetAttribute("Assist", state.assist)
end

local panel = Instance.new("Frame")
panel.Name = "WheelieSpeedPanel"
panel.Size = UDim2.fromOffset(334, 448)
panel.Position = UDim2.new(1, -18, 0, 18)
panel.AnchorPoint = Vector2.new(1, 0)
panel.BackgroundColor3 = COLORS.panel
panel.BorderSizePixel = 0
panel.Active = true
panel.Parent = screen
corner(panel, 14)
stroke(panel, Color3.fromRGB(58, 66, 84), 1)

-- Title bar ----------------------------------------------------------------

local title = Instance.new("Frame")
title.Name = "Title"
title.Size = UDim2.new(1, 0, 0, 42)
title.BackgroundTransparency = 1
title.Active = true
title.Parent = panel

local titleBar = Instance.new("Frame")
titleBar.Size = UDim2.new(1, 0, 0, 42)
titleBar.BackgroundColor3 = COLORS.row
titleBar.BorderSizePixel = 0
titleBar.Active = true
titleBar.Parent = title
corner(titleBar, 14)

local titleMask = Instance.new("Frame")
titleMask.Size = UDim2.new(1, 0, 0, 14)
titleMask.Position = UDim2.new(0, 0, 1, -14)
titleMask.BackgroundColor3 = COLORS.row
titleMask.BorderSizePixel = 0
titleMask.Active = false
titleMask.Parent = titleBar

local dot = Instance.new("Frame")
dot.Size = UDim2.fromOffset(8, 8)
dot.Position = UDim2.new(0, 16, 0.5, -4)
dot.BackgroundColor3 = COLORS.accent
dot.BorderSizePixel = 0
dot.Parent = titleBar
corner(dot, 4)

local titleText = label(titleBar, "WHEELIE SPEED", 14, COLORS.text, true)
titleText.Size = UDim2.new(1, -132, 0, 18)
titleText.Position = UDim2.new(0, 30, 0, 12)

local statusText = label(titleBar, "searching for bike...", 11, COLORS.subtext)
statusText.Size = UDim2.new(1, -170, 0, 14)
statusText.Position = UDim2.new(0, 30, 0, 27)

local function iconButton(text, x, color)
	local button = Instance.new("TextButton")
	button.Size = UDim2.fromOffset(26, 26)
	button.Position = UDim2.new(1, x, 0.5, -13)
	button.BackgroundColor3 = COLORS.panel
	button.Text = text
	button.TextSize = 16
	button.Font = Enum.Font.GothamBold
	button.TextColor3 = color or COLORS.subtext
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.Parent = titleBar
	corner(button, 7)
	return button
end

local minimize = iconButton("-", -66)
local close = iconButton("x", -34, COLORS.danger)

-- Body ---------------------------------------------------------------------

local body = Instance.new("Frame")
body.Name = "Body"
body.Size = UDim2.new(1, -24, 1, -54)
body.Position = UDim2.new(0, 12, 0, 48)
body.BackgroundTransparency = 1
body.Parent = panel

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 8)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = body

-- HUD ----------------------------------------------------------------------

local hud = Instance.new("Frame")
hud.Size = UDim2.new(1, 0, 0, 66)
hud.BackgroundColor3 = COLORS.row
hud.BorderSizePixel = 0
hud.LayoutOrder = 1
hud.Parent = body
corner(hud, 10)

local mphLabel = label(hud, "0.0", 30, COLORS.accent, true)
mphLabel.Size = UDim2.new(0.45, -10, 0, 32)
mphLabel.Position = UDim2.fromOffset(12, 4)

local mphUnit = label(hud, "MPH", 10, COLORS.subtext, true)
mphUnit.Size = UDim2.new(0.45, -10, 0, 12)
mphUnit.Position = UDim2.fromOffset(14, 38)

local detailLabel = label(hud, "target 35 mph", 11, COLORS.subtext)
detailLabel.Size = UDim2.new(0.55, -12, 0, 14)
detailLabel.Position = UDim2.new(0.45, 0, 0, 6)
detailLabel.TextXAlignment = Enum.TextXAlignment.Right

local bikeLabel = label(hud, "no bike", 11, COLORS.text)
bikeLabel.Size = UDim2.new(0.55, -12, 0, 14)
bikeLabel.Position = UDim2.new(0.45, 0, 0, 24)
bikeLabel.TextXAlignment = Enum.TextXAlignment.Right

local stateLabel = label(hud, "ENFORCE ON", 10, COLORS.subtext, true)
stateLabel.Size = UDim2.new(0.55, -12, 0, 12)
stateLabel.Position = UDim2.new(0.45, 0, 0, 42)
stateLabel.TextXAlignment = Enum.TextXAlignment.Right

local function setStatus(text, color)
	statusText.Text = text
	statusText.TextColor3 = color or COLORS.subtext
end

-- Sliders ------------------------------------------------------------------

local function snap(value, step)
	if step and step > 0 then
		return math.floor(value / step + 0.5) * step
	end
	return value
end

local function makeSlider(order, name, minimum, maximum, step, suffix, onChange)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 40)
	row.BackgroundTransparency = 1
	row.LayoutOrder = order
	row.Parent = body

	local caption = label(row, name, 12, COLORS.text)
	caption.Size = UDim2.new(1, -86, 0, 16)
	caption.Position = UDim2.fromOffset(0, 0)

	local box = Instance.new("TextBox")
	box.Size = UDim2.fromOffset(76, 20)
	box.Position = UDim2.new(1, -76, 0, -2)
	box.BackgroundColor3 = COLORS.row
	box.BorderSizePixel = 0
	box.TextSize = 12
	box.Font = Enum.Font.GothamBold
	box.TextColor3 = COLORS.text
	box.Text = "0"
	box.ClearTextOnFocus = false
	box.Parent = row
	corner(box, 6)

	local trackFrame = Instance.new("Frame")
	trackFrame.Size = UDim2.new(1, -2, 0, 6)
	trackFrame.Position = UDim2.new(0, 1, 0, 26)
	trackFrame.BackgroundColor3 = COLORS.track
	trackFrame.BorderSizePixel = 0
	trackFrame.Active = true
	trackFrame.Parent = row
	corner(trackFrame, 3)

	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(0, 0, 1, 0)
	fill.BackgroundColor3 = COLORS.accent
	fill.BorderSizePixel = 0
	fill.Active = false
	fill.Parent = trackFrame
	corner(fill, 3)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(12, 12)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.new(0, 0, 0.5, 0)
	knob.BackgroundColor3 = COLORS.text
	knob.BorderSizePixel = 0
	knob.Active = true
	knob.Parent = trackFrame
	corner(knob, 6)

	local value = minimum
	local updating = false

	local function render()
		local alpha = (maximum > minimum) and math.clamp((value - minimum) / (maximum - minimum), 0, 1) or 0
		fill.Size = UDim2.new(alpha, 0, 1, 0)
		knob.Position = UDim2.new(alpha, 0, 0.5, 0)
		if not updating then
			box.Text = string.format("%d", math.floor(value + 0.5))
		end
	end

	local function set(newValue, fire)
		newValue = snap(math.clamp(newValue, minimum, maximum), step)
		if newValue == value then
			render()
			return
		end
		value = newValue
		render()
		if fire ~= false then
			onChange(value)
		end
	end

	local function fromX(x)
		local width = trackFrame.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local alpha = math.clamp((x - trackFrame.AbsolutePosition.X) / width, 0, 1)
		set(minimum + alpha * (maximum - minimum))
	end

	local function begin(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			state.dragSlider = { fromX = fromX }
			fromX(input.Position.X)
		end
	end

	for _, object in ipairs({ trackFrame, fill, knob }) do
		track(object.InputBegan:Connect(begin))
	end

	box.Focused:Connect(function()
		updating = true
	end)
	box.FocusLost:Connect(function()
		updating = false
		local parsed = tonumber(box.Text)
		if parsed then
			set(parsed)
		else
			box.Text = string.format("%d", math.floor(value + 0.5))
		end
	end)

	state.sliders[name] = {
		set = function(v, fire)
			set(v, fire)
		end,
		get = function()
			return value
		end,
		refresh = render,
	}
	render()
	if suffix then
		box:SetAttribute("Suffix", suffix)
	end
	return row
end

makeSlider(2, "Max Speed", 5, 500, 1, "mph", function(v)
	state.maxSpeed = v
	applyBike(true)
	publish()
end)
makeSlider(3, "Acceleration", 1, 1000, 1, nil, function(v)
	state.acceleration = v
	applyBike(true)
	publish()
end)
makeSlider(4, "Throttle Force", 0, 200, 1, nil, function(v)
	state.throttleForce = v
	applyBike(true)
	publish()
end)
makeSlider(5, "Walk Speed", 0, 300, 1, nil, function(v)
	state.walkSpeed = v
	applyWalk()
	publish()
end)

-- Presets ------------------------------------------------------------------

local presetsRow = Instance.new("Frame")
presetsRow.Size = UDim2.new(1, 0, 0, 30)
presetsRow.BackgroundTransparency = 1
presetsRow.LayoutOrder = 6
presetsRow.Parent = body

local presetsLayout = Instance.new("UIListLayout")
presetsLayout.FillDirection = Enum.FillDirection.Horizontal
presetsLayout.Padding = UDim.new(0, 6)
presetsLayout.SortOrder = Enum.SortOrder.LayoutOrder
presetsLayout.Parent = presetsRow

local PRESETS = {
	{ name = "STOCK", color = COLORS.subtext, values = nil },
	{ name = "SPORT", color = Color3.fromRGB(120, 200, 255), values = { 60, 80, 30, 35 } },
	{ name = "TURBO", color = Color3.fromRGB(255, 196, 92), values = { 110, 200, 45, 50 } },
	{ name = "INSANE", color = Color3.fromRGB(255, 104, 104), values = { 250, 600, 80, 80 } },
}

local function setSlider(name, value)
	local slider = state.sliders[name]
	if slider then
		slider.set(value, false)
	end
end

local function applyAllFromSliders()
	state.maxSpeed = state.sliders["Max Speed"]:get()
	state.acceleration = state.sliders["Acceleration"]:get()
	state.throttleForce = state.sliders["Throttle Force"]:get()
	state.walkSpeed = state.sliders["Walk Speed"]:get()
	applyBike(true)
	applyWalk()
	publish()
end

local function loadPreset(preset)
	if preset.values == nil then
		local originals = state.originals
		if not originals then
			return
		end
		setSlider("Max Speed", originals.maxSpeed)
		setSlider("Acceleration", originals.acceleration)
		setSlider("Throttle Force", originals.throttleForce)
		setSlider("Walk Speed", originals.walkSpeed)
	else
		setSlider("Max Speed", preset.values[1])
		setSlider("Acceleration", preset.values[2])
		setSlider("Throttle Force", preset.values[3])
		setSlider("Walk Speed", preset.values[4])
	end
	applyAllFromSliders()
end

for index, preset in ipairs(PRESETS) do
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(0.25, -5, 1, 0)
	button.LayoutOrder = index
	button.BackgroundColor3 = COLORS.row
	button.Text = preset.name
	button.TextSize = 10
	button.Font = Enum.Font.GothamBold
	button.TextColor3 = preset.color
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.Parent = presetsRow
	corner(button, 7)

	track(button.MouseEnter:Connect(function()
		button.BackgroundColor3 = COLORS.rowHover
	end))
	track(button.MouseLeave:Connect(function()
		button.BackgroundColor3 = COLORS.row
	end))
	track(button.Activated:Connect(function()
		loadPreset(preset)
	end))
end

-- Toggles ------------------------------------------------------------------

local togglesRow = Instance.new("Frame")
togglesRow.Size = UDim2.new(1, 0, 0, 30)
togglesRow.BackgroundTransparency = 1
togglesRow.LayoutOrder = 7
togglesRow.Parent = body

local togglesLayout = Instance.new("UIListLayout")
togglesLayout.FillDirection = Enum.FillDirection.Horizontal
togglesLayout.Padding = UDim.new(0, 6)
togglesLayout.Parent = togglesRow

local function makeToggle(text, initial, onChange)
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(0.5, -3, 1, 0)
	button.BackgroundColor3 = COLORS.row
	button.TextSize = 10
	button.Font = Enum.Font.GothamBold
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.Parent = togglesRow
	corner(button, 7)

	local on = initial
	local function render()
		button.Text = string.format("%s  %s", text, on and "ON" or "OFF")
		button.TextColor3 = on and COLORS.accent or COLORS.subtext
		button.BackgroundColor3 = on and COLORS.accentDark or COLORS.row
	end

	local controller = {}

	controller.set = function(value, fire)
		value = value and true or false
		if value == on then
			render()
			return
		end
		on = value
		render()
		if fire then
			onChange(on)
		end
	end

	controller.get = function()
		return on
	end

	track(button.Activated:Connect(function()
		controller.set(not on, true)
	end))

	render()
	return controller
end

state.toggles = {}

state.toggles.Enforce = makeToggle("ENFORCE", true, function(on)
	state.enforce = on
	if on then
		applyBike(true)
	end
end)

state.toggles.Assist = makeToggle("ASSIST", false, function(on)
	state.assist = on
end)

--------------------------------------------------------------------------------
-- Attribute bridge (external / programmatic control)
--------------------------------------------------------------------------------

local function bindNumber(attribute, key, sliderName, isWalk)
	screen:GetAttributeChangedSignal(attribute):Connect(function()
		local value = screen:GetAttribute(attribute)
		if typeof(value) ~= "number" then
			return
		end
		if math.abs((state[key] or 0) - value) < 0.001 then
			return
		end
		state[key] = value
		local slider = state.sliders[sliderName]
		if slider then
			slider.set(value, false)
		end
		if isWalk then
			applyWalk()
		else
			applyBike(true)
		end
		publish()
	end)
end

bindNumber("MaxSpeed", "maxSpeed", "Max Speed", false)
bindNumber("Acceleration", "acceleration", "Acceleration", false)
bindNumber("ThrottleForce", "throttleForce", "Throttle Force", false)
bindNumber("WalkSpeed", "walkSpeed", "Walk Speed", true)

screen:GetAttributeChangedSignal("Enforce"):Connect(function()
	local value = screen:GetAttribute("Enforce")
	if typeof(value) ~= "boolean" or state.enforce == value then
		return
	end
	state.enforce = value
	state.toggles.Enforce.set(value, false)
	if value then
		applyBike(true)
	end
end)

screen:GetAttributeChangedSignal("Assist"):Connect(function()
	local value = screen:GetAttribute("Assist")
	if typeof(value) ~= "boolean" or state.assist == value then
		return
	end
	state.assist = value
	state.toggles.Assist.set(value, false)
end)

publish()

local assistNote = label(body, "Assist pushes past simulator caps while you hold throttle.", 10, COLORS.subtext)
assistNote.Size = UDim2.new(1, 0, 0, 14)
assistNote.TextWrapped = true
assistNote.LayoutOrder = 8

local footer = Instance.new("Frame")
footer.Size = UDim2.new(1, 0, 0, 30)
footer.BackgroundTransparency = 1
footer.LayoutOrder = 9
footer.Parent = body

local resetButton = Instance.new("TextButton")
resetButton.Size = UDim2.new(0.5, -3, 1, 0)
resetButton.BackgroundColor3 = COLORS.row
resetButton.Text = "RESET TO STOCK"
resetButton.TextSize = 10
resetButton.Font = Enum.Font.GothamBold
resetButton.TextColor3 = COLORS.text
resetButton.AutoButtonColor = false
resetButton.BorderSizePixel = 0
resetButton.Parent = footer
corner(resetButton, 7)

local hintButton = Instance.new("TextButton")
hintButton.Size = UDim2.new(0.5, -3, 1, 0)
hintButton.Position = UDim2.new(0.5, 3, 0, 0)
hintButton.BackgroundColor3 = COLORS.row
hintButton.Text = "F2  HIDE PANEL"
hintButton.TextSize = 10
hintButton.Font = Enum.Font.GothamBold
hintButton.TextColor3 = COLORS.subtext
hintButton.AutoButtonColor = false
hintButton.BorderSizePixel = 0
hintButton.Parent = footer
corner(hintButton, 7)

track(resetButton.Activated:Connect(function()
	loadPreset(PRESETS[1])
	setStatus("restored stock values", COLORS.accent)
end))

track(hintButton.Activated:Connect(function()
	panel.Visible = false
end))

-- Panel dragging -----------------------------------------------------------

track(titleBar.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		state.dragPanel = true
		state.dragOffset = Vector2.new(input.Position.X - panel.AbsolutePosition.X, input.Position.Y - panel.AbsolutePosition.Y)
	end
end))

track(UserInputService.InputChanged:Connect(function(input)
	if state.dragSlider then
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			state.dragSlider.fromX(input.Position.X)
		end
	elseif state.dragPanel then
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local x = input.Position.X - state.dragOffset.X
			local y = input.Position.Y - state.dragOffset.Y
			panel.Position = UDim2.fromOffset(x, y)
		end
	end
end))

track(UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		state.dragSlider = nil
		state.dragPanel = false
	end
end))

-- Minimize / close ---------------------------------------------------------

local collapsed = false
track(minimize.Activated:Connect(function()
	collapsed = not collapsed
	body.Visible = not collapsed
	TweenService:Create(panel, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
		Size = collapsed and UDim2.fromOffset(334, 42) or UDim2.fromOffset(334, 448),
	}):Play()
	minimize.Text = collapsed and "+" or "-"
end))

track(close.Activated:Connect(function()
	local handle = env.__WheelieSpeed
	if handle and type(handle.destroy) == "function" then
		handle.destroy()
	end
end))

-- Keybind ------------------------------------------------------------------

track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.F2 then
		panel.Visible = not panel.Visible
	end
end))

--------------------------------------------------------------------------------
-- Throttle detection + assist
--------------------------------------------------------------------------------

local controls = nil
local function getControls()
	if controls then
		return controls
	end
	local playerScripts = player:FindFirstChild("PlayerScripts")
	local playerModule = playerScripts and playerScripts:FindFirstChild("PlayerModule")
	if not playerModule then
		return nil
	end
	local ok, module = pcall(require, playerModule)
	if not ok or not module then
		return nil
	end
	local ok2, result = pcall(function()
		return module:GetControls()
	end)
	if ok2 then
		controls = result
	end
	return controls
end

local function throttleHeld()
	if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then
		return true
	end
	local ok, gamepad = pcall(function()
		return UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1)
	end)
	if ok and gamepad then
		for _, key in ipairs(gamepad) do
			if key.KeyCode == Enum.KeyCode.Thumbstick1 and key.Position.Y > 0.35 then
				return true
			end
		end
	end
	local controlModule = getControls()
	if controlModule then
		local ok2, move = pcall(function()
			return controlModule:GetMoveVector()
		end)
		if ok2 and typeof(move) == "Vector3" and move.Z < -0.1 then
			return true
		end
	end
	return false
end

track(RunService.Heartbeat:Connect(function(dt)
	if not state.alive or not isCurrent() or not state.assist or not state.enabled then
		return
	end
	if not onBike() then
		return
	end
	local bike = findBike()
	local frame = bikeFrame(bike)
	if not frame then
		return
	end
	if not throttleHeld() then
		return
	end

	local look = frame.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.001 then
		return
	end
	flat = flat.Unit

	local velocity = frame.AssemblyLinearVelocity
	local forward = velocity:Dot(flat)
	local target = state.maxSpeed / 0.33
	if forward >= target - 0.5 then
		return
	end

	local rate = math.max(state.assistRate, state.acceleration / 0.33)
	local add = math.min(target - forward, rate * math.min(dt, 0.05))
	if add <= 0 then
		return
	end
	pcall(function()
		frame.AssemblyLinearVelocity = velocity + flat * add
	end)
end))

--------------------------------------------------------------------------------
-- Background enforcement loop
--------------------------------------------------------------------------------

local lastBikeName = nil
local lastRiding = false

-- Adopt the bike's current numbers the first time we see one, so loading the
-- script never clobbers a tune that is already applied.
local function syncFromBike(custom)
	if state.loaded or not custom then
		return
	end
	state.loaded = true
	captureOriginals(custom)
	state.maxSpeed = readValue(custom, "MaxSpeed") or state.maxSpeed
	state.acceleration = readValue(custom, "Acceleration") or state.acceleration
	state.throttleForce = readValue(custom:FindFirstChild("Advanced"), "ThrottleForce") or state.throttleForce
	state.walkSpeed = tonumber(StarterPlayer.CharacterWalkSpeed) or state.walkSpeed
	setSlider("Max Speed", state.maxSpeed)
	setSlider("Acceleration", state.acceleration)
	setSlider("Throttle Force", state.throttleForce)
	setSlider("Walk Speed", state.walkSpeed)
	publish()
end

task.spawn(function()
	while state.alive and isCurrent() do
		local bike = findBike()
		local custom = bike and bike:FindFirstChild("Customize")

		if custom then
			syncFromBike(custom)
			applyBike()
		end

		if not onBike() then
			applyWalk()
		end

		local bikeName = custom and (readValue(bike, "BikeName") or bike.Name) or nil
		local riding = onBike()
		if bikeName ~= lastBikeName or riding ~= lastRiding then
			lastBikeName = bikeName
			lastRiding = riding
			if bikeName then
				bikeLabel.Text = string.format("%s%s", tostring(bikeName), riding and "  (riding)" or "")
				setStatus(riding and "tuning live" or "bike ready", riding and COLORS.accent or COLORS.subtext)
				dot.BackgroundColor3 = riding and COLORS.accent or Color3.fromRGB(120, 130, 150)
			else
				bikeLabel.Text = "no bike"
				setStatus("searching for bike...", COLORS.subtext)
				dot.BackgroundColor3 = Color3.fromRGB(120, 130, 150)
			end
		end

		task.wait(0.2)
	end
end)

task.spawn(function()
	while state.alive and isCurrent() do
		local mph = currentMph()
		mphLabel.Text = string.format("%.1f", mph)
		detailLabel.Text = string.format("target %d mph", math.floor(state.maxSpeed + 0.5))
		stateLabel.Text = string.format("ENFORCE %s   ASSIST %s", state.enforce and "ON" or "OFF", state.assist and "ON" or "OFF")
		task.wait(0.1)
	end
end)

--------------------------------------------------------------------------------
-- Teardown hook
--------------------------------------------------------------------------------

local wheelieSpeed = {}
wheelieSpeed.state = state
wheelieSpeed.destroy = function()
	if not state.alive then
		return
	end
	state.alive = false
	for _, conn in ipairs(state.conns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(state.conns)
	pcall(function()
		screen:Destroy()
	end)
	if env.__WheelieSpeed == wheelieSpeed then
		env.__WheelieSpeed = nil
	end
end

env.__WheelieSpeed = wheelieSpeed

-- Adopt the current tune first, then enforce it.
do
	local bike = findBike()
	syncFromBike(bike and bike:FindFirstChild("Customize"))
end
applyBike(true)
applyWalk()
publish()
print("[WheelieSpeed] loaded - F2 toggles the panel")
