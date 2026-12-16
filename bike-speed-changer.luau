--!nocheck
-- Bike Speed Changer
-- Adds a small draggable GUI with a number setter for your bike's MaxSpeed.
-- Target: Workspace.Bikes.<YourName>.Customize.MaxSpeed (the value BikeSimulator reads live).
--
-- Controls:
--   Type a number and press Apply (or Enter)
--   Reset restores the value that was there before you first applied a change
--   RightShift (or the SPD tab) shows/hides the panel

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local lp = Players.LocalPlayer
local playerGui = lp:WaitForChild("PlayerGui")

local MIN_SPEED = 1
local MAX_SPEED = 1000
local DEFAULT_SPEED = 35

local desired = nil -- speed we want to keep applied
local stock = nil -- original value, captured on first apply

local function findCustomize()
	local bikes = workspace:FindFirstChild("Bikes")
	local mine = bikes and bikes:FindFirstChild(lp.Name)
	local customize = mine and mine:FindFirstChild("Customize")
	if customize and customize:FindFirstChild("MaxSpeed") then
		return customize
	end
	return nil
end

local function currentSpeed()
	local customize = findCustomize()
	local maxSpeed = customize and customize:FindFirstChild("MaxSpeed")
	return maxSpeed and maxSpeed.Value or nil
end

local function applySpeed(value)
	local customize = findCustomize()
	if not customize then
		return false, "No bike spawned"
	end
	local maxSpeed = customize:FindFirstChild("MaxSpeed")
	if not maxSpeed then
		return false, "Bike has no MaxSpeed"
	end
	if stock == nil then
		stock = maxSpeed.Value
	end
	maxSpeed.Value = value
	return true, nil
end

-- Remove any previous copy so re-running this script doesn't stack GUIs
local existing = playerGui:FindFirstChild("BikeSpeedChanger")
if existing then
	existing:Destroy()
end

local function new(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local gui = new("ScreenGui", {
	Name = "BikeSpeedChanger",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 100,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local frame = new("Frame", {
	Name = "Panel",
	Size = UDim2.fromOffset(228, 138),
	Position = UDim2.new(1, -248, 0, 24),
	BackgroundColor3 = Color3.fromRGB(22, 24, 30),
	BackgroundTransparency = 0.08,
	BorderSizePixel = 0,
	Active = true,
}, gui)
new("UICorner", { CornerRadius = UDim.new(0, 10) }, frame)
new("UIStroke", { Color = Color3.fromRGB(70, 200, 255), Transparency = 0.55, Thickness = 1 }, frame)

local title = new("TextLabel", {
	Name = "Title",
	Size = UDim2.new(1, -16, 0, 26),
	Position = UDim2.fromOffset(8, 6),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	Text = "BIKE SPEED",
	TextSize = 13,
	TextColor3 = Color3.fromRGB(120, 210, 255),
	TextXAlignment = Enum.TextXAlignment.Left,
}, frame)

local currentLabel = new("TextLabel", {
	Name = "Current",
	Size = UDim2.new(1, -16, 0, 16),
	Position = UDim2.fromOffset(8, 26),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	Text = "current: --",
	TextSize = 11,
	TextColor3 = Color3.fromRGB(150, 155, 165),
	TextXAlignment = Enum.TextXAlignment.Left,
}, frame)

local box = new("TextBox", {
	Name = "SpeedBox",
	Size = UDim2.new(1, -92, 0, 30),
	Position = UDim2.fromOffset(8, 48),
	BackgroundColor3 = Color3.fromRGB(34, 37, 46),
	BorderSizePixel = 0,
	Font = Enum.Font.GothamMedium,
	PlaceholderText = "e.g. 120",
	PlaceholderColor3 = Color3.fromRGB(110, 115, 125),
	Text = "",
	TextSize = 14,
	TextColor3 = Color3.fromRGB(240, 240, 240),
	ClearTextOnFocus = false,
}, frame)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, box)
new("UIStroke", { Color = Color3.fromRGB(60, 64, 76), Thickness = 1 }, box)
new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, box)

local applyButton = new("TextButton", {
	Name = "Apply",
	Size = UDim2.fromOffset(72, 30),
	Position = UDim2.new(1, -80, 0, 48),
	BackgroundColor3 = Color3.fromRGB(45, 130, 210),
	BorderSizePixel = 0,
	AutoButtonColor = true,
	Font = Enum.Font.GothamBold,
	Text = "Apply",
	TextSize = 13,
	TextColor3 = Color3.fromRGB(255, 255, 255),
}, frame)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, applyButton)

local resetButton = new("TextButton", {
	Name = "Reset",
	Size = UDim2.fromOffset(100, 24),
	Position = UDim2.fromOffset(8, 86),
	BackgroundColor3 = Color3.fromRGB(48, 52, 62),
	BorderSizePixel = 0,
	AutoButtonColor = true,
	Font = Enum.Font.GothamMedium,
	Text = "Reset",
	TextSize = 12,
	TextColor3 = Color3.fromRGB(220, 220, 225),
}, frame)
new("UICorner", { CornerRadius = UDim.new(0, 5) }, resetButton)

local statusLabel = new("TextLabel", {
	Name = "Status",
	Size = UDim2.new(1, -124, 0, 24),
	Position = UDim2.fromOffset(116, 86),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	Text = "waiting for bike...",
	TextSize = 11,
	TextColor3 = Color3.fromRGB(140, 145, 155),
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, frame)

-- Small always-visible tab to toggle the panel
local toggle = new("TextButton", {
	Name = "Toggle",
	Size = UDim2.fromOffset(40, 22),
	Position = UDim2.new(1, -64, 0, 2),
	BackgroundColor3 = Color3.fromRGB(45, 130, 210),
	BackgroundTransparency = 0.15,
	BorderSizePixel = 0,
	Font = Enum.Font.GothamBold,
	Text = "SPD",
	TextSize = 11,
	TextColor3 = Color3.fromRGB(255, 255, 255),
	ZIndex = 2,
}, gui)
new("UICorner", { CornerRadius = UDim.new(0, 5) }, toggle)

local function setStatus(text, good)
	statusLabel.Text = text
	statusLabel.TextColor3 = good and Color3.fromRGB(120, 220, 140) or Color3.fromRGB(230, 120, 120)
end

local function parseSpeed(text)
	local n = tonumber(text)
	if not n then
		return nil
	end
	n = math.floor(n)
	if n < MIN_SPEED then
		n = MIN_SPEED
	elseif n > MAX_SPEED then
		n = MAX_SPEED
	end
	return n
end

local function doApply()
	local value = parseSpeed(box.Text)
	if not value then
		setStatus("enter a number", false)
		return
	end
	desired = value
	local ok, err = applySpeed(value)
	if ok then
		setStatus("set to " .. value, true)
		box.Text = tostring(value)
	else
		setStatus(err or "failed", false)
	end
end

applyButton.MouseButton1Click:Connect(doApply)

box.FocusLost:Connect(function(enterPressed)
	if enterPressed then
		doApply()
	end
end)

box:GetPropertyChangedSignal("Text"):Connect(function()
	-- keep it numeric while typing
	local cleaned = box.Text:gsub("[^%d]", "")
	if cleaned ~= box.Text then
		box.Text = cleaned
	end
end)

resetButton.MouseButton1Click:Connect(function()
	desired = nil
	if stock ~= nil then
		local ok = applySpeed(stock)
		if ok then
			box.Text = ""
			setStatus("reset to " .. stock, true)
		else
			setStatus("no bike to reset", false)
		end
	else
		setStatus("nothing to reset", false)
	end
end)

local dragging = false
local dragStart, startPos

frame.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		startPos = frame.Position
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local delta = input.Position - dragStart
		frame.Position = UDim2.new(
			startPos.X.Scale, startPos.X.Offset + delta.X,
			startPos.Y.Scale, startPos.Y.Offset + delta.Y
		)
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)

local function togglePanel()
	frame.Visible = not frame.Visible
end

toggle.MouseButton1Click:Connect(togglePanel)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightShift then
		togglePanel()
	end
end)

-- Re-apply whenever a new bike shows up (respawn, re-spawn bike, etc.)
task.spawn(function()
	local bikes = workspace:WaitForChild("Bikes", 30)
	if not bikes then
		return
	end
	bikes.ChildAdded:Connect(function(child)
		if child.Name == lp.Name then
			task.delay(1, function()
				if desired then
					applySpeed(desired)
				end
			end)
		end
	end)
end)

-- Watchdog + live readout
local acc = 0
RunService.Heartbeat:Connect(function(dt)
	acc = acc + dt
	if acc < 0.25 then
		return
	end
	acc = 0

	local value = currentSpeed()
	if value then
		currentLabel.Text = "current: " .. tostring(value)
		if desired and value ~= desired then
			applySpeed(desired)
			currentLabel.Text = "current: " .. tostring(desired)
		end
	else
		currentLabel.Text = "current: --"
		if desired then
			setStatus("waiting for bike...", false)
		end
	end
end)
