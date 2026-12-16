--[[
	FERAL Animal Survival - Fly Toggle
	Press F to toggle on/off.

	Controls while flying:
	  W / A / S / D = move (camera-relative)
	  Space         = up
	  LeftControl   = down

	Works with the game's custom velocity controller by writing the root
	part velocity every Heartbeat, after the game's own controller runs.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local CONFIG = {
	ToggleKey = Enum.KeyCode.F,
	Speed = 60, -- studs per second
	UpKey = Enum.KeyCode.Space,
	DownKey = Enum.KeyCode.LeftControl,
}

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Clean up a previous instance so re-running this script never stacks loops.
if env.__FeralFly and env.__FeralFly.destroy then
	env.__FeralFly.destroy()
end

local fly = {
	enabled = false,
	root = nil,
	hum = nil,
	conns = {},
}

local function refreshCharacter()
	local char = player.Character
	fly.root = char and char:FindFirstChild("HumanoidRootPart")
	fly.hum = char and char:FindFirstChildOfClass("Humanoid")
	return fly.root
end

local function stopMoving()
	if fly.root then
		fly.root.AssemblyLinearVelocity = Vector3.zero
	end
end

local function setEnabled(on)
	fly.enabled = on
	refreshCharacter()
	if on then
		stopMoving()
		print("[Fly] ON")
	else
		stopMoving()
		print("[Fly] OFF")
	end
end

local function toggle()
	setEnabled(not fly.enabled)
end

-- Keep the root reference fresh across respawns.
table.insert(fly.conns, player.CharacterAdded:Connect(function()
	refreshCharacter()
	task.defer(refreshCharacter)
	if fly.enabled then
		-- Give the new character a moment to assemble, then keep hovering.
		task.wait(1)
		refreshCharacter()
	end
end))

table.insert(fly.conns, UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == CONFIG.ToggleKey then
		toggle()
	end
end))

-- Runs after the game's WolfController heartbeat (connected earlier), so our
-- velocity wins for the physics step.
table.insert(fly.conns, RunService.Heartbeat:Connect(function()
	if not fly.enabled then return end

	local root = fly.root
	if not root or not root.Parent then
		root = refreshCharacter()
		if not root then return end
	end

	local camera = workspace.CurrentCamera
	if not camera then return end

	local dir = Vector3.zero
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then
		dir += camera.CFrame.LookVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then
		dir -= camera.CFrame.LookVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then
		dir += camera.CFrame.RightVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then
		dir -= camera.CFrame.RightVector
	end
	if UserInputService:IsKeyDown(CONFIG.UpKey) then
		dir += Vector3.yAxis
	end
	if UserInputService:IsKeyDown(CONFIG.DownKey) then
		dir -= Vector3.yAxis
	end

	if dir.Magnitude > 0 then
		dir = dir.Unit
	end

	root.AssemblyLinearVelocity = dir * CONFIG.Speed
end))

fly.toggle = toggle
fly.setEnabled = setEnabled
fly.destroy = function()
	for _, c in ipairs(fly.conns) do
		c:Disconnect()
	end
	table.clear(fly.conns)
end

env.__FeralFly = fly

print("[Fly] Loaded. Press F to toggle.")
