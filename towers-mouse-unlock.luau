--[[
	[🍀] Towers of Fortune - Free Mouse
	-----------------------------------
	A separate utility script. Does not touch the fall-barrier script.

	H                   free / lock the mouse (press again to lock)
	Click the chip      also toggles free / lock

	Why H: this game keeps the cursor locked to the center (FPS style), so a
	GUI button cannot be clicked while it is locked. H releases the cursor and
	pressing H again locks it; the bottom-right chip also toggles both ways.
	H is unused by the game (P is Play, J is Quests, L is Lobby, M is Shop).

	The game re-locks the mouse every frame, so a RenderStepped binding at a
	high priority re-applies the free state after the camera update.
	Mouse look is paused by zeroing UserInputService.MouseDeltaSensitivity,
	so moving the cursor to a panel does not spin the camera. Movement and
	the rest of the game keep running normally.

	Re-running replaces the previous copy.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Re-running should remove the old chip and restore normal mouse control.
if env.__MouseUnlock and type(env.__MouseUnlock.destroy) == "function" then
	pcall(env.__MouseUnlock.destroy)
end

local generation = (tonumber(player:GetAttribute("MouseUnlockGeneration")) or 0) + 1
player:SetAttribute("MouseUnlockGeneration", generation)

local function isCurrent()
	return player:GetAttribute("MouseUnlockGeneration") == generation
end

-- If an older copy was removed while the mouse was free, sensitivity can be
-- left at zero. Keep a saved baseline so mouse look always comes back.
local SENS_ATTR = "MouseUnlockBaseSensitivity"

local function readSensitivity()
	local current = UserInputService.MouseDeltaSensitivity
	if typeof(current) == "number" and current > 0 then
		player:SetAttribute(SENS_ATTR, current)
		return current
	end
	local saved = player:GetAttribute(SENS_ATTR)
	if typeof(saved) == "number" and saved > 0 then
		return saved
	end
	return 1
end

local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
if not playerGui then
	return
end

-- Remove stale copies from earlier executions.
do
	local containers = { playerGui }
	local ok, hui = pcall(function()
		return gethui()
	end)
	if ok and typeof(hui) == "Instance" then
		table.insert(containers, hui)
	end
	for _, container in ipairs(containers) do
		for _, gui in ipairs(container:GetChildren()) do
			if gui:IsA("ScreenGui") and gui:GetAttribute("MouseUnlockOwner") == player.UserId then
				pcall(function()
					gui:Destroy()
				end)
			end
		end
	end
end

local RENDER_NAME = "MouseUnlockReapply"
pcall(function()
	RunService:UnbindFromRenderStep(RENDER_NAME)
end)

local COLORS = {
	panel = Color3.fromRGB(24, 27, 35),
	accent = Color3.fromRGB(255, 200, 87),
	accentDark = Color3.fromRGB(92, 72, 24),
	subtext = Color3.fromRGB(148, 158, 175),
	stroke = Color3.fromRGB(72, 70, 58),
}

--------------------------------------------------------------------------------
-- UI
--------------------------------------------------------------------------------

local screen = Instance.new("ScreenGui")
screen.Name = "MouseUnlockHUD"
screen.ResetOnSpawn = false
screen.IgnoreGuiInset = true
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screen.DisplayOrder = 2147483001
screen:SetAttribute("MouseUnlockOwner", player.UserId)
screen.Parent = playerGui

local chip = Instance.new("TextButton")
chip.Name = "MouseChip"
chip.Size = UDim2.fromOffset(238, 34)
chip.AnchorPoint = Vector2.new(1, 1)
chip.Position = UDim2.new(1, -16, 1, -16)
chip.BackgroundColor3 = COLORS.panel
chip.Text = "MOUSE LOCKED  -  H TO FREE"
chip.TextSize = 11
chip.Font = Enum.Font.GothamBold
chip.TextColor3 = COLORS.subtext
chip.AutoButtonColor = false
chip.BorderSizePixel = 0
chip.Parent = screen

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 9)
corner.Parent = chip

local stroke = Instance.new("UIStroke")
stroke.Color = COLORS.stroke
stroke.Thickness = 1
stroke.Parent = chip

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local unlocked = false
local alive = true
local conns = {}
local inputConn = nil
local lockGraceUntil = nil

-- What the game had before we touched anything. Lock restores this.
local baseBehavior = UserInputService.MouseBehavior
local baseIcon = UserInputService.MouseIconEnabled
local baseSensitivity = readSensitivity()
if UserInputService.MouseDeltaSensitivity <= 0 then
	UserInputService.MouseDeltaSensitivity = baseSensitivity
end

local function track(conn)
	table.insert(conns, conn)
	return conn
end

local function applyFree()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
	-- The game reads UserInputService:GetMouseDelta() every frame. Scaling it
	-- to zero keeps the camera still while the cursor is free.
	UserInputService.MouseDeltaSensitivity = 0
end

local function restoreBehavior()
	UserInputService.MouseBehavior = baseBehavior or Enum.MouseBehavior.LockCenter
	UserInputService.MouseIconEnabled = baseIcon ~= false
end

local function restoreSensitivity()
	UserInputService.MouseDeltaSensitivity = baseSensitivity or 1
end

local function restoreGame()
	restoreBehavior()
	restoreSensitivity()
end

local function paint()
	if unlocked then
		chip.Text = "MOUSE FREE  -  H OR CLICK TO LOCK"
		chip.TextColor3 = COLORS.accent
		chip.BackgroundColor3 = COLORS.accentDark
		chip.BackgroundTransparency = 0
		stroke.Color = COLORS.accent
		stroke.Transparency = 0.5
	else
		chip.Text = "MOUSE LOCKED  -  H TO FREE"
		chip.TextColor3 = COLORS.subtext
		chip.BackgroundColor3 = COLORS.panel
		chip.BackgroundTransparency = 0.2
		stroke.Color = COLORS.stroke
		stroke.Transparency = 0.35
	end
	if screen:GetAttribute("MouseFree") ~= unlocked then
		screen:SetAttribute("MouseFree", unlocked)
	end
end

local function setUnlocked(value)
	if not alive or not isCurrent() then
		return
	end
	value = value == true
	if unlocked == value then
		if value then
			applyFree()
		end
		paint()
		return
	end
	unlocked = value
	if unlocked then
		-- Snapshot the current state so lock can put it back.
		lockGraceUntil = nil
		baseBehavior = UserInputService.MouseBehavior
		baseIcon = UserInputService.MouseIconEnabled
		baseSensitivity = readSensitivity()
		applyFree()
	else
		-- LockCenter teleports the cursor back to the middle of the screen.
		-- That jump can produce one large mouse delta, so leave sensitivity
		-- at zero for a moment while the game consumes it.
		restoreBehavior()
		lockGraceUntil = os.clock() + 0.25
	end
	paint()
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

track(chip.Activated:Connect(function()
	setUnlocked(not unlocked)
end))

-- Attribute bridge: screen:SetAttribute("MouseFree", true/false)
track(screen:GetAttributeChangedSignal("MouseFree"):Connect(function()
	local value = screen:GetAttribute("MouseFree")
	if typeof(value) == "boolean" and value ~= unlocked then
		setUnlocked(value)
	end
end))

inputConn = UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if not alive or not isCurrent() then
		if inputConn then
			inputConn:Disconnect()
		end
		return
	end
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.H then
		setUnlocked(not unlocked)
	end
end)
track(inputConn)

-- Runs after the game's camera/mouse update, so it has the final say on the
-- cursor for the frame.
local function reapply()
	if not alive or not isCurrent() then
		pcall(function()
			RunService:UnbindFromRenderStep(RENDER_NAME)
		end)
		return
	end
	if not unlocked then
		-- Finish the relock safely: restore mouse look only after the cursor
		-- recenter has been read with sensitivity still at zero.
		if lockGraceUntil and os.clock() >= lockGraceUntil then
			lockGraceUntil = nil
			restoreSensitivity()
		end
		return
	end
	if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
	if not UserInputService.MouseIconEnabled then
		UserInputService.MouseIconEnabled = true
	end
	if UserInputService.MouseDeltaSensitivity ~= 0 then
		UserInputService.MouseDeltaSensitivity = 0
	end
end

pcall(function()
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Last.Value + 1000, reapply)
end)

paint()

--------------------------------------------------------------------------------
-- Teardown
--------------------------------------------------------------------------------

local mouseUnlock = {}
mouseUnlock.state = {
	isUnlocked = function()
		return unlocked
	end,
}
mouseUnlock.set = setUnlocked
mouseUnlock.destroy = function()
	if not alive then
		return
	end
	alive = false
	pcall(function()
		RunService:UnbindFromRenderStep(RENDER_NAME)
	end)
	for _, conn in ipairs(conns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(conns)
	unlocked = false
	restoreGame()
	pcall(function()
		screen:Destroy()
	end)
	if env.__MouseUnlock == mouseUnlock then
		env.__MouseUnlock = nil
	end
end

env.__MouseUnlock = mouseUnlock

print("[MouseUnlock] loaded - H to free the mouse")
