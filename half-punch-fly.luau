-- Half Punch fly. J or the FLY button toggles; press V (game key) to free the mouse for the buttons.
-- WASD move, Space up, Ctrl down, Shift doubles speed.
local env = getgenv()
if env.HalfPunchFly then
	env.HalfPunchFly.stop()
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local TOGGLE_KEY = Enum.KeyCode.J
local SPEED_STEP, MIN_SPEED, MAX_SPEED = 10, 10, 100

local player = Players.LocalPlayer
local Config = require(ReplicatedStorage:WaitForChild("HalfPunch"):WaitForChild("Config"))
local originalSpeed = Config.FlySpeed

local enabled = false
local speed = originalSpeed
local connections = {}

local gui = Instance.new("ScreenGui")
gui.Name = "HalfPunchFly"
gui.ResetOnSpawn = false
gui.DisplayOrder = -1 -- stay underneath the game's own menus

local panel = Instance.new("Frame")
panel.AnchorPoint = Vector2.new(0, 0.5)
panel.Position = UDim2.new(0, 12, 0.4, 0)
panel.Size = UDim2.fromOffset(112, 60)
panel.BackgroundTransparency = 1
panel.Parent = gui

local function makeButton(text, x, y, width)
	local button = Instance.new("TextButton")
	button.Position = UDim2.fromOffset(x, y)
	button.Size = UDim2.fromOffset(width, 28)
	button.BackgroundColor3 = Color3.fromRGB(22, 28, 40)
	button.BackgroundTransparency = 0.25
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Selectable = false
	button.Font = Enum.Font.GothamBold
	button.TextSize = 13
	button.TextColor3 = Color3.fromRGB(235, 242, 255)
	button.Text = text
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = button
	button.Parent = panel
	return button
end

local flyButton = makeButton("", 0, 0, 112)
flyButton.Name = "Fly"
local slower = makeButton("-", 0, 32, 28)
slower.Name = "Slower"
local faster = makeButton("+", 84, 32, 28)
faster.Name = "Faster"

local speedLabel = Instance.new("TextLabel")
speedLabel.Position = UDim2.fromOffset(28, 32)
speedLabel.Size = UDim2.fromOffset(56, 28)
speedLabel.BackgroundTransparency = 1
speedLabel.Font = Enum.Font.GothamBold
speedLabel.TextSize = 13
speedLabel.TextColor3 = Color3.fromRGB(235, 242, 255)
speedLabel.TextStrokeTransparency = 0.5
speedLabel.Parent = panel

local function apply()
	Config.FlySpeed = speed
	if player.Character then
		player.Character:SetAttribute("HP_Fly", enabled or nil)
	end
	flyButton.Text = (enabled and "FLY ON" or "FLY OFF") .. "  [" .. TOGGLE_KEY.Name .. "]"
	flyButton.BackgroundColor3 = enabled and Color3.fromRGB(38, 140, 84) or Color3.fromRGB(22, 28, 40)
	speedLabel.Text = tostring(math.round(speed))
end

local function toggle()
	enabled = not enabled
	apply()
end

local function changeSpeed(delta)
	speed = math.clamp(speed + delta, MIN_SPEED, MAX_SPEED)
	apply()
end

table.insert(connections, flyButton.Activated:Connect(toggle))
table.insert(connections, slower.Activated:Connect(function()
	changeSpeed(-SPEED_STEP)
end))
table.insert(connections, faster.Activated:Connect(function()
	changeSpeed(SPEED_STEP)
end))
table.insert(connections, UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and input.KeyCode == TOGGLE_KEY then
		toggle()
	end
end))
table.insert(connections, player.CharacterAdded:Connect(apply))

env.HalfPunchFly = {
	stop = function()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
		enabled = false
		speed = originalSpeed
		apply()
		gui:Destroy()
		env.HalfPunchFly = nil
	end,
}

apply()
gui.Parent = player:WaitForChild("PlayerGui")
