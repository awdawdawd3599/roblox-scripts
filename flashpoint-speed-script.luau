-- FLASHPOINT speed. B or the SPEED button toggles it; the bar only shows while it is on.
-- Drag the bar to set your run speed. x2 and /2 change how far the bar goes.
local env = getgenv()
if env.FlashpointSpeed then
	env.FlashpointSpeed.stop()
end

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local TOGGLE_KEY = Enum.KeyCode.B
local MIN_SPEED = 50
local MIN_LIMIT, MAX_LIMIT = 500, 1000000

local player = Players.LocalPlayer
local running = true
local enabled = false
local limit = 1000
local speed = 400
local dragging = false
local connections = {}

local state, originalRecalculate

local function release()
	if state then
		state.RecalculateMaxSpeed = originalRecalculate
		originalRecalculate()
		state = nil
	end
end

local function findState()
	for _, object in getgc(true) do
		if type(object) == "table"
			and type(rawget(object, "RecalculateMaxSpeed")) == "function"
			and rawget(object, "TargetSpeed")
			and rawget(object, "Character") == player.Character
		then
			return object
		end
	end
	return nil
end

local function applySpeed()
	if not state then
		return
	end
	state.RecalculateMaxSpeed()
	state.TargetSpeed = speed
end

-- The game resets its limits twice a second through this function, so raise them right after it.
local function attach()
	release()
	local found = findState()
	if not found then
		return false
	end
	state = found
	originalRecalculate = found.RecalculateMaxSpeed
	found.RecalculateMaxSpeed = function()
		originalRecalculate()
		found.MaxMoveSpeed = math.max(found.MaxMoveSpeed, speed)
		found.MaxSpeed = math.max(found.MaxSpeed, speed)
	end
	applySpeed()
	return true
end

local gui = Instance.new("ScreenGui")
gui.Name = "FlashpointSpeed"
gui.ResetOnSpawn = false
gui.DisplayOrder = -1

local panel = Instance.new("Frame")
panel.AnchorPoint = Vector2.new(0, 1)
panel.Position = UDim2.new(0.17, 0, 1, -24)
panel.Size = UDim2.fromOffset(260, 66)
panel.BackgroundTransparency = 1
panel.Parent = gui

local function round(object, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = object
end

local function makeButton(name, text, x, width)
	local button = Instance.new("TextButton")
	button.Name = name
	button.Position = UDim2.fromOffset(x, 0)
	button.Size = UDim2.fromOffset(width, 30)
	button.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
	button.BackgroundTransparency = 0.2
	button.BorderSizePixel = 0
	button.Selectable = false
	button.Font = Enum.Font.GothamBold
	button.TextSize = 13
	button.TextColor3 = Color3.fromRGB(240, 240, 245)
	button.Text = text
	round(button, 6)
	button.Parent = panel
	return button
end

local toggleButton = makeButton("Toggle", "", 0, 152)
local lowerLimit = makeButton("LowerLimit", "/2", 158, 48)
local raiseLimit = makeButton("RaiseLimit", "x2", 212, 48)

local bar = Instance.new("TextButton")
bar.Name = "Bar"
bar.Position = UDim2.fromOffset(0, 38)
bar.Size = UDim2.fromOffset(260, 28)
bar.BackgroundColor3 = Color3.fromRGB(20, 22, 30)
bar.BackgroundTransparency = 0.2
bar.BorderSizePixel = 0
bar.AutoButtonColor = false
bar.Selectable = false
bar.Text = ""
round(bar, 6)
bar.Parent = panel

local fill = Instance.new("Frame")
fill.BackgroundColor3 = Color3.fromRGB(255, 180, 40)
fill.BackgroundTransparency = 0.15
fill.BorderSizePixel = 0
round(fill, 6)
fill.Parent = bar

local barLabel = Instance.new("TextLabel")
barLabel.Name = "Label"
barLabel.Size = UDim2.fromScale(1, 1)
barLabel.BackgroundTransparency = 1
barLabel.Font = Enum.Font.GothamBold
barLabel.TextSize = 13
barLabel.TextColor3 = Color3.new(1, 1, 1)
barLabel.TextStrokeTransparency = 0.4
barLabel.ZIndex = 2
barLabel.Parent = bar

local function refresh()
	toggleButton.Text = (enabled and "SPEED ON" or "SPEED OFF") .. "  [" .. TOGGLE_KEY.Name .. "]"
	toggleButton.BackgroundColor3 = enabled and Color3.fromRGB(190, 120, 15) or Color3.fromRGB(20, 22, 30)
	bar.Visible = enabled
	lowerLimit.Visible = enabled
	raiseLimit.Visible = enabled
	fill.Size = UDim2.fromScale(math.clamp(speed / limit, 0, 1), 1)
	barLabel.Text = string.format("%d / %d", speed, limit)
end

local function setSpeed(value)
	speed = math.round(math.clamp(value, MIN_SPEED, limit))
	if enabled then
		applySpeed()
	end
	refresh()
end

local function setLimit(value)
	limit = math.clamp(value, MIN_LIMIT, MAX_LIMIT)
	setSpeed(speed)
end

local function setEnabled(on)
	if on and not attach() then
		warn("[Speed] Could not find the game's speed controller. Wait until you have spawned and try again.")
		on = false
	end
	enabled = on
	if not on then
		dragging = false
		release()
	end
	refresh()
end

local function dragTo(x)
	setSpeed((x - bar.AbsolutePosition.X) / bar.AbsoluteSize.X * limit)
end

local function isPress(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

local function connect(signal, callback)
	table.insert(connections, signal:Connect(callback))
end

connect(toggleButton.Activated, function()
	setEnabled(not enabled)
end)
connect(lowerLimit.Activated, function()
	setLimit(limit / 2)
end)
connect(raiseLimit.Activated, function()
	setLimit(limit * 2)
end)
connect(bar.InputBegan, function(input)
	if isPress(input) then
		dragging = true
		dragTo(input.Position.X)
	end
end)
connect(UserInputService.InputChanged, function(input)
	if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		dragTo(input.Position.X)
	end
end)
connect(UserInputService.InputEnded, function(input)
	if isPress(input) then
		dragging = false
	end
end)
connect(UserInputService.InputBegan, function(input, processed)
	if not processed and input.KeyCode == TOGGLE_KEY then
		setEnabled(not enabled)
	end
end)
connect(player.CharacterAdded, function(character)
	if not enabled then
		return
	end
	-- The old character's controller is gone; wait for the new one to be built.
	state = nil
	for _ = 1, 20 do
		task.wait(0.5)
		if not running or not enabled or player.Character ~= character or attach() then
			return
		end
	end
	setEnabled(false)
end)

env.FlashpointSpeed = {
	setSpeed = setSpeed,
	setLimit = setLimit,
	setEnabled = setEnabled,
	stop = function()
		running = false
		for _, connection in connections do
			connection:Disconnect()
		end
		setEnabled(false)
		gui:Destroy()
		env.FlashpointSpeed = nil
	end,
}

refresh()
gui.Parent = player:WaitForChild("PlayerGui")
