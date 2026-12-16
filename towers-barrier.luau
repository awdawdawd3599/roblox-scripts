--[[
	[🍀] Towers of Fortune - Fall Barrier
	-------------------------------------
	An invisible floor you can toggle and move up or down, so falling into
	the void turns into a landing instead of a death.

	How it works
	  * Requires the game's own voxel collision (ReplicatedStorage.MC.Collision)
	    and registers one invisible anchored slab with Collision.addPart().
	    The custom movement controller resolves movement through
	    Collision.collide(), so the slab behaves like real ground instead of
	    fighting the controller with CFrame clamps.
	  * The slab covers the whole map (240 x 3 x 240 studs). Lower it when you
	    want to descend, press SET HERE once you are at the level you want the
	    floor to sit at.
	  * Raising the slab into your own body would trap you inside it, so the
	    tool clamps the top to your feet whenever it would overlap you.
	  * Client-side only: the part never replicates. The server has fly /
	    nofall checks, so use it at your own risk.

	F3                    barrier on / off
	F4                    set floor to your current feet
	F2                    hide / show the panel
	Slider                exact floor height (-120 .. 170 studs)
	-10 -3 -1 +1 +3 +10   quick nudges
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Re-running should never stack panels or barriers.
if env.__TowerBarrier and type(env.__TowerBarrier.destroy) == "function" then
	pcall(env.__TowerBarrier.destroy)
end

-- Execution generation: an older copy stops its loops when a newer one loads,
-- even when the executor does not share _G between runs.
local generation = (tonumber(player:GetAttribute("TowerBarrierGeneration")) or 0) + 1
player:SetAttribute("TowerBarrierGeneration", generation)

local function isCurrent()
	return player:GetAttribute("TowerBarrierGeneration") == generation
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
			if gui:IsA("ScreenGui") and gui:GetAttribute("TowerBarrierOwner") == player.UserId then
				pcall(function()
					gui:Destroy()
				end)
			end
		end
	end
end

local BLOCK = 3
local FLOOR_MIN = -120
local FLOOR_MAX = 170
local DEFAULT_DROP = 3 -- slab top starts one block below your feet
local BODY_HEIGHT = 8.4 -- feet..head plus slab thickness, in studs
local BARRIER_SIZE = Vector3.new(240, 3, 240)
local MAP_CENTER = Vector2.new(1.5, 1.5) -- map spans -63..66 on X and Z

local COLORS = {
	bg = Color3.fromRGB(14, 16, 22),
	panel = Color3.fromRGB(24, 27, 35),
	row = Color3.fromRGB(32, 36, 46),
	rowHover = Color3.fromRGB(40, 45, 58),
	accent = Color3.fromRGB(255, 200, 87),
	accentDark = Color3.fromRGB(92, 72, 24),
	text = Color3.fromRGB(238, 242, 248),
	subtext = Color3.fromRGB(148, 158, 175),
	danger = Color3.fromRGB(255, 104, 104),
	track = Color3.fromRGB(46, 51, 64),
}

local state = {
	alive = true,
	enabled = true,
	height = 0,
	appliedTop = nil,
	clamped = false,
	part = nil,
	sliders = {},
	conns = {},
	dragSlider = nil,
	dragPanel = false,
	dragOffset = nil,
	dirty = false,
	lastApply = 0,
}

local function track(conn)
	table.insert(state.conns, conn)
	return conn
end

--------------------------------------------------------------------------------
-- Game modules
--------------------------------------------------------------------------------

local collision = nil
local collisionError = nil
do
	local mc = ReplicatedStorage:FindFirstChild("MC")
	local module = mc and mc:FindFirstChild("Collision")
	if module then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			collision = result
		else
			collisionError = tostring(result)
		end
	else
		collisionError = "ReplicatedStorage.MC.Collision not found"
	end
end

local movement = nil
do
	local scripts = player:FindFirstChild("PlayerScripts")
	local pof = scripts and scripts:FindFirstChild("PoFClient")
	local module = pof and pof:FindFirstChild("Movement")
	if module then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			movement = result
		end
	end
end

-- Movement works in block units (1 block = BLOCK studs); feet() returns the
-- feet position in that space. Fall back to the root part when the controller
-- is not loaded yet.
local function feetStuds()
	if movement then
		local ok, pos = pcall(movement.feet)
		if ok and typeof(pos) == "Vector3" then
			return pos.Y * BLOCK, pos.X * BLOCK, pos.Z * BLOCK
		end
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		return root.Position.Y - 2.7, root.Position.X, root.Position.Z
	end
	return nil
end

--------------------------------------------------------------------------------
-- Barrier slab
--------------------------------------------------------------------------------

local function ensurePart()
	if state.part and state.part.Parent then
		return state.part
	end
	local part = Instance.new("Part")
	part.Name = "ClientFallBarrier"
	part.Anchored = true
	part.CanCollide = true
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Locked = true
	part.Transparency = 1
	part.Size = BARRIER_SIZE
	part.CFrame = CFrame.new(MAP_CENTER.X, (state.height or 0) - 1.5, MAP_CENTER.Y)
	part:SetAttribute("ClientBarrier", true)
	part.Parent = workspace
	state.part = part
	state.appliedTop = nil
	return part
end

local function removeBarrier()
	local part = state.part
	state.part = nil
	state.appliedTop = nil
	if not part then
		return
	end
	if collision then
		pcall(collision.removePart, part)
	end
	pcall(function()
		part:Destroy()
	end)
end

local function clampToFeet(feet)
	if not feet then
		state.clamped = false
		return
	end
	local top = state.height
	if top > feet + 0.01 and top < feet + BODY_HEIGHT then
		state.height = feet
		state.clamped = true
	else
		state.clamped = false
	end
end

local function apply()
	if not state.alive then
		return false
	end
	if not collision then
		return false
	end
	if not state.enabled then
		removeBarrier()
		return true
	end

	local feet = feetStuds()
	clampToFeet(feet)
	local slider = state.sliders.Height
	if slider and math.abs(slider.get() - state.height) > 0.001 then
		slider.set(state.height, false)
	end

	local top = math.clamp(state.height, FLOOR_MIN, FLOOR_MAX)
	local part = ensurePart()
	if state.appliedTop and math.abs(state.appliedTop - top) < 1e-4 and part.Parent then
		-- Already in place. This is a cheap no-op when the part is registered,
		-- and repairs the slab if the game rebuilt its collision world.
		pcall(collision.addPart, part)
		return true
	end

	pcall(collision.removePart, part)
	part.Size = BARRIER_SIZE
	part.CFrame = CFrame.new(MAP_CENTER.X, top - 1.5, MAP_CENTER.Y)
	local ok = pcall(collision.addPart, part)
	state.appliedTop = top
	return ok
end

local function requestApply()
	state.dirty = true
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

-- The panel lives in PlayerGui: executor threading tags gethui()-created
-- instances as plugin-only, and property writes from game threads then fail.
local function guiParent()
	local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
	return playerGui, "TowerBarrierHUD"
end

local parentObject, screenName = guiParent()

local screen = Instance.new("ScreenGui")
screen.Name = screenName
screen.ResetOnSpawn = false
screen.IgnoreGuiInset = true
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screen.DisplayOrder = 2147483000
screen:SetAttribute("TowerBarrierOwner", player.UserId)
screen.Parent = parentObject

local panel = Instance.new("Frame")
panel.Name = "TowerBarrierPanel"
panel.Size = UDim2.fromOffset(340, 340)
panel.Position = UDim2.new(1, -18, 0, 18)
panel.AnchorPoint = Vector2.new(1, 0)
panel.BackgroundColor3 = COLORS.panel
panel.BorderSizePixel = 0
panel.Active = true
panel.Parent = screen
corner(panel, 14)
stroke(panel, Color3.fromRGB(72, 70, 58), 1)

-- Title bar ----------------------------------------------------------------

local titleBar = Instance.new("Frame")
titleBar.Name = "Title"
titleBar.Size = UDim2.new(1, 0, 0, 42)
titleBar.BackgroundColor3 = COLORS.row
titleBar.BorderSizePixel = 0
titleBar.Active = true
titleBar.Parent = panel
corner(titleBar, 14)

local titleMask = Instance.new("Frame")
titleMask.Size = UDim2.new(1, 0, 0, 14)
titleMask.Position = UDim2.new(0, 0, 1, -14)
titleMask.BackgroundColor3 = COLORS.row
titleMask.BorderSizePixel = 0
titleMask.Parent = titleBar

local dot = Instance.new("Frame")
dot.Size = UDim2.fromOffset(8, 8)
dot.Position = UDim2.new(0, 16, 0.5, -4)
dot.BackgroundColor3 = COLORS.accent
dot.BorderSizePixel = 0
dot.Parent = titleBar
corner(dot, 4)

local titleText = label(titleBar, "FALL BARRIER", 14, COLORS.text, true)
titleText.Size = UDim2.new(1, -140, 0, 18)
titleText.Position = UDim2.new(0, 30, 0, 12)

local statusText = label(titleBar, "starting...", 11, COLORS.subtext)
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
hud.Size = UDim2.new(1, 0, 0, 78)
hud.BackgroundColor3 = COLORS.row
hud.BorderSizePixel = 0
hud.LayoutOrder = 1
hud.Parent = body
corner(hud, 10)

local topCaption = label(hud, "BARRIER TOP", 10, COLORS.subtext, true)
topCaption.Size = UDim2.new(0.5, -12, 0, 12)
topCaption.Position = UDim2.fromOffset(12, 8)

local topValue = label(hud, "0.0", 30, COLORS.accent, true)
topValue.Size = UDim2.new(0.5, -12, 0, 34)
topValue.Position = UDim2.fromOffset(12, 22)

local topUnit = label(hud, "studs", 10, COLORS.subtext, true)
topUnit.Size = UDim2.fromOffset(48, 12)
topUnit.Position = UDim2.fromOffset(84, 40)

local feetLabel = label(hud, "you  0.0", 11, COLORS.text)
feetLabel.Size = UDim2.new(0.5, -12, 0, 14)
feetLabel.Position = UDim2.new(0.5, 0, 0, 10)
feetLabel.TextXAlignment = Enum.TextXAlignment.Right

local gapLabel = label(hud, "gap  3.0", 11, COLORS.subtext)
gapLabel.Size = UDim2.new(0.5, -12, 0, 14)
gapLabel.Position = UDim2.new(0.5, 0, 0, 28)
gapLabel.TextXAlignment = Enum.TextXAlignment.Right

local stateLabel = label(hud, "ON", 11, COLORS.accent, true)
stateLabel.Size = UDim2.new(0.5, -12, 0, 14)
stateLabel.Position = UDim2.new(0.5, 0, 0, 48)
stateLabel.TextXAlignment = Enum.TextXAlignment.Right

local function setStatus(text, color)
	statusText.Text = text
	statusText.TextColor3 = color or COLORS.subtext
end

-- Toggle -------------------------------------------------------------------

local toggle = Instance.new("TextButton")
toggle.Size = UDim2.new(1, 0, 0, 34)
toggle.LayoutOrder = 2
toggle.BackgroundColor3 = COLORS.accentDark
toggle.Text = "BARRIER ON"
toggle.TextSize = 12
toggle.Font = Enum.Font.GothamBold
toggle.TextColor3 = COLORS.accent
toggle.AutoButtonColor = false
toggle.BorderSizePixel = 0
toggle.Parent = body
corner(toggle, 8)
stroke(toggle, Color3.fromRGB(92, 82, 48), 1)

-- Height slider ------------------------------------------------------------

local function snap(value, step)
	if step and step > 0 then
		return math.floor(value / step + 0.5) * step
	end
	return value
end

local function makeSlider(order, name, minimum, maximum, step, onChange)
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
		-- sub-stud heights matter: skip the equality shortcut within 1/64
		if math.abs(newValue - value) < 1e-4 then
			value = newValue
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
	return row
end

makeSlider(3, "Height", FLOOR_MIN, FLOOR_MAX, 1, function(v)
	state.height = v
	requestApply()
end)

-- Nudge buttons ------------------------------------------------------------

local nudgeRow = Instance.new("Frame")
nudgeRow.Size = UDim2.new(1, 0, 0, 30)
nudgeRow.BackgroundTransparency = 1
nudgeRow.LayoutOrder = 4
nudgeRow.Parent = body

local nudgeLayout = Instance.new("UIListLayout")
nudgeLayout.FillDirection = Enum.FillDirection.Horizontal
nudgeLayout.Padding = UDim.new(0, 6)
nudgeLayout.SortOrder = Enum.SortOrder.LayoutOrder
nudgeLayout.Parent = nudgeRow

local updateAll

local function nudge(delta)
	state.height = math.clamp(state.height + delta, FLOOR_MIN, FLOOR_MAX)
	state.sliders.Height.set(state.height, false)
	apply()
	updateAll()
end

for index, delta in ipairs({ -10, -3, -1, 1, 3, 10 }) do
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(1 / 6, -5, 1, 0)
	button.LayoutOrder = index
	button.BackgroundColor3 = COLORS.row
	button.Text = (delta > 0 and "+" or "") .. tostring(delta)
	button.TextSize = 11
	button.Font = Enum.Font.GothamBold
	button.TextColor3 = delta > 0 and COLORS.accent or COLORS.text
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.Parent = nudgeRow
	corner(button, 7)

	track(button.MouseEnter:Connect(function()
		button.BackgroundColor3 = COLORS.rowHover
	end))
	track(button.MouseLeave:Connect(function()
		button.BackgroundColor3 = COLORS.row
	end))
	track(button.Activated:Connect(function()
		nudge(delta)
	end))
end

-- Footer -------------------------------------------------------------------

local footer = Instance.new("Frame")
footer.Size = UDim2.new(1, 0, 0, 30)
footer.BackgroundTransparency = 1
footer.LayoutOrder = 5
footer.Parent = body

local function footerButton(text, position, color, width)
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(width, -3, 1, 0)
	button.Position = UDim2.new(position, 3, 0, 0)
	button.BackgroundColor3 = COLORS.row
	button.Text = text
	button.TextSize = 10
	button.Font = Enum.Font.GothamBold
	button.TextColor3 = color or COLORS.text
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.Parent = footer
	corner(button, 7)

	track(button.MouseEnter:Connect(function()
		button.BackgroundColor3 = COLORS.rowHover
	end))
	track(button.MouseLeave:Connect(function()
		button.BackgroundColor3 = COLORS.row
	end))
	return button
end

local setHereButton = footerButton("SET HERE", 0, COLORS.accent, 0.5)
local hideButton = footerButton("F2  HIDE PANEL", 0.5, COLORS.subtext, 0.5)

local hint = label(body, "F3 barrier on/off  ·  F4 set here  ·  client-side floor", 10, COLORS.subtext)
hint.Size = UDim2.new(1, 0, 0, 26)
hint.TextWrapped = true
hint.LayoutOrder = 6

function updateAll()
	local enabled = state.enabled and collision ~= nil
	stateLabel.Text = enabled and "ON" or "OFF"
	stateLabel.TextColor3 = enabled and COLORS.accent or COLORS.subtext

	toggle.Text = enabled and "BARRIER ON" or "BARRIER OFF"
	toggle.TextColor3 = enabled and COLORS.accent or COLORS.subtext
	toggle.BackgroundColor3 = enabled and COLORS.accentDark or COLORS.row

	topValue.Text = string.format("%.1f", state.height)
	topValue.TextColor3 = enabled and COLORS.accent or COLORS.subtext
	topUnit.Position = UDim2.fromOffset(12 + math.max(56, topValue.TextBounds.X) + 4, 40)

	local feet = feetStuds()
	if feet then
		feetLabel.Text = string.format("you  %.1f", feet)
		gapLabel.Text = string.format("gap  %.1f", state.height - feet)
	else
		feetLabel.Text = "you  --"
		gapLabel.Text = "gap  --"
	end

	if not collision then
		setStatus("collision api missing", COLORS.danger)
	elseif not state.enabled then
		setStatus("barrier off", COLORS.subtext)
	elseif state.clamped then
		setStatus("held at your feet", COLORS.subtext)
	else
		setStatus("client-side floor", COLORS.subtext)
	end

	dot.BackgroundColor3 = enabled and COLORS.accent or Color3.fromRGB(120, 130, 150)

	screen:SetAttribute("BarrierEnabled", state.enabled)
	screen:SetAttribute("BarrierTop", state.height)
	if feet then
		screen:SetAttribute("BarrierFeet", feet)
	end
end

local function toggleBarrier()
	state.enabled = not state.enabled
	state.dirty = false
	apply()
	updateAll()
end

local function setHere()
	local feet = feetStuds()
	if not feet then
		setStatus("no character", COLORS.danger)
		return
	end
	state.height = math.clamp(feet, FLOOR_MIN, FLOOR_MAX)
	state.sliders.Height.set(state.height, false)
	state.enabled = true
	state.dirty = false
	apply()
	updateAll()
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

track(toggle.Activated:Connect(toggleBarrier))
track(setHereButton.Activated:Connect(setHere))
track(hideButton.Activated:Connect(function()
	panel.Visible = false
end))

state.sliders.Height.set(state.height, false)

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
			panel.Position = UDim2.fromOffset(input.Position.X - state.dragOffset.X, input.Position.Y - state.dragOffset.Y)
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
	panel.Size = collapsed and UDim2.fromOffset(340, 42) or UDim2.fromOffset(340, 340)
	minimize.Text = collapsed and "+" or "-"
end))

track(close.Activated:Connect(function()
	local handle = env.__TowerBarrier
	if handle and type(handle.destroy) == "function" then
		handle.destroy()
	end
end))

-- Keybinds -----------------------------------------------------------------

track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == Enum.KeyCode.F2 then
		panel.Visible = not panel.Visible
	elseif input.KeyCode == Enum.KeyCode.F3 then
		toggleBarrier()
	elseif input.KeyCode == Enum.KeyCode.F4 then
		setHere()
	end
end))

-- Attribute bridge (external control) --------------------------------------

track(screen:GetAttributeChangedSignal("BarrierTop"):Connect(function()
	local value = screen:GetAttribute("BarrierTop")
	if typeof(value) ~= "number" or math.abs(state.height - value) < 0.01 then
		return
	end
	state.height = math.clamp(value, FLOOR_MIN, FLOOR_MAX)
	state.sliders.Height.set(state.height, false)
	apply()
	updateAll()
end))

track(screen:GetAttributeChangedSignal("BarrierEnabled"):Connect(function()
	local value = screen:GetAttribute("BarrierEnabled")
	if typeof(value) ~= "boolean" or state.enabled == value then
		return
	end
	state.enabled = value
	apply()
	updateAll()
end))

-- Loops --------------------------------------------------------------------

-- Slider drags rebuild the collision box; debounce so a fast drag does not
-- re-register hundreds of cells every frame.
task.spawn(function()
	while state.alive and isCurrent() do
		if state.dirty then
			state.dirty = false
			apply()
			updateAll()
		end
		task.wait(0.06)
	end
end)

-- The game reshuffles its collision world when it streams or resets the map.
-- addPart() is a no-op for a registered part, so this quietly puts the slab
-- back if it was wiped.
task.spawn(function()
	while state.alive and isCurrent() do
		if state.enabled and collision then
			if not state.part or not state.part.Parent then
				apply()
				updateAll()
			else
				pcall(collision.addPart, state.part)
			end
		end
		task.wait(1)
	end
end)

task.spawn(function()
	while state.alive and isCurrent() do
		local feet = feetStuds()
		if feet then
			feetLabel.Text = string.format("you  %.1f", feet)
			gapLabel.Text = string.format("gap  %.1f", state.height - feet)
			screen:SetAttribute("BarrierFeet", feet)
		end
		task.wait(0.1)
	end
end)

--------------------------------------------------------------------------------
-- Teardown
--------------------------------------------------------------------------------

local towerBarrier = {}
towerBarrier.state = state
towerBarrier.apply = apply
towerBarrier.destroy = function()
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
	removeBarrier()
	pcall(function()
		screen:Destroy()
	end)
	if env.__TowerBarrier == towerBarrier then
		env.__TowerBarrier = nil
	end
end

env.__TowerBarrier = towerBarrier

-- Start one block below the player so the first landing is close by.
local startFeet = feetStuds()
state.height = math.clamp((startFeet or 0) - DEFAULT_DROP, FLOOR_MIN, FLOOR_MAX)
state.sliders.Height.set(state.height, false)

apply()
updateAll()

-- If the character was still loading, adopt its feet once it appears.
if not startFeet then
	task.spawn(function()
		while state.alive and isCurrent() do
			local feet = feetStuds()
			if feet then
				state.height = math.clamp(feet - DEFAULT_DROP, FLOOR_MIN, FLOOR_MAX)
				state.sliders.Height.set(state.height, false)
				apply()
				updateAll()
				break
			end
			task.wait(0.2)
		end
	end)
end

print(string.format("[TowerBarrier] loaded - top %.1f, %s", state.height, collision and "collision ready" or tostring(collisionError)))
