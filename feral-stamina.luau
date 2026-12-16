--[[
	FERAL Animal Survival - Infinite Stamina (GUI toggle)

	Click the on-screen ON/OFF button to toggle.
	Keybind: K

	How it works:
	  * Sets the game's own debug flag "WolfDbgNoStamina" so stamina drain
	    code is skipped.
	  * Patches the game's NeedsConfig table so jumping no longer costs
	    stamina (that path ignores the debug flag) and stamina regenerates
	    almost instantly. Restored when toggled off.
	  * Hooks __namecall so the game's Stamina / StaminaOut attribute writes
	    are ignored while enabled, keeping the HUD and ability checks at max.
	  * Falls back to plain per-frame attribute writes if hooking is not
	    available in your executor.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TOGGLE_KEY = Enum.KeyCode.K

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

if env.__FeralStamina and env.__FeralStamina.destroy then
	env.__FeralStamina.destroy()
end

local state = {
	enabled = false,
	char = nil,
	conns = {},
	accum = 0,
	bypass = false,
	hooked = false,
	oldNamecall = nil,
	cfg = nil,
	cfgSaved = nil,
}

local function refreshCharacter()
	state.char = player.Character
	return state.char
end

-- ------------------------------------------------------------------ GUI ---

local gui = Instance.new("ScreenGui")
gui.Name = "FeralStaminaGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 9999
gui.Parent = player:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(214, 84)
panel.Position = UDim2.fromOffset(24, 140)
panel.BackgroundColor3 = Color3.fromRGB(18, 20, 24)
panel.BackgroundTransparency = 0.1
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
title.Name = "Title"
title.BackgroundTransparency = 1
title.Position = UDim2.fromOffset(14, 10)
title.Size = UDim2.new(1, -28, 0, 18)
title.Font = Enum.Font.GothamBold
title.Text = "STAMINA"
title.TextSize = 13
title.TextColor3 = Color3.fromRGB(235, 238, 245)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = panel

local status = Instance.new("TextLabel")
status.Name = "Status"
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(14, 30)
status.Size = UDim2.new(1, -110, 0, 16)
status.Font = Enum.Font.Gotham
status.Text = "Disabled"
status.TextSize = 12
status.TextColor3 = Color3.fromRGB(150, 156, 168)
status.TextXAlignment = Enum.TextXAlignment.Left
status.Parent = panel

local button = Instance.new("TextButton")
button.Name = "Toggle"
button.Position = UDim2.new(1, -78, 0, 22)
button.Size = UDim2.fromOffset(64, 30)
button.BackgroundColor3 = Color3.fromRGB(70, 72, 82)
button.BorderSizePixel = 0
button.AutoButtonColor = true
button.Font = Enum.Font.GothamBold
button.Text = "OFF"
button.TextSize = 13
button.TextColor3 = Color3.fromRGB(240, 242, 248)
button.Parent = panel

local buttonCorner = Instance.new("UICorner")
buttonCorner.CornerRadius = UDim.new(0, 8)
buttonCorner.Parent = button

local hint = Instance.new("TextLabel")
hint.Name = "Hint"
hint.BackgroundTransparency = 1
hint.Position = UDim2.fromOffset(14, 58)
hint.Size = UDim2.new(1, -28, 0, 14)
hint.Font = Enum.Font.Gotham
hint.Text = "Toggle: click  |  keybind: " .. TOGGLE_KEY.Name
hint.TextSize = 10
hint.TextColor3 = Color3.fromRGB(110, 116, 128)
hint.TextXAlignment = Enum.TextXAlignment.Left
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

-- ------------------------------------------------------------- Behaviour ---

local function staminaMax()
	local char = state.char
	return (char and char:GetAttribute("StaminaMax")) or 100
end

-- Bypasses our own hook while we write the attributes.
local function forceAttributes()
	local char = state.char
	if not char then return end

	state.bypass = true
	char:SetAttribute("Stamina", staminaMax())
	if char:GetAttribute("StaminaOut") == true then
		char:SetAttribute("StaminaOut", false)
	end
	state.bypass = false
end

local function installHook()
	if state.hooked or typeof(hookmetamethod) ~= "function" or typeof(getnamecallmethod) ~= "function" then
		return
	end

	local ok = pcall(function()
		state.oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			if getnamecallmethod() == "SetAttribute"
				and state.enabled
				and not state.bypass
				and self == state.char
			then
				local name, value = ...
				-- Ignore the game lowering stamina or marking us exhausted.
				if name == "Stamina" then
					return nil
				elseif name == "StaminaOut" and value == true then
					return nil
				end
			end
			return state.oldNamecall(self, ...)
		end))
	end)

	state.hooked = ok
end

local function patchConfig()
	if state.cfg then return end

	local fw = game:GetService("ReplicatedStorage"):FindFirstChild("FeralWorld")
	local mod = fw and fw:FindFirstChild("NeedsConfig")
	if not mod then return end

	local ok, cfg = pcall(require, mod)
	if not ok or typeof(cfg) ~= "table" then return end

	state.cfg = cfg
	state.cfgSaved = {
		STAMINA_JUMP_COST = cfg.STAMINA_JUMP_COST,
		STAMINA_SPRINT_DRAIN = cfg.STAMINA_SPRINT_DRAIN,
		STAMINA_REGEN = cfg.STAMINA_REGEN,
	}

	cfg.STAMINA_JUMP_COST = 0
	cfg.STAMINA_SPRINT_DRAIN = 0
	cfg.STAMINA_REGEN = 50 -- refill instantly if we were already exhausted
end

local function restoreConfig()
	local cfg, saved = state.cfg, state.cfgSaved
	if cfg and saved then
		for key, value in pairs(saved) do
			cfg[key] = value
		end
	end
	state.cfg = nil
	state.cfgSaved = nil
end

local function paint()
	button.Text = state.enabled and "ON" or "OFF"
	button.BackgroundColor3 = state.enabled and Color3.fromRGB(46, 170, 96) or Color3.fromRGB(70, 72, 82)
	status.Text = state.enabled and "Unlimited" or "Disabled"
	status.TextColor3 = state.enabled and Color3.fromRGB(120, 230, 160) or Color3.fromRGB(150, 156, 168)
end

local function setEnabled(on)
	state.enabled = on
	refreshCharacter()

	if on then
		installHook()
		patchConfig()
		if state.char then
			state.char:SetAttribute("WolfDbgNoStamina", true)
			forceAttributes()
		end
		print("[Stamina] ON")
	else
		if state.char then
			state.char:SetAttribute("WolfDbgNoStamina", nil)
		end
		restoreConfig()
		print("[Stamina] OFF")
	end

	paint()
end

local function toggle()
	setEnabled(not state.enabled)
end

button.MouseButton1Click:Connect(toggle)

table.insert(state.conns, UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if input.KeyCode == TOGGLE_KEY then
		toggle()
	end
end))

table.insert(state.conns, player.CharacterAdded:Connect(function()
	refreshCharacter()
	task.defer(refreshCharacter)
	if state.enabled then
		task.wait(1)
		refreshCharacter()
		if state.char then
			state.char:SetAttribute("WolfDbgNoStamina", true)
		end
		forceAttributes()
	end
end))

-- Safety net: server-side attribute writes bypass the hook, so re-assert
-- our value a few times per second (also covers the no-hook fallback path).
table.insert(state.conns, RunService.Heartbeat:Connect(function(dt)
	if not state.enabled then return end

	state.accum += dt
	if state.accum < 0.2 then return end
	state.accum = 0

	if not state.char or not state.char.Parent then
		refreshCharacter()
	end
	forceAttributes()
end))

env.__FeralStamina = {
	toggle = toggle,
	setEnabled = setEnabled,
	isEnabled = function() return state.enabled end,
	hooked = function() return state.hooked end,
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
print("[Stamina] Loaded. Click the panel button or press " .. TOGGLE_KEY.Name .. ".")
