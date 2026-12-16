--[[
	BloxNG [CRASH PHYSICS] - Car Tuner
	----------------------------------
	A clean, draggable live-tuning panel for the car you are driving.

	N                  open / close the tuner (also frees the mouse)
	Sliders            acceleration multiplier + top-speed multiplier
	STOCK / SPORT / MAX presets
	RESET              back to 1.0x / 1.0x
	SPECS              toggle the live spec card beside the panel

	How it works:
	The game's SoftBody client builds a Powertrain table per car. Its update
	loop reads P.Torque (the engine torque curve) and P.TopSpeed (the speed
	cut) from that table every frame, and the game's own debug tune API writes
	to pt.P as well. This script gives the live car its own shallow copy of
	P with a scaled torque curve and a scaled TopSpeed, so the base car config
	and other cars stay untouched.

	While the panel is open the mouse is released and MouseDeltaSensitivity
	is zeroed, so moving the cursor to a slider does not spin the camera.
	Closing restores the game's mouse behavior and look sensitivity after a
	short grace window.

	Re-running replaces the previous copy and restores the car's stock tune.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
if not playerGui then
	return
end

local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Re-running should remove the old panel and put the mouse back.
if env.__CarTuner and type(env.__CarTuner.destroy) == "function" then
	pcall(env.__CarTuner.destroy)
end

local generation = (tonumber(player:GetAttribute("CarTunerGeneration")) or 0) + 1
player:SetAttribute("CarTunerGeneration", generation)

local function isCurrent()
	return player:GetAttribute("CarTunerGeneration") == generation
end

local SENS_ATTR = "CarTunerBaseSensitivity"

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

-- Remove stale copies from earlier executions.
do
	for _, gui in ipairs(playerGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name == "CarTunerHUD" then
			pcall(function()
				gui:Destroy()
			end)
		end
	end
end

local RENDER_NAME = "CarTunerMouseReapply"
local MOTION_NAME = "CarTunerMotion"
pcall(function()
	RunService:UnbindFromRenderStep(RENDER_NAME)
	RunService:UnbindFromRenderStep(MOTION_NAME)
end)

--------------------------------------------------------------------------------
-- Tuner values
--------------------------------------------------------------------------------

local ACCEL_MIN, ACCEL_MAX, ACCEL_STEP = 1, 3, 0.1
local TOP_MIN, TOP_MAX, TOP_STEP = 1, 2, 0.05

local function snap(value, step)
	local scaled = math.floor(value / step + 0.5) * step
	return math.floor(scaled * 1000 + 0.5) / 1000
end

local function clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

local accel = clamp(snap(tonumber(player:GetAttribute("CarTunerAccel")) or 1, ACCEL_STEP), ACCEL_MIN, ACCEL_MAX)
local top = clamp(snap(tonumber(player:GetAttribute("CarTunerTop")) or 1, TOP_STEP), TOP_MIN, TOP_MAX)

local open = false
local alive = true
local baseBehavior = UserInputService.MouseBehavior
local baseIcon = UserInputService.MouseIconEnabled
local baseSensitivity = readSensitivity()
local lockGraceUntil = nil

--------------------------------------------------------------------------------
-- Colors / helpers
--------------------------------------------------------------------------------

local COLORS = {
	panel = Color3.fromRGB(16, 18, 24),
	card = Color3.fromRGB(24, 27, 35),
	cardHi = Color3.fromRGB(31, 35, 45),
	stroke = Color3.fromRGB(53, 59, 72),
	text = Color3.fromRGB(238, 242, 249),
	sub = Color3.fromRGB(142, 152, 168),
	dim = Color3.fromRGB(96, 105, 120),
	mint = Color3.fromRGB(122, 255, 178),
	cyan = Color3.fromRGB(86, 199, 255),
	orange = Color3.fromRGB(255, 178, 72),
	red = Color3.fromRGB(255, 98, 98),
}

local FONT_BOLD = Enum.Font.GothamBold
local FONT_MED = Enum.Font.GothamMedium
local FONT_REG = Enum.Font.Gotham

local function corner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function stroke(parent, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or COLORS.stroke
	s.Thickness = thickness or 1
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function label(parent, text, size, pos, color, font, align)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Text = text
	l.TextSize = size
	l.TextColor3 = color or COLORS.text
	l.Font = font or FONT_REG
	l.TextXAlignment = align or Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Size = UDim2.fromOffset(0, 0) -- replaced below
	l.Position = pos
	l.Parent = parent
	return l
end

local function sizedLabel(parent, text, textSize, x, y, w, h, color, font, align)
	local l = label(parent, text, textSize, UDim2.fromOffset(x, y), color, font, align)
	l.Size = UDim2.fromOffset(w, h)
	return l
end

local function button(parent, text, x, y, w, h, bg, textColor, font)
	local b = Instance.new("TextButton")
	b.AutoButtonColor = false
	b.BackgroundColor3 = bg or COLORS.card
	b.BorderSizePixel = 0
	b.Text = text
	b.TextColor3 = textColor or COLORS.text
	b.Font = font or FONT_BOLD
	b.TextSize = 10
	b.Size = UDim2.fromOffset(w, h)
	b.Position = UDim2.fromOffset(x, y)
	b.Parent = parent
	corner(b, 7)
	stroke(b, COLORS.stroke, 1, 0.3)
	return b
end

--------------------------------------------------------------------------------
-- Motion helpers
--------------------------------------------------------------------------------

local function newSpring(value, frequency, damping)
	return {
		value = value,
		target = value,
		velocity = 0,
		frequency = frequency or 3,
		damping = damping or 0.82,
	}
end

local function stepSpring(spring, dt)
	local omega = 2 * math.pi * spring.frequency
	local k = omega * omega
	local c = 2 * spring.damping * omega
	local steps = math.max(1, math.ceil(dt / (1 / 120)))
	local h = dt / steps
	for _ = 1, steps do
		local force = -k * (spring.value - spring.target) - c * spring.velocity
		spring.velocity += force * h
		spring.value += spring.velocity * h
	end
	if math.abs(spring.velocity) < 0.0008 and math.abs(spring.value - spring.target) < 0.0008 then
		spring.value = spring.target
		spring.velocity = 0
		return true
	end
	return false
end

local function setSpring(spring, value, snapValue)
	spring.target = value
	if snapValue then
		spring.value = value
		spring.velocity = 0
	end
end

-- One tween per property: retargeting cancels the old tween instead of stacking.
local activeTweens = setmetatable({}, { __mode = "k" })

local function tweenProps(object, duration, properties, style, direction)
	if not object or not object.Parent then
		return nil
	end
	local map = activeTweens[object]
	if not map then
		map = {}
		activeTweens[object] = map
	end
	for property in pairs(properties) do
		local running = map[property]
		if running then
			running:Cancel()
			map[property] = nil
		end
	end
	local tween = TweenService:Create(object, TweenInfo.new(
		duration or 0.18,
		style or Enum.EasingStyle.Quad,
		direction or Enum.EasingDirection.Out
	), properties)
	for property in pairs(properties) do
		map[property] = tween
	end
	tween:Play()
	return tween
end

local function tweenIfChanged(object, property, value, duration)
	if object and object[property] ~= value then
		tweenProps(object, duration or 0.2, { [property] = value })
	end
end

local buttonMotions = {}

local function attachButtonMotion(buttonObject, hoverScale, pressScale)
	local scale = Instance.new("UIScale")
	scale.Name = "MotionScale"
	scale.Scale = 1
	scale.Parent = buttonObject

	local motion = {
		hovering = false,
		pressed = false,
		hoverScale = hoverScale or 1.03,
		pressScale = pressScale or 0.965,
		scale = scale,
	}

	local function release()
		if not motion.pressed then
			return
		end
		motion.pressed = false
		if motion.hovering then
			tweenProps(scale, 0.34, { Scale = motion.hoverScale }, Enum.EasingStyle.Back)
		else
			tweenProps(scale, 0.2, { Scale = 1 })
		end
	end
	motion.release = release

	buttonObject.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			motion.pressed = true
			tweenProps(scale, 0.08, { Scale = motion.pressScale })
		end
	end)
	buttonObject.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			release()
		end
	end)
	buttonObject.MouseEnter:Connect(function()
		motion.hovering = true
		if not motion.pressed then
			tweenProps(scale, 0.18, { Scale = motion.hoverScale })
		end
	end)
	buttonObject.MouseLeave:Connect(function()
		motion.hovering = false
		release()
		tweenProps(scale, 0.18, { Scale = 1 })
	end)

	buttonMotions[#buttonMotions + 1] = motion
	return motion
end

local buttonReleaseConn = UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		for _, motion in ipairs(buttonMotions) do
			motion.release()
		end
	end
end)

--------------------------------------------------------------------------------
-- Screen / panel
--------------------------------------------------------------------------------

local screen = Instance.new("ScreenGui")
screen.Name = "CarTunerHUD"
screen.ResetOnSpawn = false
screen.IgnoreGuiInset = true
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screen.DisplayOrder = 2147483000
screen:SetAttribute("CarTunerOwner", player.UserId)
screen.Parent = playerGui

local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)

local savedX = tonumber(player:GetAttribute("CarTunerX"))
local savedY = tonumber(player:GetAttribute("CarTunerY"))
local panelW, panelH = 392, 352
local panelX = savedX or math.floor(viewport.X * 0.5)
local panelY = savedY or math.floor(viewport.Y * 0.42)
panelX = clamp(panelX, panelW / 2 + 8, viewport.X - panelW / 2 - 8)
panelY = clamp(panelY, panelH / 2 + 8, viewport.Y - panelH / 2 - 8)

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromOffset(panelX, panelY)
panel.Size = UDim2.fromOffset(panelW, panelH)
panel.BackgroundColor3 = COLORS.panel
panel.BackgroundTransparency = 0.04
panel.BorderSizePixel = 0
panel.Active = true
panel.Visible = false
panel.ZIndex = 1
panel.Parent = screen

corner(panel, 16)
stroke(panel, COLORS.stroke, 1, 0.15)

local panelScale = Instance.new("UIScale")
panelScale.Name = "MotionScale"
panelScale.Scale = 1
panelScale.Parent = panel

-- The window itself rides on springs. Dragging writes a target; the render
-- loop lets the frame trail, tilt, squash and settle instead of snapping.
-- Packed into one table to keep the main chunk under Luau's 200-register cap.
local panelMotion = {
	x = newSpring(panelX, 11.5, 0.74),
	y = newSpring(panelY, 11.5, 0.74),
	targetX = panelX,
	targetY = panelY,
	intro = newSpring(1, 3.9, 0.76),
	tilt = newSpring(0, 7.5, 0.68),
	lift = newSpring(0, 11, 0.82),
	stretchX = newSpring(0, 13, 0.5),
	stretchY = newSpring(0, 13, 0.5),
	dragging = false,
	dragStartMouse = Vector2.zero,
	dragStartPos = Vector2.zero,
	lastMouse = Vector2.zero,
	lastTime = 0,
	velocity = Vector2.zero,
	stroke = panel:FindFirstChildOfClass("UIStroke"),
}

local gradient = Instance.new("UIGradient")
gradient.Rotation = 105
gradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(21, 24, 32)),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(16, 18, 24)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(13, 15, 20)),
})
gradient.Parent = panel

-- accent strip across the top
local strip = Instance.new("Frame")
strip.Name = "Accent"
strip.Size = UDim2.new(1, -36, 0, 3)
strip.Position = UDim2.fromOffset(18, 12)
strip.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
strip.BorderSizePixel = 0
strip.ZIndex = 3
strip.Parent = panel
corner(strip, 2)

local stripGradient = Instance.new("UIGradient")
stripGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, COLORS.cyan),
	ColorSequenceKeypoint.new(0.5, COLORS.mint),
	ColorSequenceKeypoint.new(1, COLORS.orange),
})
stripGradient.Parent = strip

-- logo
local logo = Instance.new("Frame")
logo.Size = UDim2.fromOffset(34, 34)
logo.Position = UDim2.fromOffset(18, 25)
logo.BackgroundColor3 = Color3.fromRGB(27, 31, 40)
logo.BorderSizePixel = 0
logo.ZIndex = 2
logo.Parent = panel
corner(logo, 10)
stroke(logo, COLORS.stroke, 1, 0.2)

local logoText = Instance.new("TextLabel")
logoText.BackgroundTransparency = 1
logoText.Text = "NG"
logoText.TextSize = 13
logoText.Font = Enum.Font.GothamBlack
logoText.TextColor3 = COLORS.mint
logoText.Size = UDim2.fromScale(1, 1)
logoText.ZIndex = 3
logoText.Parent = logo

local title = sizedLabel(panel, "CAR TUNER", 18, 62, 21, 220, 20, COLORS.text, FONT_BOLD)
title.ZIndex = 3
local subtitle = sizedLabel(panel, "LIVE PERFORMANCE  //  CLIENT SIDE", 9, 62, 42, 250, 14, COLORS.dim, FONT_MED)
subtitle.ZIndex = 3

-- drag handle over the header
local drag = Instance.new("TextButton")
drag.Name = "Drag"
drag.BackgroundTransparency = 1
drag.Text = ""
drag.AutoButtonColor = false
drag.Size = UDim2.new(1, 0, 0, 68)
drag.Position = UDim2.fromOffset(0, 0)
drag.ZIndex = 4
drag.Parent = panel

-- close button
local closeButton = button(panel, "×", panelW - 46, 22, 28, 28, COLORS.card, COLORS.sub, FONT_BOLD)
closeButton.TextSize = 16
closeButton.ZIndex = 6
closeButton:FindFirstChildOfClass("UIStroke").Transparency = 0.45
attachButtonMotion(closeButton, 1.06, 0.94)
closeButton.MouseEnter:Connect(function()
	tweenProps(closeButton, 0.16, { TextColor3 = COLORS.red })
end)
closeButton.MouseLeave:Connect(function()
	tweenProps(closeButton, 0.18, { TextColor3 = COLORS.sub })
end)

-- status card
local statusCard = Instance.new("Frame")
statusCard.Size = UDim2.new(1, -36, 0, 50)
statusCard.Position = UDim2.fromOffset(18, 74)
statusCard.BackgroundColor3 = COLORS.card
statusCard.BackgroundTransparency = 0.12
statusCard.BorderSizePixel = 0
statusCard.ZIndex = 1
statusCard.Parent = panel
corner(statusCard, 10)
stroke(statusCard, COLORS.stroke, 1, 0.5)

local carCaption = sizedLabel(statusCard, "CURRENT CAR", 8, 12, 4, 140, 12, COLORS.dim, FONT_BOLD)
carCaption.ZIndex = 2
local carName = sizedLabel(statusCard, "NO ACTIVE CAR", 13, 12, 17, 230, 17, COLORS.text, FONT_BOLD)
carName.ZIndex = 2
carName.TextTruncate = Enum.TextTruncate.AtEnd
local carHint = sizedLabel(statusCard, "get in a car and press F", 9, 12, 33, 240, 12, COLORS.sub, FONT_REG)
carHint.ZIndex = 2

local speedValue = sizedLabel(statusCard, "0", 26, 236, 6, 64, 30, COLORS.text, Enum.Font.GothamBlack, Enum.TextXAlignment.Right)
speedValue.ZIndex = 2
local speedUnit = sizedLabel(statusCard, "MPH", 9, 302, 18, 30, 12, COLORS.sub, FONT_BOLD)
speedUnit.ZIndex = 2

local speedSpring = newSpring(0, 8, 0.88)
local speedTarget = 0
local speedHasCar = false

--------------------------------------------------------------------------------
-- Sliders
--------------------------------------------------------------------------------

local sliderRefs = {}

-- Forward declarations: the sliders are built before the committing setters,
-- but their click handlers must call those setters (not assign raw locals).
local setAccel, setTop

local function makeSlider(y, caption, accentColor, minValue, maxValue, step, getValue, setValue)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, -36, 0, 62)
	row.Position = UDim2.fromOffset(18, y)
	row.BackgroundTransparency = 1
	row.ZIndex = 1
	row.Parent = panel

	local name = sizedLabel(row, caption, 10, 0, 0, 220, 14, COLORS.sub, FONT_BOLD)
	name.ZIndex = 2

	local valueLabel = sizedLabel(row, "", 13, 236, 0, 120, 14, accentColor, FONT_BOLD, Enum.TextXAlignment.Right)
	valueLabel.ZIndex = 2

	local track = Instance.new("TextButton")
	track.AutoButtonColor = false
	track.BackgroundTransparency = 1
	track.Text = ""
	track.Size = UDim2.new(1, 0, 0, 28)
	track.Position = UDim2.fromOffset(0, 22)
	track.ZIndex = 3
	track.Parent = row

	local base = Instance.new("Frame")
	base.Size = UDim2.new(1, 0, 0, 12)
	base.Position = UDim2.new(0, 0, 0.5, 0)
	base.AnchorPoint = Vector2.new(0, 0.5)
	base.BackgroundColor3 = COLORS.cardHi
	base.BorderSizePixel = 0
	base.ZIndex = 1
	base.Parent = track
	corner(base, 6)
	stroke(base, COLORS.stroke, 1, 0.6)

	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(0, 0, 1, 0)
	fill.BackgroundColor3 = accentColor
	fill.BorderSizePixel = 0
	fill.ZIndex = 2
	fill.Parent = base
	corner(fill, 6)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(16, 16)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.new(0, 0, 0.5, 0)
	knob.BackgroundColor3 = Color3.fromRGB(245, 248, 252)
	knob.BorderSizePixel = 0
	knob.ZIndex = 4
	knob.Parent = track
	corner(knob, 8)
	stroke(knob, accentColor, 2, 0)

	local knobMotion = Instance.new("UIScale")
	knobMotion.Name = "MotionScale"
	knobMotion.Scale = 1
	knobMotion.Parent = knob

	local positionSpring = newSpring(0, 5.5, 0.78)
	local knobSpring = newSpring(1, 12, 0.8)
	local lastLabel = nil
	local lastKnobScale = 1

	local function formatValue(value)
		return string.format(step >= 0.1 and "%.1fx" or "%.2fx", value)
	end

	local function applyVisual(force)
		local alpha = clamp(positionSpring.value, 0, 1)
		fill.Size = UDim2.new(alpha, 0, 1, 0)
		knob.Position = UDim2.new(alpha, 0, 0.5, 0)
		local text = formatValue(minValue + (maxValue - minValue) * alpha)
		if force or text ~= lastLabel then
			lastLabel = text
			valueLabel.Text = text
		end
		if force or math.abs(knobSpring.value - lastKnobScale) > 0.002 then
			lastKnobScale = knobSpring.value
			knobMotion.Scale = knobSpring.value
		end
	end

	local function paint(value, instant)
		local alpha = clamp((value - minValue) / (maxValue - minValue), 0, 1)
		positionSpring.target = alpha
		if instant then
			positionSpring.value = alpha
			positionSpring.velocity = 0
			applyVisual(true)
		end
	end

	local function updateMotion(dt)
		local positionRest = stepSpring(positionSpring, dt)
		local knobRest = stepSpring(knobSpring, dt)
		if not positionRest or not knobRest then
			applyVisual(false)
		end
	end

	local function valueFromMouse()
		local abs = track.AbsolutePosition
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return getValue()
		end
		local mouseX = UserInputService:GetMouseLocation().X
		local alpha = clamp((mouseX - abs.X) / width, 0, 1)
		local raw = minValue + (maxValue - minValue) * alpha
		return clamp(snap(raw, step), minValue, maxValue)
	end

	local dragging = false
	local hovering = false
	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			knobSpring.target = 1.22
			setValue(valueFromMouse())
		end
	end)

	track.MouseEnter:Connect(function()
		hovering = true
		knobSpring.target = dragging and 1.22 or 1.14
	end)
	track.MouseLeave:Connect(function()
		hovering = false
		knobSpring.target = dragging and 1.22 or 1
	end)

	sliderRefs[#sliderRefs + 1] = {
		paint = paint,
		valueFromMouse = valueFromMouse,
		isDragging = function()
			return dragging
		end,
		stopDrag = function()
			dragging = false
			knobSpring.target = hovering and 1.14 or 1
		end,
		track = track,
		setValue = setValue,
		updateMotion = updateMotion,
	}

	paint(getValue(), true)
	return {
		paint = paint,
		updateMotion = updateMotion,
	}
end

local accelSlider = makeSlider(136, "ACCELERATION", COLORS.cyan, ACCEL_MIN, ACCEL_MAX, ACCEL_STEP, function()
	return accel
end, function(v)
	setAccel(v)
end)

local topSlider = makeSlider(200, "TOP SPEED", COLORS.orange, TOP_MIN, TOP_MAX, TOP_STEP, function()
	return top
end, function(v)
	setTop(v)
end)

--------------------------------------------------------------------------------
-- Presets / footer
--------------------------------------------------------------------------------

local presetRow = Instance.new("Frame")
presetRow.Size = UDim2.new(1, -36, 0, 30)
presetRow.Position = UDim2.fromOffset(18, 268)
presetRow.BackgroundTransparency = 1
presetRow.ZIndex = 1
presetRow.Parent = panel

local presets = {
	{ name = "STOCK", accel = 1.0, top = 1.0 },
	{ name = "SPORT", accel = 1.6, top = 1.15 },
	{ name = "MAX", accel = 3.0, top = 2.0 },
}

local presetButtons = {}
for i, preset in ipairs(presets) do
	local b = button(presetRow, preset.name, (i - 1) * 119, 0, 111, 30, COLORS.card, COLORS.sub, FONT_BOLD)
	b.TextSize = 11
	b.ZIndex = 2
	attachButtonMotion(b, 1.025, 0.97)
	b.MouseEnter:Connect(function()
		tweenProps(b, 0.16, { BackgroundColor3 = COLORS.cardHi })
	end)
	b.MouseLeave:Connect(function()
		tweenProps(b, 0.2, {
			BackgroundColor3 = b:GetAttribute("Active") and COLORS.cardHi or COLORS.card,
		})
	end)
	presetButtons[i] = b
end

local footerLine = sizedLabel(panel, "N   CLOSE + LOCK MOUSE", 9, 18, 312, 230, 20, COLORS.dim, FONT_MED)
footerLine.ZIndex = 2

local resetButton = button(panel, "RESET", panelW - 90, 310, 72, 24, COLORS.card, COLORS.red, FONT_BOLD)
resetButton.TextSize = 10
resetButton.ZIndex = 3
attachButtonMotion(resetButton, 1.035, 0.955)
resetButton.MouseEnter:Connect(function()
	tweenProps(resetButton, 0.16, { BackgroundColor3 = Color3.fromRGB(44, 28, 32) })
end)
resetButton.MouseLeave:Connect(function()
	tweenProps(resetButton, 0.2, { BackgroundColor3 = COLORS.card })
end)

--------------------------------------------------------------------------------
-- Chip (closed state)
--------------------------------------------------------------------------------

local chip = Instance.new("TextButton")
chip.Name = "Chip"
chip.AutoButtonColor = false
chip.Size = UDim2.fromOffset(190, 28)
chip.Position = UDim2.new(0, 16, 0, 0)
chip.BackgroundColor3 = COLORS.panel
chip.BackgroundTransparency = 0.08
chip.BorderSizePixel = 0
chip.Text = "TUNER  STOCK  [N]"
chip.TextColor3 = COLORS.sub
chip.Font = FONT_BOLD
chip.TextSize = 11
chip.ZIndex = 2
chip.Parent = screen
corner(chip, 8)
stroke(chip, COLORS.stroke, 1, 0.35)
attachButtonMotion(chip, 1.025, 0.97)
chip.MouseEnter:Connect(function()
	tweenProps(chip, 0.18, { BackgroundColor3 = Color3.fromRGB(23, 26, 34) })
end)
chip.MouseLeave:Connect(function()
	tweenProps(chip, 0.2, { BackgroundColor3 = COLORS.panel })
end)

local chipDot = Instance.new("Frame")
chipDot.Size = UDim2.fromOffset(6, 6)
chipDot.Position = UDim2.fromOffset(10, 11)
chipDot.BackgroundColor3 = COLORS.mint
chipDot.BorderSizePixel = 0
chipDot.ZIndex = 3
chipDot.Parent = chip
corner(chipDot, 3)

-- keep the chip clear of the minimap / top-left menu stack
local function placeChip()
	local y = math.floor(viewport.Y * 0.5) - 14
	chip.Position = UDim2.fromOffset(16, y)
end
placeChip()

--------------------------------------------------------------------------------
-- Specs side-card
--------------------------------------------------------------------------------

local SpecsW, SpecsH, SpecsGap = 196, 352, 8

local specsVisible = player:GetAttribute("CarTunerSpecs")
if type(specsVisible) ~= "boolean" then
	specsVisible = true
end

local specsCard = Instance.new("Frame")
specsCard.Name = "SpecCard"
specsCard.AnchorPoint = Vector2.new(0.5, 0.5)
specsCard.Position = UDim2.fromOffset(panelX + panelW / 2 + SpecsGap + SpecsW / 2, panelY)
specsCard.Size = UDim2.fromOffset(SpecsW, SpecsH)
specsCard.BackgroundColor3 = COLORS.panel
specsCard.BackgroundTransparency = 0.04
specsCard.BorderSizePixel = 0
specsCard.Visible = false
specsCard.Active = true
specsCard.ZIndex = 1
specsCard.Parent = screen
corner(specsCard, 16)
stroke(specsCard, COLORS.stroke, 1, 0.15)

local specsCardScale = Instance.new("UIScale")
specsCardScale.Name = "MotionScale"
specsCardScale.Scale = 1
specsCardScale.Parent = specsCard

local specsGradient = Instance.new("UIGradient")
specsGradient.Rotation = 105
specsGradient.Color = gradient.Color
specsGradient.Parent = specsCard

local specsStrip = Instance.new("Frame")
specsStrip.Size = UDim2.new(1, -24, 0, 3)
specsStrip.Position = UDim2.fromOffset(12, 12)
specsStrip.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
specsStrip.BorderSizePixel = 0
specsStrip.ZIndex = 3
specsStrip.Parent = specsCard
corner(specsStrip, 2)

local specsStripGradient = Instance.new("UIGradient")
specsStripGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, COLORS.mint),
	ColorSequenceKeypoint.new(1, COLORS.cyan),
})
specsStripGradient.Parent = specsStrip

local specTitle = sizedLabel(specsCard, "SPEC SHEET", 12, 12, 22, 100, 16, COLORS.text, FONT_BOLD)
specTitle.ZIndex = 3
local specClass = sizedLabel(specsCard, "", 8, 92, 25, 92, 12, COLORS.mint, FONT_BOLD, Enum.TextXAlignment.Right)
specClass.ZIndex = 3

local pictureFrame = Instance.new("Frame")
pictureFrame.Size = UDim2.new(1, -24, 0, 92)
pictureFrame.Position = UDim2.fromOffset(12, 40)
pictureFrame.BackgroundColor3 = COLORS.card
pictureFrame.BackgroundTransparency = 0.1
pictureFrame.BorderSizePixel = 0
pictureFrame.ClipsDescendants = true
pictureFrame.ZIndex = 1
pictureFrame.Parent = specsCard
corner(pictureFrame, 10)
stroke(pictureFrame, COLORS.stroke, 1, 0.5)

local picture = Instance.new("ImageLabel")
picture.Name = "Picture"
picture.Size = UDim2.fromScale(1, 1)
picture.BackgroundTransparency = 1
picture.Image = ""
picture.ScaleType = Enum.ScaleType.Fit
picture.ZIndex = 2
picture.Parent = pictureFrame

local picturePlaceholder = sizedLabel(pictureFrame, "NO PREVIEW", 8, 0, 0, 172, 92, COLORS.dim, FONT_BOLD, Enum.TextXAlignment.Center)
picturePlaceholder.ZIndex = 2

local specName = sizedLabel(specsCard, "NO ACTIVE CAR", 13, 12, 135, 172, 16, COLORS.text, FONT_BOLD)
specName.ZIndex = 2
specName.TextTruncate = Enum.TextTruncate.AtEnd

local specMeta = sizedLabel(specsCard, "get in a car to see its spec", 8, 12, 152, 172, 11, COLORS.sub, FONT_MED)
specMeta.ZIndex = 2
specMeta.TextTruncate = Enum.TextTruncate.AtEnd

local specDivider = Instance.new("Frame")
specDivider.Size = UDim2.new(1, -24, 0, 1)
specDivider.Position = UDim2.fromOffset(12, 170)
specDivider.BackgroundColor3 = COLORS.stroke
specDivider.BackgroundTransparency = 0.35
specDivider.BorderSizePixel = 0
specDivider.ZIndex = 2
specDivider.Parent = specsCard

-- live stat rows: big tuned value on the right, stock value underneath
local specRows = {}
local specRowDefs = {
	{ label = "0–60 MPH", y = 178, accent = COLORS.cyan },
	{ label = "TOP SPEED", y = 230, accent = COLORS.orange },
	{ label = "POWER", y = 282, accent = COLORS.mint },
}
for i, def in ipairs(specRowDefs) do
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, -24, 0, 50)
	row.Position = UDim2.fromOffset(12, def.y)
	row.BackgroundTransparency = 1
	row.ZIndex = 2
	row.Parent = specsCard

	local caption = sizedLabel(row, def.label, 8, 0, 0, 100, 12, COLORS.dim, FONT_BOLD)
	caption.ZIndex = 2
	local value = sizedLabel(row, "—", 18, 44, 8, 128, 24, def.accent, Enum.Font.GothamBlack, Enum.TextXAlignment.Right)
	value.ZIndex = 2
	local stock = sizedLabel(row, "STOCK —", 8, 0, 28, 132, 12, COLORS.sub, FONT_MED)
	stock.ZIndex = 2
	specRows[i] = { row = row, value = value, sub = stock }
end

local specFootnote = sizedLabel(specsCard, "ESTIMATED FROM CURRENT TUNE", 7, 12, 336, 172, 10, COLORS.dim, FONT_MED)
specFootnote.ZIndex = 2

-- header toggle (where the old LIVE indicator sat)
local specsButton = button(panel, "", 258, 24, 80, 22, COLORS.card, COLORS.sub, FONT_BOLD)
specsButton.TextSize = 9
specsButton.ZIndex = 7
specsButton:FindFirstChildOfClass("UIStroke").Transparency = 0.45
attachButtonMotion(specsButton, 1.03, 0.965)

local specsButtonDot = Instance.new("Frame")
specsButtonDot.Size = UDim2.fromOffset(6, 6)
specsButtonDot.Position = UDim2.fromOffset(13, 8)
specsButtonDot.BackgroundColor3 = COLORS.mint
specsButtonDot.BorderSizePixel = 0
specsButtonDot.ZIndex = 8
specsButtonDot.Parent = specsButton
corner(specsButtonDot, 3)

local specsButtonText = sizedLabel(specsButton, "SPECS", 9, 24, 4, 44, 14, COLORS.text, FONT_BOLD)
specsButtonText.ZIndex = 8

specsButton.MouseEnter:Connect(function()
	tweenProps(specsButton, 0.16, { BackgroundColor3 = COLORS.cardHi })
end)
specsButton.MouseLeave:Connect(function()
	tweenProps(specsButton, 0.2, { BackgroundColor3 = COLORS.card })
end)

-- Motion state for the docked card: one spring drives slide + fade + stagger.
local SPECS_SLIDE = 64
local specsSpring = newSpring(0, 2.8, 0.72)
local specsRestX = specsCard.Position.X.Offset
local specsRestY = specsCard.Position.Y.Offset
local specsSlideDir = 1
local lastSpecsAlpha = -1
local lastSpecsScale = -1
local lastRevealP = -1

local function collectFadeItems(root, skip)
	local items = {}
	local function add(object)
		local item = { object = object, bg = object.BackgroundTransparency }
		if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
			item.text = object.TextTransparency
		end
		if object:IsA("ImageLabel") or object:IsA("ImageButton") then
			item.image = object.ImageTransparency
		end
		local uiStroke = object:FindFirstChildOfClass("UIStroke")
		if uiStroke then
			item.stroke = uiStroke
			item.strokeBase = uiStroke.Transparency
		end
		items[#items + 1] = item
	end
	add(root)
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("GuiObject") and (not skip or (descendant ~= skip and not descendant:IsDescendantOf(skip))) then
			add(descendant)
		end
	end
	return items
end

local function applyFade(items, alpha)
	alpha = clamp(alpha, 0, 1)
	for _, item in ipairs(items) do
		local object = item.object
		local background = 1 - (1 - item.bg) * alpha
		if math.abs(object.BackgroundTransparency - background) > 0.002 then
			object.BackgroundTransparency = background
		end
		if item.text then
			local text = 1 - (1 - item.text) * alpha
			if math.abs(object.TextTransparency - text) > 0.002 then
				object.TextTransparency = text
			end
		end
		if item.image then
			local image = 1 - (1 - item.image) * alpha
			if math.abs(object.ImageTransparency - image) > 0.002 then
				object.ImageTransparency = image
			end
		end
		if item.stroke then
			local strokeAlpha = 1 - (1 - item.strokeBase) * alpha
			if math.abs(item.stroke.Transparency - strokeAlpha) > 0.002 then
				item.stroke.Transparency = strokeAlpha
			end
		end
	end
end

local panelFadeItems = collectFadeItems(panel)
local cardFadeItems = collectFadeItems(specsCard)
local chipFadeItems = collectFadeItems(chip)
local chipSpring = newSpring(1, 8, 0.9)
local lastChipAlpha = 1

local function applyChipAlpha(alpha, force)
	alpha = clamp(alpha, 0, 1)
	if force or math.abs(alpha - lastChipAlpha) > 0.002 then
		lastChipAlpha = alpha
		applyFade(chipFadeItems, alpha)
	end
end

local specRevealGroups = {}
local function registerReveal(delay, objects)
	local entries = {}
	for _, object in ipairs(objects) do
		entries[#entries + 1] = { object = object, base = object.Position }
	end
	specRevealGroups[#specRevealGroups + 1] = { delay = delay, entries = entries }
end
registerReveal(0.02, { pictureFrame })
registerReveal(0.09, { specName, specMeta })
registerReveal(0.15, { specRows[1].row })
registerReveal(0.21, { specRows[2].row })
registerReveal(0.27, { specRows[3].row })
registerReveal(0.33, { specDivider, specFootnote })

local function applyReveal(p, force)
	if not force and math.abs(p - lastRevealP) < 0.0015 then
		return
	end
	lastRevealP = p
	for _, group in ipairs(specRevealGroups) do
		local progress = clamp((p - group.delay) / (1 - group.delay), 0, 1)
		progress = progress * progress * (3 - 2 * progress)
		local offset = (1 - progress) * 8
		for _, entry in ipairs(group.entries) do
			local base = entry.base
			entry.object.Position = UDim2.new(base.X.Scale, base.X.Offset, base.Y.Scale, base.Y.Offset + offset)
		end
	end
end

--------------------------------------------------------------------------------
-- Assist state (declared early so the side-card placement can respect it)
--------------------------------------------------------------------------------

local assistOpen = player:GetAttribute("CarTunerAssist") == true
local autoRepair = player:GetAttribute("CarTunerAutoRepair")
if type(autoRepair) ~= "boolean" then
	autoRepair = true
end
local skyLevel = player:GetAttribute("CarTunerSkyLevel")
if type(skyLevel) ~= "boolean" then
	skyLevel = true
end
local autoFlip = player:GetAttribute("CarTunerAutoFlip") == true
local skyMin = tonumber(player:GetAttribute("CarTunerSkyMin")) or 20
skyMin = clamp(skyMin, 8, 60)

local repairIssues = 0
local repairLastAttempt = 0
local repairingUntil = 0
local assistQueued = false

local function computeSpecsRest()
	local centerX = panel.Position.X.Offset
	local centerY = panel.Position.Y.Offset
	local half = SpecsW / 2
	local rightX = centerX + panelW / 2 + SpecsGap + half
	local leftX = centerX - panelW / 2 - SpecsGap - half
	local x
	if rightX + half <= viewport.X - 8 then
		x = rightX
	elseif leftX - half >= 8 and not assistOpen then
		x = leftX
	else
		x = clamp(rightX, half + 8, math.max(half + 8, viewport.X - half - 8))
	end
	local minY = SpecsH / 2 + 8
	local maxY = math.max(minY, viewport.Y - SpecsH / 2 - 8)
	specsSlideDir = x >= centerX and 1 or -1
	specsRestX = x
	specsRestY = clamp(centerY, minY, maxY)
end

local function applySpecsMotion(force)
	local progress = specsSpring.value
	local visiblePart = clamp(progress, 0, 1)
	specsCard.Position = UDim2.fromOffset(
		specsRestX + (1 - progress) * SPECS_SLIDE * specsSlideDir,
		specsRestY
	)
	local scale = 0.978 + 0.022 * visiblePart
	if force or math.abs(scale - lastSpecsScale) > 0.0005 then
		lastSpecsScale = scale
		specsCardScale.Scale = scale
	end
	if force or math.abs(visiblePart - lastSpecsAlpha) > 0.002 then
		lastSpecsAlpha = visiblePart
		applyFade(cardFadeItems, visiblePart)
	end
	applyReveal(progress, force)
end

local function updateSpecsPosition()
	if not alive then
		return
	end
	computeSpecsRest()
	applySpecsMotion(false)
end

local function paintSpecsToggle()
	tweenProps(specsButtonDot, 0.22, { BackgroundColor3 = specsVisible and COLORS.mint or COLORS.dim })
	tweenProps(specsButtonText, 0.22, { TextColor3 = specsVisible and COLORS.text or COLORS.sub })
	specsButton:SetAttribute("Active", specsVisible)
	screen:SetAttribute("Specs", specsVisible)
end

local function refreshSpecsVisibility()
	paintSpecsToggle()
	computeSpecsRest()
	if open and specsVisible then
		if not specsCard.Visible then
			specsCard.Visible = true
			specsSpring.value = 0
			specsSpring.velocity = 0
			lastSpecsAlpha = -1
			lastSpecsScale = -1
			lastRevealP = -1
			applySpecsMotion(true)
		end
		specsSpring.target = 1
		screen:SetAttribute("SpecsCardVisible", true)
	else
		specsSpring.target = 0
		if not specsCard.Visible then
			screen:SetAttribute("SpecsCardVisible", false)
		end
	end
end

--------------------------------------------------------------------------------
-- Assist side-card (left of the tuner)
--
-- Built inside its own function so its many widget locals do not eat into the
-- main chunk's 200-register budget. Only the small control table escapes.
--------------------------------------------------------------------------------

local function buildAssist()

local AssistW, AssistH, AssistGap = 208, 352, 8
local assistMinCenterX = AssistW + AssistGap + panelW / 2 + 12

local assistCard = Instance.new("Frame")
assistCard.Name = "AssistCard"
assistCard.AnchorPoint = Vector2.new(0.5, 0.5)
assistCard.Position = UDim2.fromOffset(panelX - panelW / 2 - AssistGap - AssistW / 2, panelY)
assistCard.Size = UDim2.fromOffset(AssistW, AssistH)
assistCard.BackgroundColor3 = COLORS.panel
assistCard.BackgroundTransparency = 0.04
assistCard.BorderSizePixel = 0
assistCard.Visible = false
assistCard.Active = true
assistCard.ZIndex = 0
assistCard.Parent = screen
corner(assistCard, 16)
stroke(assistCard, COLORS.stroke, 1, 0.15)

local assistScale = Instance.new("UIScale")
assistScale.Name = "MotionScale"
assistScale.Scale = 1
assistScale.Parent = assistCard

local assistGradient = Instance.new("UIGradient")
assistGradient.Rotation = 105
assistGradient.Color = gradient.Color
assistGradient.Parent = assistCard

local assistStrip = Instance.new("Frame")
assistStrip.Size = UDim2.new(1, -24, 0, 3)
assistStrip.Position = UDim2.fromOffset(12, 12)
assistStrip.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
assistStrip.BorderSizePixel = 0
assistStrip.ZIndex = 3
assistStrip.Parent = assistCard
corner(assistStrip, 2)

local assistStripGradient = Instance.new("UIGradient")
assistStripGradient.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, COLORS.mint),
	ColorSequenceKeypoint.new(1, COLORS.cyan),
})
assistStripGradient.Parent = assistStrip

local assistHeaderDot = Instance.new("Frame")
assistHeaderDot.Size = UDim2.fromOffset(6, 6)
assistHeaderDot.Position = UDim2.fromOffset(16, 25)
assistHeaderDot.BackgroundColor3 = COLORS.mint
assistHeaderDot.BorderSizePixel = 0
assistHeaderDot.ZIndex = 3
assistHeaderDot.Parent = assistCard
corner(assistHeaderDot, 3)

local assistTitle = sizedLabel(assistCard, "DRIVE ASSIST", 12, 28, 17, 124, 16, COLORS.text, FONT_BOLD)
assistTitle.ZIndex = 3
local assistSubtitle = sizedLabel(assistCard, "CLIENT SIDE HELPERS", 7, 28, 33, 124, 11, COLORS.dim, FONT_MED)
assistSubtitle.ZIndex = 3

local assistBadge = Instance.new("Frame")
assistBadge.Size = UDim2.fromOffset(46, 18)
assistBadge.Position = UDim2.fromOffset(150, 22)
assistBadge.BackgroundColor3 = COLORS.card
assistBadge.BackgroundTransparency = 0.2
assistBadge.BorderSizePixel = 0
assistBadge.ZIndex = 3
assistBadge.Parent = assistCard
corner(assistBadge, 9)
stroke(assistBadge, COLORS.stroke, 1, 0.55)

local assistBadgeText = sizedLabel(assistBadge, "0 ON", 7, 0, 0, 46, 18, COLORS.dim, FONT_BOLD, Enum.TextXAlignment.Center)
assistBadgeText.ZIndex = 4

local pagesHost = Instance.new("Frame")
pagesHost.Name = "Pages"
pagesHost.Size = UDim2.fromOffset(184, 214)
pagesHost.Position = UDim2.fromOffset(12, 88)
pagesHost.BackgroundTransparency = 1
pagesHost.ZIndex = 2
pagesHost.Parent = assistCard

local function makePage(name)
	local page = Instance.new("Frame")
	page.Name = name
	page.Size = UDim2.fromScale(1, 1)
	page.BackgroundTransparency = 1
	page.ZIndex = 2
	page.Visible = false
	page.Parent = pagesHost
	return page
end

local autoPage = makePage("AutoPage")
local airPage = makePage("AirPage")
local bodyPage = makePage("BodyPage")

-- Toggle rows --------------------------------------------------------------

local setAutoRepair, setSkyLevel, setAutoFlip, setSkyMin

local function makeToggle(parent, y, titleText, subText, initial, onChanged)
	local row = Instance.new("TextButton")
	row.AutoButtonColor = false
	row.BackgroundColor3 = COLORS.card
	row.BackgroundTransparency = 0.35
	row.BorderSizePixel = 0
	row.Size = UDim2.new(1, 0, 0, 44)
	row.Position = UDim2.fromOffset(0, y)
	row.Text = ""
	row.ZIndex = 2
	row.Parent = parent
	corner(row, 9)
	local rowStroke = stroke(row, COLORS.stroke, 1, 0.55)

	local accent = Instance.new("Frame")
	accent.Size = UDim2.fromOffset(2, 20)
	accent.Position = UDim2.fromOffset(1, 12)
	accent.BackgroundColor3 = COLORS.stroke
	accent.BorderSizePixel = 0
	accent.ZIndex = 3
	accent.Parent = row
	corner(accent, 1)

	local rowTitle = sizedLabel(row, titleText, 9, 10, 7, 128, 12, COLORS.text, FONT_BOLD)
	rowTitle.ZIndex = 3
	local rowSub = sizedLabel(row, subText, 7, 10, 21, 132, 11, COLORS.sub, FONT_MED)
	rowSub.ZIndex = 3
	rowSub.TextTruncate = Enum.TextTruncate.AtEnd

	local track = Instance.new("Frame")
	track.Size = UDim2.fromOffset(30, 16)
	track.Position = UDim2.fromOffset(146, 14)
	track.BackgroundColor3 = COLORS.cardHi
	track.BorderSizePixel = 0
	track.ZIndex = 3
	track.Parent = row
	corner(track, 8)
	local trackStroke = stroke(track, COLORS.stroke, 1, 0.35)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(12, 12)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.new(0, 8, 0.5, 0)
	knob.BackgroundColor3 = COLORS.sub
	knob.BorderSizePixel = 0
	knob.ZIndex = 4
	knob.Parent = track
	corner(knob, 6)

	local on = initial == true
	local function apply(onValue, instant)
		on = onValue == true
		local knobX = on and 22 or 8
		local knobColor = on and COLORS.mint or COLORS.sub
		local trackColor = on and Color3.fromRGB(29, 58, 45) or COLORS.cardHi
		local trackLine = on and COLORS.mint or COLORS.stroke
		local accentColor = on and COLORS.mint or COLORS.stroke
		local rowLine = on and Color3.fromRGB(60, 96, 78) or COLORS.stroke
		if instant then
			knob.Position = UDim2.new(0, knobX, 0.5, 0)
			knob.BackgroundColor3 = knobColor
			track.BackgroundColor3 = trackColor
			trackStroke.Color = trackLine
			accent.BackgroundColor3 = accentColor
			rowStroke.Color = rowLine
		else
			tweenProps(knob, 0.34, { Position = UDim2.new(0, knobX, 0.5, 0), BackgroundColor3 = knobColor }, Enum.EasingStyle.Back)
			tweenProps(track, 0.24, { BackgroundColor3 = trackColor }, Enum.EasingStyle.Cubic)
			tweenProps(trackStroke, 0.24, { Color = trackLine }, Enum.EasingStyle.Cubic)
			tweenProps(accent, 0.24, { BackgroundColor3 = accentColor }, Enum.EasingStyle.Cubic)
			tweenProps(rowStroke, 0.24, { Color = rowLine }, Enum.EasingStyle.Cubic)
		end
	end

	row.MouseEnter:Connect(function()
		tweenProps(row, 0.18, { BackgroundColor3 = COLORS.cardHi })
	end)
	row.MouseLeave:Connect(function()
		tweenProps(row, 0.2, { BackgroundColor3 = COLORS.card })
	end)
	row.Activated:Connect(function()
		apply(not on, false)
		if onChanged then
			onChanged(on)
		end
	end)

	apply(initial == true, true)
	return {
		paint = function(value)
			apply(value, false)
		end,
		get = function()
			return on
		end,
	}
end

-- Compact slider (used for the sky trigger height) -------------------------

local function makeMiniSlider(parent, y, captionText, minValue, maxValue, stepValue, getValue, setValue, formatValue)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 44)
	row.Position = UDim2.fromOffset(0, y)
	row.BackgroundTransparency = 1
	row.ZIndex = 2
	row.Parent = parent

	local caption = sizedLabel(row, captionText, 8, 0, 0, 120, 12, COLORS.sub, FONT_BOLD)
	caption.ZIndex = 3
	local valueLabel = sizedLabel(row, "", 9, 104, 0, 80, 12, COLORS.mint, FONT_BOLD, Enum.TextXAlignment.Right)
	valueLabel.ZIndex = 3

	local track = Instance.new("TextButton")
	track.AutoButtonColor = false
	track.BackgroundTransparency = 1
	track.Text = ""
	track.Size = UDim2.new(1, 0, 0, 24)
	track.Position = UDim2.fromOffset(0, 14)
	track.ZIndex = 4
	track.Parent = row

	local base = Instance.new("Frame")
	base.Size = UDim2.new(1, 0, 0, 4)
	base.Position = UDim2.new(0, 0, 0.5, 0)
	base.AnchorPoint = Vector2.new(0, 0.5)
	base.BackgroundColor3 = COLORS.cardHi
	base.BorderSizePixel = 0
	base.ZIndex = 1
	base.Parent = track
	corner(base, 2)
	stroke(base, COLORS.stroke, 1, 0.6)

	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(0, 0, 1, 0)
	fill.BackgroundColor3 = COLORS.mint
	fill.BorderSizePixel = 0
	fill.ZIndex = 2
	fill.Parent = base
	corner(fill, 2)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(10, 10)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.new(0, 0, 0.5, 0)
	knob.BackgroundColor3 = Color3.fromRGB(245, 248, 252)
	knob.BorderSizePixel = 0
	knob.ZIndex = 4
	knob.Parent = track
	corner(knob, 5)
	stroke(knob, COLORS.mint, 1, 0)

	local positionSpring = newSpring(0, 8, 0.86)
	local dragging = false
	local lastLabel = nil

	local function applyVisual(force)
		local alpha = clamp(positionSpring.value, 0, 1)
		fill.Size = UDim2.new(alpha, 0, 1, 0)
		knob.Position = UDim2.new(alpha, 0, 0.5, 0)
		local text = formatValue(minValue + (maxValue - minValue) * alpha)
		if force or text ~= lastLabel then
			lastLabel = text
			valueLabel.Text = text
		end
	end

	local function paint(value, instant)
		local alpha = clamp((value - minValue) / (maxValue - minValue), 0, 1)
		positionSpring.target = alpha
		if instant then
			positionSpring.value = alpha
			positionSpring.velocity = 0
			applyVisual(true)
		end
	end

	local function valueFromMouse()
		local abs = track.AbsolutePosition
		local width = track.AbsoluteSize.X
		if width <= 0 then
			return getValue()
		end
		local mouseX = UserInputService:GetMouseLocation().X
		local alpha = clamp((mouseX - abs.X) / width, 0, 1)
		return clamp(snap(minValue + (maxValue - minValue) * alpha, stepValue), minValue, maxValue)
	end

	local function updateMotion(dt)
		local atRest = stepSpring(positionSpring, dt)
		if not atRest then
			applyVisual(false)
		end
	end

	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			setValue(valueFromMouse())
		end
	end)
	track.MouseEnter:Connect(function()
		tweenProps(knob, 0.18, { Size = UDim2.fromOffset(12, 12) })
	end)
	track.MouseLeave:Connect(function()
		if not dragging then
			tweenProps(knob, 0.18, { Size = UDim2.fromOffset(10, 10) })
		end
	end)

	sliderRefs[#sliderRefs + 1] = {
		paint = paint,
		valueFromMouse = valueFromMouse,
		isDragging = function()
			return dragging
		end,
		stopDrag = function()
			dragging = false
			tweenProps(knob, 0.2, { Size = UDim2.fromOffset(10, 10) })
		end,
		track = track,
		setValue = setValue,
		updateMotion = updateMotion,
	}

	paint(getValue(), true)

	return {
		paint = paint,
		isDragging = function()
			return dragging
		end,
	}
end

-- AUTO page ----------------------------------------------------------------

local autoRepairToggle = makeToggle(autoPage, 0, "AUTO REPAIR", "wheels · engine · leaks", autoRepair, function(value)
	setAutoRepair(value)
end)

local autoStatusCard = Instance.new("Frame")
autoStatusCard.Size = UDim2.new(1, 0, 0, 58)
autoStatusCard.Position = UDim2.fromOffset(0, 50)
autoStatusCard.BackgroundColor3 = COLORS.card
autoStatusCard.BackgroundTransparency = 0.25
autoStatusCard.BorderSizePixel = 0
autoStatusCard.ZIndex = 2
autoStatusCard.Parent = autoPage
corner(autoStatusCard, 9)
stroke(autoStatusCard, COLORS.stroke, 1, 0.55)

local autoStatusDot = Instance.new("Frame")
autoStatusDot.Size = UDim2.fromOffset(5, 5)
autoStatusDot.Position = UDim2.fromOffset(10, 11)
autoStatusDot.BackgroundColor3 = COLORS.dim
autoStatusDot.BorderSizePixel = 0
autoStatusDot.ZIndex = 3
autoStatusDot.Parent = autoStatusCard
corner(autoStatusDot, 3)

local autoStatusTitle = sizedLabel(autoStatusCard, "MONITORING", 8, 21, 6, 152, 12, COLORS.text, FONT_BOLD)
autoStatusTitle.ZIndex = 3
local autoStatusSub = sizedLabel(autoStatusCard, "auto repair runs while seated", 7, 10, 22, 164, 30, COLORS.sub, FONT_MED)
autoStatusSub.ZIndex = 3
autoStatusSub.TextWrapped = true
autoStatusSub.TextYAlignment = Enum.TextYAlignment.Top
autoStatusSub.LineHeight = 1.15

local autoHint = sizedLabel(autoPage, "AUTO REPAIR USES THE GAME'S OWN\nREPAIR COMMAND — IT IS FREE.\nIT ONLY FIRES WHEN THE CAR IS\nACTUALLY SLOWED BY DAMAGE.", 7, 2, 118, 180, 58, COLORS.dim, FONT_MED)
autoHint.ZIndex = 2
autoHint.TextWrapped = true
autoHint.TextYAlignment = Enum.TextYAlignment.Top
autoHint.LineHeight = 1.2

-- AIR page -----------------------------------------------------------------

local skyLevelToggle = makeToggle(airPage, 0, "SKY LEVEL", "flatten before high landings", skyLevel, function(value)
	setSkyLevel(value)
end)

local skySlider
setSkyMin = function(value)
	local v = clamp(snap(tonumber(value) or skyMin, 1), 8, 60)
	skyMin = v
	player:SetAttribute("CarTunerSkyMin", v)
	screen:SetAttribute("SkyMin", v)
	if skySlider then
		skySlider.paint(v, skySlider.isDragging())
	end
end

skySlider = makeMiniSlider(airPage, 48, "TRIGGER HEIGHT", 8, 60, 1, function()
	return skyMin
end, setSkyMin, function(value)
	return string.format("%d st", math.floor(value + 0.5))
end)

local airCard = Instance.new("Frame")
airCard.Size = UDim2.new(1, 0, 0, 52)
airCard.Position = UDim2.fromOffset(0, 98)
airCard.BackgroundColor3 = COLORS.card
airCard.BackgroundTransparency = 0.25
airCard.BorderSizePixel = 0
airCard.ZIndex = 2
airCard.Parent = airPage
corner(airCard, 9)
stroke(airCard, COLORS.stroke, 1, 0.55)

local airCaption = sizedLabel(airCard, "FLIGHT", 7, 10, 5, 60, 10, COLORS.dim, FONT_BOLD)
airCaption.ZIndex = 3
local airStatusDot = Instance.new("Frame")
airStatusDot.Size = UDim2.fromOffset(5, 5)
airStatusDot.Position = UDim2.fromOffset(96, 9)
airStatusDot.BackgroundColor3 = COLORS.dim
airStatusDot.BorderSizePixel = 0
airStatusDot.ZIndex = 3
airStatusDot.Parent = airCard
corner(airStatusDot, 3)
local airStatusLabel = sizedLabel(airCard, "GROUNDED", 7, 104, 5, 70, 10, COLORS.dim, FONT_BOLD, Enum.TextXAlignment.Right)
airStatusLabel.ZIndex = 3

local airHeightCap = sizedLabel(airCard, "HEIGHT", 7, 10, 18, 64, 10, COLORS.dim, FONT_BOLD)
airHeightCap.ZIndex = 3
local airHeightValue = sizedLabel(airCard, "0 st", 14, 10, 28, 78, 18, COLORS.text, FONT_BOLD)
airHeightValue.ZIndex = 3
local airTiltCap = sizedLabel(airCard, "TILT", 7, 102, 18, 60, 10, COLORS.dim, FONT_BOLD)
airTiltCap.ZIndex = 3
local airTiltValue = sizedLabel(airCard, "0°", 14, 102, 28, 72, 18, COLORS.mint, FONT_BOLD)
airTiltValue.ZIndex = 3

local autoFlipToggle = makeToggle(airPage, 158, "AUTO FLIP", "right the car when flipped", autoFlip, function(value)
	setAutoFlip(value)
end)

-- BODY page ----------------------------------------------------------------

local function makeBar(parent, y, captionText, color)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 30)
	row.Position = UDim2.fromOffset(0, y)
	row.BackgroundTransparency = 1
	row.ZIndex = 2
	row.Parent = parent

	local caption = sizedLabel(row, captionText, 8, 0, 0, 110, 12, COLORS.sub, FONT_BOLD)
	caption.ZIndex = 3
	local value = sizedLabel(row, "—", 10, 110, 0, 74, 12, COLORS.text, FONT_BOLD, Enum.TextXAlignment.Right)
	value.ZIndex = 3

	local base = Instance.new("Frame")
	base.Size = UDim2.new(1, 0, 0, 5)
	base.Position = UDim2.fromOffset(0, 18)
	base.BackgroundColor3 = COLORS.cardHi
	base.BorderSizePixel = 0
	base.ZIndex = 2
	base.Parent = row
	corner(base, 3)
	stroke(base, COLORS.stroke, 1, 0.6)

	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(0, 0, 1, 0)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.ZIndex = 3
	fill.Parent = base
	corner(fill, 3)

	local lastValue = -1
	local lastText = nil

	-- keep the color rule readable without shadowing the label object
	local function paintValue(v, textOverride)
		if v == nil then
			if lastText ~= "—" then
				lastText = "—"
				value.Text = "—"
				value.TextColor3 = COLORS.dim
				tweenProps(fill, 0.3, { Size = UDim2.new(0, 0, 1, 0) }, Enum.EasingStyle.Cubic)
			end
			return
		end
		v = clamp(v, 0, 1)
		local text = textOverride or (tostring(math.floor(v * 100 + 0.5)) .. "%")
		if math.abs(v - lastValue) > 0.004 then
			lastValue = v
			tweenProps(fill, 0.4, { Size = UDim2.new(v, 0, 1, 0) }, Enum.EasingStyle.Cubic)
		end
		if text ~= lastText then
			lastText = text
			value.Text = text
			value.TextColor3 = v < 0.3 and COLORS.red or COLORS.text
		end
	end

	return { paint = paintValue }
end

local bodyBar = makeBar(bodyPage, 0, "BODY", COLORS.mint)
local engineBar = makeBar(bodyPage, 34, "ENGINE", COLORS.cyan)
local fuelBar = makeBar(bodyPage, 68, "FUEL", COLORS.orange)

local wheelRow = Instance.new("Frame")
wheelRow.Size = UDim2.new(1, 0, 0, 20)
wheelRow.Position = UDim2.fromOffset(0, 110)
wheelRow.BackgroundTransparency = 1
wheelRow.ZIndex = 2
wheelRow.Parent = bodyPage

local wheelCaption = sizedLabel(wheelRow, "WHEELS", 8, 0, 4, 56, 12, COLORS.sub, FONT_BOLD)
wheelCaption.ZIndex = 3
local wheelChips = {}
for i, label in ipairs({ "FL", "FR", "RL", "RR" }) do
	local chip = Instance.new("Frame")
	chip.Size = UDim2.fromOffset(26, 18)
	chip.Position = UDim2.fromOffset(60 + (i - 1) * 31, 0)
	chip.BackgroundColor3 = COLORS.cardHi
	chip.BorderSizePixel = 0
	chip.ZIndex = 3
	chip.Parent = wheelRow
	corner(chip, 5)
	local chipStroke = stroke(chip, COLORS.stroke, 1, 0.6)
	local chipText = sizedLabel(chip, label, 7, 0, 0, 26, 18, COLORS.dim, FONT_BOLD, Enum.TextXAlignment.Center)
	chipText.ZIndex = 4
	wheelChips[i] = { chip = chip, text = chipText, stroke = chipStroke }
end

local function paintWheelChips(states)
	for i, entry in ipairs(wheelChips) do
		local state = states and states[i] or 3
		local bg, fg, line
		if state == 0 then
			bg, fg, line = Color3.fromRGB(27, 46, 37), COLORS.mint, COLORS.mint
		elseif state == 1 then
			bg, fg, line = Color3.fromRGB(51, 40, 24), COLORS.orange, COLORS.orange
		elseif state == 2 then
			bg, fg, line = Color3.fromRGB(52, 27, 31), COLORS.red, COLORS.red
		else
			bg, fg, line = COLORS.cardHi, COLORS.dim, COLORS.stroke
		end
		tweenProps(entry.chip, 0.26, { BackgroundColor3 = bg }, Enum.EasingStyle.Cubic)
		tweenProps(entry.text, 0.26, { TextColor3 = fg }, Enum.EasingStyle.Cubic)
		tweenProps(entry.stroke, 0.26, { Color = line }, Enum.EasingStyle.Cubic)
	end
end

local bodyIssueLabel = sizedLabel(bodyPage, "NO ACTIVE CAR", 8, 0, 138, 184, 30, COLORS.dim, FONT_BOLD)
bodyIssueLabel.ZIndex = 2
bodyIssueLabel.TextWrapped = true
bodyIssueLabel.TextYAlignment = Enum.TextYAlignment.Top
bodyIssueLabel.LineHeight = 1.15

local bodyHint = sizedLabel(bodyPage, "REPAIR RESTORES WHEELS, ENGINE,\nFLUIDS AND BODY DAMAGE.", 7, 2, 174, 180, 30, COLORS.dim, FONT_MED)
bodyHint.ZIndex = 2
bodyHint.TextWrapped = true
bodyHint.TextYAlignment = Enum.TextYAlignment.Top
bodyHint.LineHeight = 1.2

-- Tabs ---------------------------------------------------------------------

local tabsTrack = Instance.new("Frame")
tabsTrack.Size = UDim2.fromOffset(184, 26)
tabsTrack.Position = UDim2.fromOffset(12, 54)
tabsTrack.BackgroundColor3 = COLORS.card
tabsTrack.BackgroundTransparency = 0.35
tabsTrack.BorderSizePixel = 0
tabsTrack.ZIndex = 2
tabsTrack.Parent = assistCard
corner(tabsTrack, 8)
stroke(tabsTrack, COLORS.stroke, 1, 0.6)

local assistTabs = {}
local tabDefs = { "AUTO", "AIR", "BODY" }
local tabStart, tabWidth, tabGap = 3, 58, 4
for i, name in ipairs(tabDefs) do
	local tab = button(tabsTrack, name, tabStart + (i - 1) * (tabWidth + tabGap), 2, tabWidth, 22, COLORS.card, COLORS.sub, FONT_BOLD)
	tab.TextSize = 8
	tab.BackgroundTransparency = 1
	tab.ZIndex = 4
	tab:FindFirstChildOfClass("UIStroke").Transparency = 1
	attachButtonMotion(tab, 1.02, 0.96)
	assistTabs[i] = tab
end

local tabIndicator = Instance.new("Frame")
tabIndicator.Size = UDim2.fromOffset(tabWidth, 2)
tabIndicator.Position = UDim2.fromOffset(tabStart, 22)
tabIndicator.BackgroundColor3 = COLORS.mint
tabIndicator.BorderSizePixel = 0
tabIndicator.ZIndex = 5
tabIndicator.Parent = tabsTrack
corner(tabIndicator, 1)

local assistPages = {
	{ frame = autoPage, spring = newSpring(1, 12, 0.92), lastAlpha = -1, dir = 1 },
	{ frame = airPage, spring = newSpring(0, 12, 0.92), lastAlpha = -1, dir = 1 },
	{ frame = bodyPage, spring = newSpring(0, 12, 0.92), lastAlpha = -1, dir = 1 },
}
local activeAssistTab = 1

local function setAssistTab(index, instant)
	index = clamp(tonumber(index) or 1, 1, 3)
	if not instant and index == activeAssistTab then
		return
	end
	local previous = activeAssistTab
	local direction = index >= previous and 1 or -1
	activeAssistTab = index

	for i, page in ipairs(assistPages) do
		local visible = i == index
		if instant then
			page.spring.value = visible and 1 or 0
			page.spring.velocity = 0
			page.spring.target = page.spring.value
			page.lastAlpha = -1
			page.frame.Position = UDim2.fromOffset(0, 0)
			page.frame.Visible = visible
		else
			if visible then
				page.frame.Visible = true
				page.dir = direction
			else
				page.dir = -direction
			end
			page.spring.target = visible and 1 or 0
		end
	end

	for i, tab in ipairs(assistTabs) do
		tweenProps(tab, 0.22, { TextColor3 = i == index and COLORS.mint or COLORS.sub }, Enum.EasingStyle.Cubic)
	end
	tweenProps(tabIndicator, 0.3, {
		Position = UDim2.fromOffset(tabStart + (index - 1) * (tabWidth + tabGap), 22),
		Size = UDim2.fromOffset(tabWidth, 2),
	}, Enum.EasingStyle.Cubic)
	screen:SetAttribute("AssistTab", index)
end

for i, tab in ipairs(assistTabs) do
	tab.Activated:Connect(function()
		setAssistTab(i)
	end)
end

-- Footer repair action -----------------------------------------------------

local repairReady = false
local repairFooter = button(assistCard, "REPAIR NOW", 12, 310, 184, 30, COLORS.card, COLORS.mint, FONT_BOLD)
repairFooter.TextSize = 10
repairFooter.ZIndex = 4
attachButtonMotion(repairFooter, 1.02, 0.965)
local repairFooterStroke = repairFooter:FindFirstChildOfClass("UIStroke")
repairFooterStroke.Transparency = 0.45
repairFooter.MouseEnter:Connect(function()
	if repairReady then
		tweenProps(repairFooter, 0.16, { BackgroundColor3 = COLORS.cardHi })
	end
end)
repairFooter.MouseLeave:Connect(function()
	tweenProps(repairFooter, 0.2, { BackgroundColor3 = COLORS.card })
end)

--------------------------------------------------------------------------------
-- Assist motion
--------------------------------------------------------------------------------

local assistFadeItems = collectFadeItems(assistCard, pagesHost)
for i, page in ipairs(assistPages) do
	page.fadeItems = collectFadeItems(page.frame)
end

local assistRevealGroups = {}
local function registerAssistReveal(delay, objects)
	local entries = {}
	for _, object in ipairs(objects) do
		entries[#entries + 1] = { object = object, base = object.Position }
	end
	assistRevealGroups[#assistRevealGroups + 1] = { delay = delay, entries = entries }
end
registerAssistReveal(0.02, { assistHeaderDot, assistTitle, assistSubtitle, assistBadge })
registerAssistReveal(0.08, { tabsTrack })
registerAssistReveal(0.14, { pagesHost })
registerAssistReveal(0.20, { repairFooter })

local lastAssistReveal = -1
local function applyAssistReveal(p, force)
	if not force and math.abs(p - lastAssistReveal) < 0.0015 then
		return
	end
	lastAssistReveal = p
	for _, group in ipairs(assistRevealGroups) do
		local progress = clamp((p - group.delay) / (1 - group.delay), 0, 1)
		progress = progress * progress * (3 - 2 * progress)
		local offset = (1 - progress) * 6
		for _, entry in ipairs(group.entries) do
			local base = entry.base
			entry.object.Position = UDim2.new(base.X.Scale, base.X.Offset, base.Y.Scale, base.Y.Offset + offset)
		end
	end
end

local ASSIST_SLIDE = 26
local assistSpring = newSpring(0, 3.35, 0.76)
local assistRestX = assistCard.Position.X.Offset
local assistRestY = assistCard.Position.Y.Offset
local lastAssistAlpha = -1
local lastAssistScale = -1

local function computeAssistRest()
	local centerX = panel.Position.X.Offset
	local centerY = panel.Position.Y.Offset
	local x = centerX - panelW / 2 - AssistGap - AssistW / 2
	x = clamp(x, AssistW / 2 + 10, math.max(AssistW / 2 + 10, viewport.X - AssistW / 2 - 10))
	assistRestX = x
	assistRestY = clamp(centerY, AssistH / 2 + 8, math.max(AssistH / 2 + 8, viewport.Y - AssistH / 2 - 8))
end

local function applyAssistMotion(force)
	local progress = assistSpring.value
	local visible = clamp(progress, 0, 1)
	assistCard.Position = UDim2.fromOffset(assistRestX + (1 - progress) * ASSIST_SLIDE, assistRestY)
	local scale = 0.972 + 0.028 * visible
	if force or math.abs(scale - lastAssistScale) > 0.0005 then
		lastAssistScale = scale
		assistScale.Scale = scale
	end
	if force or math.abs(visible - lastAssistAlpha) > 0.002 then
		lastAssistAlpha = visible
		applyFade(assistFadeItems, visible)
	end
	applyAssistReveal(progress, force)
end

local function updateAssistPages(dt)
	local cardAlpha = clamp(assistSpring.value, 0, 1)
	for _, entry in ipairs(assistPages) do
		local frame = entry.frame
		if frame.Visible then
			local atRest = stepSpring(entry.spring, dt)
			local alpha = clamp(entry.spring.value, 0, 1)
			local effective = alpha * cardAlpha
			if not atRest or entry.lastAlpha < 0 or math.abs(effective - entry.lastAlpha) > 0.002 then
				entry.lastAlpha = effective
				applyFade(entry.fadeItems, effective)
				frame.Position = UDim2.fromOffset((1 - alpha) * 12 * entry.dir, 0)
			end
			if entry.spring.target == 0 and alpha <= 0.01 then
				entry.spring.value = 0
				entry.spring.velocity = 0
				frame.Visible = false
			end
		end
	end
end

-- Handle tab attached to the left edge of the tuner -------------------------

local HANDLE_W, HANDLE_H = 20, 64
local assistHandle = Instance.new("TextButton")
assistHandle.Name = "AssistHandle"
assistHandle.AutoButtonColor = false
assistHandle.Size = UDim2.fromOffset(HANDLE_W, HANDLE_H)
assistHandle.AnchorPoint = Vector2.new(0.5, 0.5)
assistHandle.Position = UDim2.fromOffset(panelX - panelW / 2 - HANDLE_W / 2, panelY)
assistHandle.BackgroundColor3 = COLORS.panel
assistHandle.BackgroundTransparency = 0.04
assistHandle.BorderSizePixel = 0
assistHandle.Text = ""
assistHandle.Visible = false
assistHandle.ZIndex = 6
assistHandle.Parent = screen
corner(assistHandle, 9)
stroke(assistHandle, COLORS.stroke, 1, 0.2)

local assistHandleDot = Instance.new("Frame")
assistHandleDot.Size = UDim2.fromOffset(6, 6)
assistHandleDot.Position = UDim2.fromOffset(7, 7)
assistHandleDot.BackgroundColor3 = COLORS.dim
assistHandleDot.BorderSizePixel = 0
assistHandleDot.ZIndex = 7
assistHandleDot.Parent = assistHandle
corner(assistHandleDot, 3)

local assistHandleText = Instance.new("TextLabel")
assistHandleText.BackgroundTransparency = 1
assistHandleText.Text = "AUTO"
assistHandleText.TextSize = 8
assistHandleText.Font = FONT_BOLD
assistHandleText.TextColor3 = COLORS.sub
assistHandleText.Size = UDim2.fromOffset(52, 12)
assistHandleText.AnchorPoint = Vector2.new(0.5, 0.5)
assistHandleText.Position = UDim2.fromScale(0.5, 0.6)
assistHandleText.Rotation = -90
assistHandleText.ZIndex = 7
assistHandleText.Parent = assistHandle

local handleFadeItems = collectFadeItems(assistHandle)
attachButtonMotion(assistHandle, 1.04, 0.95)
assistHandle.MouseEnter:Connect(function()
	tweenProps(assistHandle, 0.18, { BackgroundColor3 = Color3.fromRGB(23, 26, 34) })
end)
assistHandle.MouseLeave:Connect(function()
	tweenProps(assistHandle, 0.2, { BackgroundColor3 = COLORS.panel })
end)

local function positionAssistHandle()
	local x = panel.Position.X.Offset - panelW / 2 - HANDLE_W / 2
	local y = clamp(panel.Position.Y.Offset, HANDLE_H / 2 + 8, math.max(HANDLE_H / 2 + 8, viewport.Y - HANDLE_H / 2 - 8))
	assistHandle.Position = UDim2.fromOffset(x, y)
end

local function paintAssistHandle()
	local active = open and assistOpen
	tweenProps(assistHandleDot, 0.22, { BackgroundColor3 = active and COLORS.mint or COLORS.dim })
	tweenProps(assistHandleText, 0.22, { TextColor3 = active and COLORS.text or COLORS.sub })
	screen:SetAttribute("AssistOpen", assistOpen)
end

local function paintAssistBadge()
	local count = (autoRepair and 1 or 0) + (skyLevel and 1 or 0) + (autoFlip and 1 or 0)
	assistBadgeText.Text = count > 0 and (tostring(count) .. " ON") or "OFF"
	tweenProps(assistBadgeText, 0.22, { TextColor3 = count > 0 and COLORS.mint or COLORS.dim })
end

local function startAssistCard()
	if not (open and assistOpen) then
		return
	end
	if not assistCard.Visible then
		assistCard.Visible = true
		assistSpring.value = 0
		assistSpring.velocity = 0
		lastAssistAlpha = -1
		lastAssistScale = -1
		lastAssistReveal = -1
		computeAssistRest()
		applyAssistMotion(true)
	end
	assistSpring.target = 1
	assistQueued = false
	screen:SetAttribute("AssistCardVisible", true)
end

local function refreshAssistVisibility()
	paintAssistHandle()
	paintAssistBadge()
	computeAssistRest()
	if open and assistOpen then
		local minX = math.min(assistMinCenterX, viewport.X - panelW / 2 - 8)
		if panelMotion.targetX < minX - 0.5 then
			panelMotion.targetX = minX
			assistQueued = true
			assistSpring.target = 0
			screen:SetAttribute("AssistCardVisible", false)
		else
			startAssistCard()
		end
	else
		assistQueued = false
		assistSpring.target = 0
		if not assistCard.Visible then
			screen:SetAttribute("AssistCardVisible", false)
		end
	end
end

local function updateAssistPosition()
	if not alive then
		return
	end
	computeAssistRest()
	applyAssistMotion(false)
	positionAssistHandle()
end

local function syncSideCardRests()
	computeSpecsRest()
	computeAssistRest()
	positionAssistHandle()
end

local function updateAssistMotion(dt, restDirty)
	if assistQueued and open and assistOpen and panelMotion.x.value >= assistMinCenterX - 3 then
		startAssistCard()
	end
	if not assistCard.Visible then
		return
	end
	local atRest = stepSpring(assistSpring, dt)
	if not atRest or restDirty or lastAssistAlpha < 0 or lastAssistReveal < 0 then
		applyAssistMotion(false)
	end
	if assistSpring.target == 0 and assistSpring.value <= 0.006 then
		assistSpring.value = 0
		assistSpring.velocity = 0
		applyAssistMotion(true)
		if not (open and assistOpen) then
			assistCard.Visible = false
			screen:SetAttribute("AssistCardVisible", false)
		end
	end
	updateAssistPages(dt)
end

assistHandle.Activated:Connect(function()
	assistOpen = not assistOpen
	player:SetAttribute("CarTunerAssist", assistOpen)
	refreshAssistVisibility()
end)

--------------------------------------------------------------------------------
-- Assist readouts / persistence
--------------------------------------------------------------------------------

local paintAssistReadouts

setAutoRepair = function(value)
	autoRepair = value == true
	autoRepairToggle.paint(autoRepair)
	player:SetAttribute("CarTunerAutoRepair", autoRepair)
	screen:SetAttribute("AutoRepair", autoRepair)
	paintAssistBadge()
end

setSkyLevel = function(value)
	skyLevel = value == true
	skyLevelToggle.paint(skyLevel)
	player:SetAttribute("CarTunerSkyLevel", skyLevel)
	screen:SetAttribute("SkyLevel", skyLevel)
	paintAssistBadge()
end

setAutoFlip = function(value)
	autoFlip = value == true
	autoFlipToggle.paint(autoFlip)
	player:SetAttribute("CarTunerAutoFlip", autoFlip)
	screen:SetAttribute("AutoFlip", autoFlip)
	paintAssistBadge()
end

paintAssistReadouts = function(report, status)
	if status then
		if autoStatusTitle.Text ~= status.title then
			autoStatusTitle.Text = status.title
		end
		if autoStatusSub.Text ~= status.sub then
			autoStatusSub.Text = status.sub
		end
		tweenProps(autoStatusDot, 0.22, { BackgroundColor3 = status.color }, Enum.EasingStyle.Cubic)
	end
	bodyBar.paint(report and report.body or nil)
	engineBar.paint(report and report.engine or nil)
	fuelBar.paint(report and report.fuel or nil)
	paintWheelChips(report and report.wheels or nil)
	if bodyIssueLabel.Text ~= (status and status.bodyIssues or "NO ACTIVE CAR") then
		bodyIssueLabel.Text = (status and status.bodyIssues or "NO ACTIVE CAR")
		tweenProps(bodyIssueLabel, 0.22, { TextColor3 = status and status.bodyColor or COLORS.dim }, Enum.EasingStyle.Cubic)
	end

	if status then
		local mode = status.repairMode
		if mode == "repairing" then
			repairReady = false
			repairFooter.Text = "REPAIRING…"
			tweenProps(repairFooter, 0.2, { TextColor3 = COLORS.orange, BackgroundColor3 = COLORS.cardHi })
			tweenProps(repairFooterStroke, 0.2, { Color = COLORS.orange, Transparency = 0.35 })
		elseif mode == "disabled" then
			repairReady = false
			repairFooter.Text = "SEAT A CAR"
			tweenProps(repairFooter, 0.2, { TextColor3 = COLORS.dim, BackgroundColor3 = COLORS.card })
			tweenProps(repairFooterStroke, 0.2, { Color = COLORS.stroke, Transparency = 0.55 })
		else
			repairReady = true
			repairFooter.Text = "REPAIR NOW"
			tweenProps(repairFooter, 0.2, { TextColor3 = COLORS.mint, BackgroundColor3 = COLORS.card })
			tweenProps(repairFooterStroke, 0.2, { Color = COLORS.mint, Transparency = 0.55 })
		end
	end

	screen:SetAttribute("RepairIssues", report and report.issueCount or 0)
	screen:SetAttribute("AssistWheels", report and report.attached or 0)
	screen:SetAttribute("AssistBody", report and math.floor(report.body * 100 + 0.5) or 0)
	screen:SetAttribute("AssistEngine", report and math.floor(report.engine * 100 + 0.5) or 0)
	screen:SetAttribute("AssistFuel", report and math.floor(report.fuel * 100 + 0.5) or 0)
end

setAutoRepair(autoRepair)
setSkyLevel(skyLevel)
setAutoFlip(autoFlip)
setSkyMin(skyMin)
setAssistTab(1, true)
paintAssistBadge()
paintAssistHandle()
screen:SetAttribute("AutoRepair", autoRepair)
screen:SetAttribute("SkyLevel", skyLevel)
screen:SetAttribute("AutoFlip", autoFlip)
screen:SetAttribute("SkyMin", skyMin)

	return {
		handle = assistHandle,
		minCenterX = assistMinCenterX,
		applyHandleFade = function(alpha)
			if assistHandle.Visible then
				applyFade(handleFadeItems, alpha)
			end
		end,
		refresh = refreshAssistVisibility,
		update = updateAssistMotion,
		syncRests = syncSideCardRests,
		applyMotion = applyAssistMotion,
		positionHandle = positionAssistHandle,
		isSettled = function()
			return not assistCard.Visible or assistSpring.value <= 0.02
		end,
		resetClosed = function()
			assistQueued = false
			assistSpring.target = 0
			assistSpring.value = 0
			assistSpring.velocity = 0
			lastAssistAlpha = -1
			lastAssistScale = -1
			lastAssistReveal = -1
			applyAssistMotion(true)
			assistCard.Visible = false
			assistHandle.Visible = false
			applyFade(handleFadeItems, 1)
			screen:SetAttribute("AssistCardVisible", false)
		end,
		setAutoRepair = setAutoRepair,
		setSkyLevel = setSkyLevel,
		setAutoFlip = setAutoFlip,
		setSkyMin = setSkyMin,
		setTab = setAssistTab,
		paintReadouts = paintAssistReadouts,
		repairButton = repairFooter,
		paintAir = function(heightText, tiltText, mode, color)
			if airHeightValue.Text ~= heightText then
				airHeightValue.Text = heightText
			end
			if airTiltValue.Text ~= tiltText then
				airTiltValue.Text = tiltText
			end
			if airStatusLabel.Text ~= mode then
				airStatusLabel.Text = mode
				tweenProps(airStatusLabel, 0.22, { TextColor3 = color }, Enum.EasingStyle.Cubic)
				tweenProps(airStatusDot, 0.22, { BackgroundColor3 = color }, Enum.EasingStyle.Cubic)
			end
		end,
	}
end

local assist = buildAssist()

local statSprings = {
	zero = newSpring(0, 6, 0.85),
	top = newSpring(0, 6, 0.85),
	hp = newSpring(0, 6, 0.85),
}
local statActive = { zero = false, top = false, hp = false }
local lastSpecKind = nil

local function fmtInt(value)
	return tostring(math.floor(value + 0.5))
end

local function fmtSeconds(value)
	if value < 10 then
		return string.format("%.2f s", value)
	end
	return string.format("%.1f s", value)
end

local catalogModule = nil
local specCache = {}

local function getCatalog()
	if catalogModule then
		return catalogModule
	end
	local replicated = game:GetService("ReplicatedStorage")
	local dealership = replicated:FindFirstChild("Dealership")
	local catalogScript = dealership and dealership:FindFirstChild("Catalog")
	if not catalogScript then
		return nil
	end
	local ok, result = pcall(require, catalogScript)
	if ok and type(result) == "table" then
		catalogModule = result
		return result
	end
	return nil
end

local function resolveSpec(kind)
	if type(kind) ~= "string" or kind == "" then
		return nil
	end
	local cached = specCache[kind]
	if cached ~= nil then
		return cached or nil
	end
	local catalog = getCatalog()
	if not catalog then
		return nil
	end
	local entry = catalog.byKind and catalog.byKind[kind]
	if type(entry) ~= "table" then
		specCache[kind] = false
		return nil
	end
	local rect = entry.pictureRect
	local rectCopy = nil
	if type(rect) == "table" and #rect == 4 then
		rectCopy = { tonumber(rect[1]), tonumber(rect[2]), tonumber(rect[3]), tonumber(rect[4]) }
	end
	local spec = {
		kind = kind,
		name = tostring(entry.name or kind),
		maker = entry.maker and tostring(entry.maker) or "",
		class = entry.class and tostring(entry.class) or "",
		hp = tonumber(entry.hp),
		zeroSixty = tonumber(entry.zeroSixty),
		topSpeed = tonumber(entry.topSpeed),
		weight = tonumber(entry.weight),
		picture = type(entry.picture) == "string" and entry.picture or "",
		pictureRect = rectCopy,
	}
	specCache[kind] = spec
	return spec
end

-- Assigned after updateStatus below; declared here so paintValues can call it.
local paintSpecs

local viewportConn = nil
local currentCamera = workspace.CurrentCamera
if currentCamera then
	viewportConn = currentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		viewport = currentCamera.ViewportSize
		panelMotion.targetX = clamp(panelMotion.targetX, panelW / 2 + 8, math.max(panelW / 2 + 8, viewport.X - panelW / 2 - 8))
		panelMotion.targetY = clamp(panelMotion.targetY, panelH / 2 + 8, math.max(panelH / 2 + 8, viewport.Y - panelH / 2 - 8))
		assist.syncRests()
		if specsCard.Visible then
			applySpecsMotion(false)
		end
		assist.applyMotion(false)
	end)
end

--------------------------------------------------------------------------------
-- Car state / applying the tune
--------------------------------------------------------------------------------

local driveModule = nil
local tunes = setmetatable({}, { __mode = "k" }) -- pt -> tune record
local lastState = nil
local lastPt = nil

local function getDriveModule()
	if driveModule then
		return driveModule
	end
	local playerScripts = player:FindFirstChild("PlayerScripts")
	local softBody = playerScripts and playerScripts:FindFirstChild("SoftBodyClient")
	local moduleScript = softBody and softBody:FindFirstChild("DriveController")
	if not moduleScript then
		return nil
	end
	local ok, result = pcall(require, moduleScript)
	if ok and type(result) == "table" then
		driveModule = result
		return result
	end
	return nil
end

local function currentState()
	local module = getDriveModule()
	if not module then
		return nil
	end
	local ok, state = pcall(module.current)
	if ok and type(state) == "table" then
		return state
	end
	return nil
end

local function cloneTorque(base, multiplier)
	local out = table.create(#base)
	for i, pair in ipairs(base) do
		out[i] = { pair[1], pair[2] * multiplier }
	end
	return out
end

local function applyTune(pt)
	if type(pt) ~= "table" then
		return false
	end
	local record = tunes[pt]
	if not record then
		local original = pt.P
		if type(original) ~= "table" then
			return false
		end
		local torqueBase = nil
		local torque = original.Torque
		if type(torque) == "table" and #torque > 1 and type(torque[1]) == "table" then
			torqueBase = {}
			for i, pair in ipairs(torque) do
				if type(pair[2]) == "number" then
					torqueBase[i] = { pair[1], pair[2] }
				end
			end
		end
		record = {
			original = original,
			torqueBase = torqueBase,
			topBase = tonumber(original.TopSpeed),
			accel = nil,
			top = nil,
			tuned = nil,
		}
		tunes[pt] = record
	end

	local wantsStock = accel == 1 and top == 1
	if wantsStock then
		if pt.P ~= record.original then
			pt.P = record.original
		end
		record.accel, record.top, record.tuned = 1, 1, nil
		return true
	end

	if record.accel ~= accel or record.top ~= top or record.tuned == nil then
		local tuned = setmetatable({}, { __index = record.original })
		if record.torqueBase and accel ~= 1 then
			tuned.Torque = cloneTorque(record.torqueBase, accel)
		end
		if record.topBase and top ~= 1 then
			tuned.TopSpeed = record.topBase * top
		end
		record.tuned = tuned
		record.accel = accel
		record.top = top
	end

	if pt.P ~= record.tuned then
		pt.P = record.tuned
	end
	return true
end

local function restoreTunes()
	for pt, record in pairs(tunes) do
		if pt.P == record.tuned then
			pt.P = record.original
		end
	end
	table.clear(tunes)
end

local function prettyCarName(name)
	local short = tostring(name or ""):gsub("^.-'s ", "")
	return short:upper()
end

local function updateStatus(state)
	if not alive then
		return
	end
	if state then
		local pt = state.pt
		local car = state.car
		local carText = car and prettyCarName(car.Name) or "UNKNOWN CAR"
		carName.Text = carText
		tweenIfChanged(carName, "TextColor3", COLORS.text, 0.22)
		-- state.speed is studs/sec; the game's own gauge uses the same
		-- 1.008 tyre factor and 0.621 studs->mph conversion.
		local mph = math.abs(tonumber(state.speed) or 0) * 1.008 * 0.621371
		speedTarget = mph
		if not speedHasCar then
			speedHasCar = true
			speedSpring.value = mph
			speedSpring.velocity = 0
		end
		local powered = pt and tonumber(pt.rpm) and tonumber(pt.rpm) > 300
		if powered then
			tweenIfChanged(speedValue, "TextColor3", COLORS.mint, 0.25)
			carHint.Text = "tune applies live  //  N to close"
		else
			tweenIfChanged(speedValue, "TextColor3", COLORS.text, 0.25)
			carHint.Text = "engine off  //  press I to start"
		end
		screen:SetAttribute("HasCar", true)
		screen:SetAttribute("CarName", carText)
	else
		carName.Text = "NO ACTIVE CAR"
		tweenIfChanged(carName, "TextColor3", COLORS.dim, 0.22)
		carHint.Text = "get in a car and press F"
		speedTarget = 0
		if speedHasCar then
			speedHasCar = false
			speedSpring.value = 0
			speedSpring.velocity = 0
		end
		tweenIfChanged(speedValue, "TextColor3", COLORS.dim, 0.25)
		screen:SetAttribute("HasCar", false)
		screen:SetAttribute("CarName", "")
	end
end

local specsPaintKey = nil

function paintSpecs()
	if not alive then
		return
	end
	local state = lastState
	local car = state and state.car or nil
	local kind = car and car:GetAttribute("Kind") or ""
	if type(kind) ~= "string" then
		kind = ""
	end
	local spec = resolveSpec(kind)
	local key = string.format("%s|%.2f|%.2f", spec and spec.kind or "none", accel, top)
	if key == specsPaintKey then
		return
	end
	specsPaintKey = key

	-- Torque scales linearly, but launches are traction-limited, so the
	-- 0-60 gain tapers slightly instead of improving 1:1 with the tune.
	local zero = spec and spec.zeroSixty and (spec.zeroSixty / accel ^ 0.72) or nil
	local topMph = spec and spec.topSpeed and (spec.topSpeed * top) or nil
	local hp = spec and spec.hp and (spec.hp * accel) or nil

	local currentKind = spec and spec.kind or nil
	local carChanged = currentKind ~= lastSpecKind
	lastSpecKind = currentKind
	statActive.zero = zero ~= nil
	statActive.top = topMph ~= nil
	statActive.hp = hp ~= nil
	local snapStats = carChanged or not specsCard.Visible
	local function targetStat(spring, active, value)
		spring.target = active and value or 0
		if snapStats then
			spring.value = spring.target
			spring.velocity = 0
		end
	end
	targetStat(statSprings.zero, statActive.zero, zero or 0)
	targetStat(statSprings.top, statActive.top, topMph or 0)
	targetStat(statSprings.hp, statActive.hp, hp or 0)

	if spec then
		specName.Text = spec.name:upper()
		specName.TextColor3 = COLORS.text
		local bits = {}
		if spec.maker ~= "" then
			table.insert(bits, spec.maker:upper())
		end
		if spec.hp then
			table.insert(bits, fmtInt(spec.hp) .. " HP")
		end
		if spec.weight then
			table.insert(bits, fmtInt(spec.weight) .. " KG")
		end
		specMeta.Text = table.concat(bits, "  ·  ")
		specClass.Text = spec.class:upper()
		picture.Image = spec.picture
		if spec.pictureRect then
			picture.ImageRectOffset = Vector2.new(spec.pictureRect[1], spec.pictureRect[2])
			picture.ImageRectSize = Vector2.new(spec.pictureRect[3], spec.pictureRect[4])
		else
			picture.ImageRectOffset = Vector2.zero
			picture.ImageRectSize = Vector2.zero
		end
		picture.Visible = spec.picture ~= ""
		picturePlaceholder.Visible = not picture.Visible
		screen:SetAttribute("SpecKind", spec.kind)
		screen:SetAttribute("SpecName", spec.name)
	else
		specName.Text = "NO ACTIVE CAR"
		specName.TextColor3 = COLORS.dim
		specMeta.Text = "get in a car to see its spec"
		specClass.Text = ""
		picture.Image = ""
		picture.Visible = false
		picturePlaceholder.Visible = true
		screen:SetAttribute("SpecKind", "")
		screen:SetAttribute("SpecName", "")
	end

	specRows[1].sub.Text = spec and spec.zeroSixty and ("STOCK " .. fmtSeconds(spec.zeroSixty)) or "STOCK —"
	specRows[2].sub.Text = spec and spec.topSpeed and ("STOCK " .. fmtInt(spec.topSpeed) .. " mph") or "STOCK —"
	specRows[3].sub.Text = spec and spec.hp and ("STOCK " .. fmtInt(spec.hp) .. " hp") or "STOCK —"

	screen:SetAttribute("SpecZeroSixty", zero and (math.floor(zero * 1000 + 0.5) / 1000) or 0)
	screen:SetAttribute("SpecTopSpeed", topMph and math.floor(topMph + 0.5) or 0)
	screen:SetAttribute("SpecHp", hp and math.floor(hp + 0.5) or 0)
end

local function updateChip()
	if accel == 1 and top == 1 then
		chip.Text = "TUNER  STOCK  [N]"
	else
		chip.Text = string.format("TUNER  %.1fx / %.2fx  [N]", accel, top)
	end
end

local function paintValues()
	accelSlider.paint(accel, sliderRefs[1].isDragging())
	topSlider.paint(top, sliderRefs[2].isDragging())
	updateChip()
	for i, preset in ipairs(presets) do
		local active = math.abs(preset.accel - accel) < 0.001 and math.abs(preset.top - top) < 0.001
		local b = presetButtons[i]
		local wasActive = b:GetAttribute("Active") == true
		b:SetAttribute("Active", active)
		if wasActive ~= active then
			local strokeObject = b:FindFirstChildOfClass("UIStroke")
			if active then
				tweenProps(b, 0.24, {
					BackgroundColor3 = COLORS.cardHi,
					TextColor3 = COLORS.mint,
				}, Enum.EasingStyle.Cubic)
				tweenProps(strokeObject, 0.24, {
					Color = COLORS.mint,
					Transparency = 0.3,
				}, Enum.EasingStyle.Cubic)
			else
				tweenProps(b, 0.22, {
					BackgroundColor3 = COLORS.card,
					TextColor3 = COLORS.sub,
				}, Enum.EasingStyle.Cubic)
				tweenProps(strokeObject, 0.22, {
					Color = COLORS.stroke,
					Transparency = 0.3,
				}, Enum.EasingStyle.Cubic)
			end
		end
	end
	paintSpecs()
end

local function commitValues()
	player:SetAttribute("CarTunerAccel", accel)
	player:SetAttribute("CarTunerTop", top)
	screen:SetAttribute("Accel", accel)
	screen:SetAttribute("Top", top)
	paintValues()
	local state = lastState or currentState()
	if state and state.pt then
		applyTune(state.pt)
	end
end

function setAccel(value)
	local v = clamp(snap(tonumber(value) or accel, ACCEL_STEP), ACCEL_MIN, ACCEL_MAX)
	if v == accel and screen:GetAttribute("Accel") == v then
		paintValues()
		return
	end
	accel = v
	commitValues()
end

function setTop(value)
	local v = clamp(snap(tonumber(value) or top, TOP_STEP), TOP_MIN, TOP_MAX)
	if v == top and screen:GetAttribute("Top") == v then
		paintValues()
		return
	end
	top = v
	commitValues()
end

--------------------------------------------------------------------------------
-- Assist runtime: damage inspection + the game's free repair command
--------------------------------------------------------------------------------

local assistRuntime = (function()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local repairRemote = nil
local function getRepairRemote()
	if repairRemote and repairRemote.Parent then
		return repairRemote
	end
	local softBody = ReplicatedStorage:FindFirstChild("SoftBody")
	local remotes = softBody and softBody:FindFirstChild("Remotes")
	local command = remotes and remotes:FindFirstChild("CarCommand")
	if command and command:IsA("RemoteEvent") then
		repairRemote = command
		return command
	end
	return nil
end

local WHEEL_DEFS = {
	{ label = "FL", wheel = "Wheel_FL", knuckle = "Knuckle_FL", tyre = "TyreFL", spring = "SpringFL" },
	{ label = "FR", wheel = "Wheel_FR", knuckle = "Knuckle_FR", tyre = "TyreFR", spring = "SpringFR" },
	{ label = "RL", wheel = "Wheel_RL", knuckle = "Knuckle_RL", tyre = "TyreRL", spring = "SpringRL" },
	{ label = "RR", wheel = "Wheel_RR", knuckle = "Knuckle_RR", tyre = "TyreRR", spring = "SpringRR" },
}

local function inspectCar(state)
	local car = state and state.car
	if not car or not car.Parent then
		return nil
	end
	local engine = tonumber(car:GetAttribute("EngineHealth")) or 1
	local damage = tonumber(car:GetAttribute("Damage")) or 0
	local fuel = tonumber(car:GetAttribute("Fuel")) or 0
	local engineBlock = car:GetAttribute("EngineBlock") == true
	local engineDead = car:GetAttribute("EngineDead") == true
	local driveshaft = car:GetAttribute("Driveshaft")
	local oilLeak = car:GetAttribute("OilLeak") == true
	local radLeak = car:GetAttribute("RadiatorLeak") == true
	local fuelLeak = car:GetAttribute("FuelLeak") == true

	local wheels = {}
	local attached = 0
	local badWheels = 0
	local flatTyres = 0
	local brokenSprings = 0
	for i, def in ipairs(WHEEL_DEFS) do
		local wheel = car:FindFirstChild(def.wheel)
		local knuckle = car:FindFirstChild(def.knuckle)
		local present = wheel ~= nil
			and wheel:GetAttribute("Detached") ~= true
			and knuckle ~= nil
			and knuckle:GetAttribute("Detached") ~= true
		local flat = car:GetAttribute(def.tyre) == true
		local broken = car:GetAttribute(def.spring) == true
		if present then
			attached = attached + 1
		end
		if not present then
			wheels[i] = 2
			badWheels = badWheels + 1
		elseif flat or broken then
			wheels[i] = 1
		else
			wheels[i] = 0
		end
		if flat then
			flatTyres = flatTyres + 1
		end
		if broken then
			brokenSprings = brokenSprings + 1
		end
	end

	local issues = {}
	if badWheels > 0 then
		issues[#issues + 1] = tostring(badWheels) .. " WHEEL" .. (badWheels > 1 and "S" or "")
	end
	if engineBlock or engineDead or engine < 0.6 then
		issues[#issues + 1] = "ENGINE"
	end
	if driveshaft == true then
		issues[#issues + 1] = "DRIVESHAFT"
	end
	if flatTyres > 0 then
		issues[#issues + 1] = flatTyres > 1 and (tostring(flatTyres) .. " TYRES") or "TYRE"
	end
	if brokenSprings > 0 then
		issues[#issues + 1] = brokenSprings > 1 and (tostring(brokenSprings) .. " SPRINGS") or "SPRING"
	end
	local leaks = (oilLeak and 1 or 0) + (radLeak and 1 or 0) + (fuelLeak and 1 or 0)
	if leaks > 0 then
		issues[#issues + 1] = leaks > 1 and (tostring(leaks) .. " LEAKS") or "LEAK"
	end
	if damage > 0.8 then
		issues[#issues + 1] = "BODY"
	end

	local summary = table.concat(issues, " · ")
	if #issues > 3 then
		local first = {}
		for i = 1, 3 do
			first[i] = issues[i]
		end
		summary = table.concat(first, " · ") .. " +"
	end

	local serious = badWheels > 0
		or engineBlock
		or engineDead
		or engine < 0.5
		or driveshaft == true
		or leaks > 0
		or flatTyres > 0
		or brokenSprings > 0

	return {
		car = car,
		body = clamp(1 - damage, 0, 1),
		engine = clamp(engine, 0, 1),
		fuel = clamp(fuel, 0, 1),
		wheels = wheels,
		attached = attached,
		badWheels = badWheels,
		flatTyres = flatTyres,
		brokenSprings = brokenSprings,
		leaks = leaks,
		issues = issues,
		issueCount = #issues,
		serious = serious,
		autoOk = serious or damage >= 0.9,
		summary = summary ~= "" and summary or "NO ACTIVE DAMAGE",
		bodyIssues = #issues > 0 and summary or "ALL SYSTEMS NOMINAL",
	}
end

local function buildRepairStatus(report, now, state)
	local repairing = now < repairingUntil
	local title, sub, color, mode
	if not state or not report then
		title, sub, color, mode = "NO ACTIVE CAR", "seat a car to monitor", COLORS.dim, "disabled"
	elseif repairing then
		title, sub, color, mode = "REPAIRING…", "rebuilding wheels · engine · leaks", COLORS.orange, "repairing"
	elseif report.issueCount > 0 then
		if not autoRepair then
			title, sub, color, mode = "DAMAGE DETECTED", report.summary .. " · auto off", COLORS.red, "ready"
		elseif report.autoOk then
			title, sub, color, mode = "REPAIR PENDING", report.summary, COLORS.orange, "ready"
		else
			title, sub, color, mode = "MINOR DAMAGE", report.summary .. " · manual repair", COLORS.orange, "ready"
		end
	else
		title, sub, color, mode = "ALL CLEAR", "monitoring while seated", COLORS.mint, "ready"
	end
	if report and report.issueCount == 0 and repairLastAttempt > 0 then
		local age = math.floor(now - repairLastAttempt + 0.5)
		if age >= 0 and age < 600 then
			sub = "last repair " .. tostring(age) .. "s ago"
		end
	end
	return {
		title = title,
		sub = sub,
		color = color,
		repairMode = mode,
		bodyIssues = report and report.bodyIssues or "NO ACTIVE CAR",
		bodyColor = report and (report.issueCount > 0 and COLORS.orange or COLORS.mint) or COLORS.dim,
	}
end

--------------------------------------------------------------------------------
-- Sky leveling / flip assist
--------------------------------------------------------------------------------

local airState = {
	car = nil,
	hull = nil,
	params = nil,
	height = 0,
	tilt = 0,
	upDot = 1,
	airborne = false,
	airTime = 0,
	align = nil,
	attach = nil,
	alignActive = false,
	lastFlat = nil,
	lastRay = 0,
	flipUntil = 0,
	flipCooldown = 0,
	flipActive = false,
}

local function clearAirAlign()
	if airState.align then
		pcall(function()
			airState.align:Destroy()
		end)
		airState.align = nil
	end
	if airState.attach then
		pcall(function()
			airState.attach:Destroy()
		end)
		airState.attach = nil
	end
	airState.alignActive = false
	airState.flipActive = false
end

local function ensureAirAlign(hull)
	if airState.align and airState.align.Parent and airState.hull == hull then
		return airState.align
	end
	clearAirAlign()
	local attachment = Instance.new("Attachment")
	attachment.Name = "CarTunerAirAttach"
	attachment.Parent = hull
	local align = Instance.new("AlignOrientation")
	align.Name = "CarTunerAirLevel"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.Responsiveness = 36
	align.MaxTorque = 140000
	align.Enabled = false
	align.Parent = hull
	airState.align = align
	airState.attach = attachment
	airState.hull = hull
	return align
end

local function flatLook(hull)
	local look = hull.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.08 then
		flat = airState.lastFlat or Vector3.new(0, 0, -1)
	else
		flat = flat.Unit
	end
	airState.lastFlat = flat
	return flat
end

local function updateAirAssist(dt)
	local state = lastState
	local car = state and state.car or nil
	local hull = state and state.hull or nil
	if not car or not hull or not hull.Parent then
		if airState.car then
			clearAirAlign()
		end
		airState.car = nil
		airState.hull = nil
		airState.params = nil
		airState.height = 0
		airState.tilt = 0
		airState.upDot = 1
		airState.airborne = false
		airState.airTime = 0
		airState.lastRay = 0
		return
	end

	if airState.car ~= car then
		clearAirAlign()
		airState.car = car
		airState.hull = hull
		airState.lastFlat = nil
		airState.lastRay = 0
		airState.params = RaycastParams.new()
		airState.params.FilterType = Enum.RaycastFilterType.Exclude
		airState.params.FilterDescendantsInstances = { car }
	end

	local origin = hull.Position
	local now = os.clock()
	if now - airState.lastRay >= 0.06 then
		airState.lastRay = now
		local result = workspace:Raycast(origin, Vector3.new(0, -500, 0), airState.params)
		local groundY = result and result.Position.Y or (origin.Y - 500)
		airState.height = math.max(0, origin.Y - groundY)
	end
	local height = airState.height

	local up = hull.CFrame.UpVector
	airState.upDot = up.Y
	airState.tilt = math.deg(math.acos(clamp(up.Y, -1, 1)))
	local velocity = hull.AssemblyLinearVelocity
	airState.airborne = height > 8
	if airState.airborne then
		airState.airTime = airState.airTime + dt
	else
		airState.airTime = 0
	end

	local levelWanted = skyLevel and height >= skyMin and airState.airTime > 0.18 and velocity.Y < 8
	if levelWanted then
		local align = ensureAirAlign(hull)
		if align then
			align.Enabled = true
			align.Responsiveness = 36
			align.MaxTorque = 140000
			local flat = flatLook(hull)
			align.CFrame = CFrame.lookAt(origin, origin + flat)
			airState.alignActive = true
			airState.flipActive = false
		end
	else
		local speed = velocity.Magnitude
		local flipWanted = autoFlip
			and height < 6
			and speed < 12
			and up.Y < 0.35
			and now >= airState.flipCooldown
		if flipWanted then
			airState.flipUntil = now + 1.2
			airState.flipCooldown = now + 5
			airState.flipActive = true
			if up.Y < 0.1 then
				hull.AssemblyLinearVelocity = velocity + Vector3.new(0, 6, 0)
			end
		end

		if autoFlip and airState.flipActive and now < airState.flipUntil and height < 12 then
			local align = ensureAirAlign(hull)
			if align then
				align.Enabled = true
				align.Responsiveness = 58
				align.MaxTorque = 280000
				local flat = flatLook(hull)
				align.CFrame = CFrame.lookAt(origin, origin + flat)
				airState.alignActive = true
			end
		else
			if airState.alignActive and airState.align then
				airState.align.Enabled = false
			end
			airState.alignActive = false
			airState.flipActive = false
		end
	end
end

local lastAirReadout = 0
local function updateAirReadouts(now)
	if now - lastAirReadout < 0.08 then
		return
	end
	lastAirReadout = now
	local heightText = tostring(math.floor(airState.height + 0.5)) .. " st"
	local tiltText = tostring(math.floor(airState.tilt + 0.5)) .. "°"
	local mode, color
	if airState.alignActive then
		mode, color = "LEVELING", COLORS.mint
	elseif airState.airborne then
		mode, color = "AIRBORNE", COLORS.cyan
	else
		mode, color = "GROUNDED", COLORS.dim
	end
	assist.paintAir(heightText, tiltText, mode, color)
	screen:SetAttribute("AirHeight", math.floor(airState.height + 0.5))
	screen:SetAttribute("AirTilt", math.floor(airState.tilt + 0.5))
	screen:SetAttribute("SkyActive", airState.alignActive and skyLevel == true)
	screen:SetAttribute("Airborne", airState.airborne)
end

--------------------------------------------------------------------------------
-- Repair action / polling
--------------------------------------------------------------------------------

local function fireRepair(manual)
	local state = currentState() or lastState
	local now = os.clock()
	local gap = manual and 0.7 or 5.0
	if now - repairLastAttempt < gap then
		return false
	end
	if not manual and now < repairingUntil then
		return false
	end
	if not state or not state.car then
		assist.paintReadouts(nil, buildRepairStatus(nil, now, nil))
		return false
	end
	local remote = getRepairRemote()
	if not remote then
		return false
	end
	repairLastAttempt = now
	repairingUntil = now + 1.6
	local ok = pcall(function()
		remote:FireServer("repair")
	end)
	if not ok then
		repairingUntil = 0
	end
	screen:SetAttribute("LastRepair", math.floor(now * 1000))
	screen:SetAttribute("Repairing", ok and true or false)
	local report = inspectCar(state)
	assist.paintReadouts(report, buildRepairStatus(report, now, state))
	return ok
end

assist.repairButton.Activated:Connect(function()
	fireRepair(true)
end)

local lastAssistPoll = 0
local function updateAssistPoll()
	local now = os.clock()
	if now - lastAssistPoll < 0.45 then
		return
	end
	lastAssistPoll = now
	local state = currentState() or lastState
	local report = inspectCar(state)
	repairIssues = report and report.issueCount or 0
	if autoRepair and report and report.autoOk and now >= repairingUntil and airState.height <= 8 then
		fireRepair(false)
		report = inspectCar(state)
	end
	assist.paintReadouts(report, buildRepairStatus(report, now, state))
end

	return {
		updateAir = updateAirAssist,
		updateAirReadouts = updateAirReadouts,
		updatePoll = updateAssistPoll,
		clear = clearAirAlign,
		repair = fireRepair,
	}
end)()

--------------------------------------------------------------------------------
-- Mouse free / lock
--------------------------------------------------------------------------------

local function applyFreeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
	UserInputService.MouseDeltaSensitivity = 0
end

local function restoreMouseBehavior()
	UserInputService.MouseBehavior = baseBehavior or Enum.MouseBehavior.LockCurrentPosition
	UserInputService.MouseIconEnabled = baseIcon ~= false
end

--------------------------------------------------------------------------------
-- Close choreography: card exits first, tuner fades, then the chip appears.
--------------------------------------------------------------------------------

local panelFade = newSpring(1, 3.6, 0.94)
local panelClosing = false
local lastPanelAlpha = -1

local function applyPanelAlpha(alpha, force)
	alpha = clamp(alpha, 0, 1)
	if force or math.abs(alpha - lastPanelAlpha) > 0.002 then
		lastPanelAlpha = alpha
		applyFade(panelFadeItems, alpha)
		assist.applyHandleFade(alpha)
	end
end

local function cancelPanelClose()
	panelClosing = false
	panelFade.target = 1
end

local function startPanelClose()
	panelClosing = true
	panelFade.target = 0
	panelMotion.intro.target = 0
end

local function finishPanelClose()
	if open then
		return
	end
	panelClosing = false
	panelFade.target = 1
	panelFade.value = 1
	panelFade.velocity = 0
	applyPanelAlpha(1, true)

	panelMotion.intro.target = 0
	panelMotion.intro.value = 0
	panelMotion.intro.velocity = 0

	specsSpring.target = 0
	specsSpring.value = 0
	specsSpring.velocity = 0
	lastSpecsAlpha = -1
	applySpecsMotion(true)
	specsCard.Visible = false

	assist.resetClosed()

	panel.Visible = false
	panel.Size = UDim2.fromOffset(panelW, panelH)
	panel.Rotation = 0
	chipSpring.value = 0
	chipSpring.velocity = 0
	lastChipAlpha = -1
	applyChipAlpha(0, true)
	chip.Visible = true
	chipSpring.target = 1
	screen:SetAttribute("SpecsCardVisible", false)
	screen:SetAttribute("AssistCardVisible", false)
end

local function setOpen(value)
	if not alive or not isCurrent() then
		return
	end
	value = value == true
	if open == value then
		return
	end
	open = value
	if open then
		lockGraceUntil = nil
		baseBehavior = UserInputService.MouseBehavior
		baseIcon = UserInputService.MouseIconEnabled
		baseSensitivity = readSensitivity()
		applyFreeMouse()
		local wasVisible = panel.Visible
		cancelPanelClose()
		panel.Visible = true
		assist.handle.Visible = true
		if not wasVisible then
			panelFade.value = 0
			panelFade.velocity = 0
			panelMotion.intro.value = 0
			panelMotion.intro.velocity = 0
			lastPanelAlpha = -1
			applyPanelAlpha(0, true)
		end
		panelMotion.intro.target = 1
		chip.Visible = false
		screen:SetAttribute("Open", true)
		refreshSpecsVisibility()
		assist.refresh()
		updateStatus(lastState or currentState())
	else
		restoreMouseBehavior()
		lockGraceUntil = os.clock() + 0.25
		screen:SetAttribute("Open", false)
		refreshSpecsVisibility()
		assist.refresh()
		startPanelClose()
	end
end

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------

closeButton.Activated:Connect(function()
	setOpen(false)
end)

chip.Activated:Connect(function()
	setOpen(true)
end)

specsButton.Activated:Connect(function()
	specsVisible = not specsVisible
	player:SetAttribute("CarTunerSpecs", specsVisible)
	refreshSpecsVisibility()
end)

-- Panel dragging: write a spring target, not the frame itself.
drag.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		panelMotion.dragging = true
		panelMotion.dragStartMouse = UserInputService:GetMouseLocation()
		panelMotion.dragStartPos = Vector2.new(panelMotion.x.value, panelMotion.y.value)
		panelMotion.targetX = clamp(panelMotion.dragStartPos.X, panelW / 2 + 8, math.max(panelW / 2 + 8, viewport.X - panelW / 2 - 8))
		panelMotion.targetY = clamp(panelMotion.dragStartPos.Y, panelH / 2 + 8, math.max(panelH / 2 + 8, viewport.Y - panelH / 2 - 8))
		panelMotion.lastMouse = panelMotion.dragStartMouse
		panelMotion.lastTime = os.clock()
		panelMotion.velocity = Vector2.zero
		panelMotion.lift.target = 1
		if panelMotion.stroke then
			tweenProps(panelMotion.stroke, 0.18, { Transparency = 0.02 })
		end
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if panelMotion.dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local mouse = UserInputService:GetMouseLocation()
		local now = os.clock()
		local elapsed = math.max(now - panelMotion.lastTime, 1 / 240)
		local instant = (mouse - panelMotion.lastMouse) / elapsed
		panelMotion.velocity = panelMotion.velocity + (instant - panelMotion.velocity) * 0.62
		panelMotion.lastMouse = mouse
		panelMotion.lastTime = now

		local minX = panelW / 2 + 8
		if assistOpen then
			minX = math.min(assist.minCenterX, viewport.X - panelW / 2 - 8)
		end
		local maxX = math.max(minX, viewport.X - panelW / 2 - 8)
		local maxY = math.max(panelH / 2 + 8, viewport.Y - panelH / 2 - 8)
		panelMotion.targetX = clamp(panelMotion.dragStartPos.X + (mouse.X - panelMotion.dragStartMouse.X), minX, maxX)
		panelMotion.targetY = clamp(panelMotion.dragStartPos.Y + (mouse.Y - panelMotion.dragStartMouse.Y), panelH / 2 + 8, maxY)
	end
	for _, slider in ipairs(sliderRefs) do
		if slider.isDragging() then
			local value = slider.valueFromMouse()
			if slider.track and slider.track.Parent then
				slider.setValue(value)
			end
		end
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		if panelMotion.dragging then
			panelMotion.dragging = false
			panelMotion.lift.target = 0
			panelMotion.x.velocity = clamp(panelMotion.velocity.X * 0.62, -1500, 1500)
			panelMotion.y.velocity = clamp(panelMotion.velocity.Y * 0.62, -1500, 1500)
			if panelMotion.stroke then
				tweenProps(panelMotion.stroke, 0.3, { Transparency = 0.15 })
			end
			player:SetAttribute("CarTunerX", math.floor(panelMotion.targetX))
			player:SetAttribute("CarTunerY", math.floor(panelMotion.targetY))
		end
		for _, slider in ipairs(sliderRefs) do
			if slider.isDragging() then
				slider.stopDrag()
			end
		end
	end
end)

for i, preset in ipairs(presets) do
	presetButtons[i].Activated:Connect(function()
		accel = preset.accel
		top = preset.top
		commitValues()
	end)
end

resetButton.Activated:Connect(function()
	accel, top = 1, 1
	commitValues()
end)

-- N to open / close
local inputConn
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
	if input.KeyCode == Enum.KeyCode.N then
		setOpen(not open)
	end
end)

-- Attribute bridge for testing / external control
screen:GetAttributeChangedSignal("SetAccel"):Connect(function()
	setAccel(screen:GetAttribute("SetAccel"))
end)
screen:GetAttributeChangedSignal("SetTop"):Connect(function()
	setTop(screen:GetAttribute("SetTop"))
end)
screen:GetAttributeChangedSignal("SetOpen"):Connect(function()
	setOpen(screen:GetAttribute("SetOpen") == true)
end)
screen:GetAttributeChangedSignal("SetSpecs"):Connect(function()
	local value = screen:GetAttribute("SetSpecs")
	if type(value) == "boolean" then
		specsVisible = value
		player:SetAttribute("CarTunerSpecs", specsVisible)
		refreshSpecsVisibility()
	end
end)
screen:GetAttributeChangedSignal("SetAssistOpen"):Connect(function()
	assistOpen = screen:GetAttribute("SetAssistOpen") == true
	player:SetAttribute("CarTunerAssist", assistOpen)
	assist.refresh()
end)
screen:GetAttributeChangedSignal("SetAssistTab"):Connect(function()
	assist.setTab(tonumber(screen:GetAttribute("SetAssistTab")) or 1)
end)
screen:GetAttributeChangedSignal("SetAutoRepair"):Connect(function()
	local value = screen:GetAttribute("SetAutoRepair")
	if type(value) == "boolean" then
		assist.setAutoRepair(value)
	end
end)
screen:GetAttributeChangedSignal("SetSkyLevel"):Connect(function()
	local value = screen:GetAttribute("SetSkyLevel")
	if type(value) == "boolean" then
		assist.setSkyLevel(value)
	end
end)
screen:GetAttributeChangedSignal("SetAutoFlip"):Connect(function()
	local value = screen:GetAttribute("SetAutoFlip")
	if type(value) == "boolean" then
		assist.setAutoFlip(value)
	end
end)
screen:GetAttributeChangedSignal("SetSkyMin"):Connect(function()
	assist.setSkyMin(screen:GetAttribute("SetSkyMin"))
end)
screen:GetAttributeChangedSignal("RepairNow"):Connect(function()
	assistRuntime.repair(true)
end)

--------------------------------------------------------------------------------
-- Render step for the mouse
--------------------------------------------------------------------------------

local function reapplyMouse()
	if not alive or not isCurrent() then
		pcall(function()
			RunService:UnbindFromRenderStep(RENDER_NAME)
		end)
		return
	end
	if open then
		if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end
		if not UserInputService.MouseIconEnabled then
			UserInputService.MouseIconEnabled = true
		end
		if UserInputService.MouseDeltaSensitivity ~= 0 then
			UserInputService.MouseDeltaSensitivity = 0
		end
		return
	end
	if lockGraceUntil and os.clock() >= lockGraceUntil then
		lockGraceUntil = nil
		UserInputService.MouseDeltaSensitivity = baseSensitivity or 1
	end
end

pcall(function()
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Last.Value + 1000, reapplyMouse)
end)

--------------------------------------------------------------------------------
-- Motion step
--------------------------------------------------------------------------------

local lastSpeedText = nil
local lastStatText = { zero = "", top = "", hp = "" }

local function updateNumbers(dt)
	speedSpring.target = speedTarget
	if not panel.Visible then
		speedSpring.value = speedTarget
		speedSpring.velocity = 0
	end
	stepSpring(speedSpring, dt)
	local mphText = tostring(math.floor(math.max(speedSpring.value, 0) + 0.5))
	if mphText ~= lastSpeedText then
		lastSpeedText = mphText
		speedValue.Text = mphText
	end

	if not specsCard.Visible then
		for _, spring in pairs(statSprings) do
			spring.value = spring.target
			spring.velocity = 0
		end
	else
		stepSpring(statSprings.zero, dt)
		stepSpring(statSprings.top, dt)
		stepSpring(statSprings.hp, dt)
	end

	local zeroText = statActive.zero and fmtSeconds(math.max(statSprings.zero.value, 0)) or "—"
	local topText = statActive.top and (fmtInt(math.max(statSprings.top.value, 0)) .. " mph") or "—"
	local hpText = statActive.hp and (fmtInt(math.max(statSprings.hp.value, 0)) .. " hp") or "—"
	if zeroText ~= lastStatText.zero then
		lastStatText.zero = zeroText
		specRows[1].value.Text = zeroText
	end
	if topText ~= lastStatText.top then
		lastStatText.top = topText
		specRows[2].value.Text = topText
	end
	if hpText ~= lastStatText.hp then
		lastStatText.hp = hpText
		specRows[3].value.Text = hpText
	end
end

-- The window is driven entirely by springs: drag writes a target, the frame
-- trails behind the cursor, tilts with horizontal speed and settles with the
-- release momentum. Side cards are re-anchored to the display position.
local function updatePanelSprings(dt)
	if not panel.Visible then
		return false
	end
	panelMotion.x.target = panelMotion.targetX
	panelMotion.y.target = panelMotion.targetY
	if panelMotion.dragging then
		-- Let stale pointer speed decay so the tilt and squash settle even if
		-- the cursor pauses mid-drag.
		if os.clock() - panelMotion.lastTime > 0.045 then
			panelMotion.velocity = panelMotion.velocity * math.exp(-13 * dt)
		end
		panelMotion.tilt.target = clamp(panelMotion.velocity.X * 0.004, -4.5, 4.5)
		-- Ease the speed curve so even small nudges visibly wobble, while big
		-- flicks saturate instead of stretching the window apart.
		local axv = clamp(math.abs(panelMotion.velocity.X) / 1400, 0, 1)
		local ayv = clamp(math.abs(panelMotion.velocity.Y) / 1400, 0, 1)
		panelMotion.stretchX.target = axv ^ 0.6
		panelMotion.stretchY.target = ayv ^ 0.6
	else
		panelMotion.tilt.target = 0
		panelMotion.stretchX.target = 0
		panelMotion.stretchY.target = 0
	end

	local xRest = stepSpring(panelMotion.x, dt)
	local yRest = stepSpring(panelMotion.y, dt)
	local tiltRest = stepSpring(panelMotion.tilt, dt)
	local liftRest = stepSpring(panelMotion.lift, dt)
	local sxRest = stepSpring(panelMotion.stretchX, dt)
	local syRest = stepSpring(panelMotion.stretchY, dt)
	local introRest = stepSpring(panelMotion.intro, dt)
	local moving = not (xRest and yRest and tiltRest and liftRest and sxRest and syRest and introRest)

	if moving then
		local x = clamp(panelMotion.x.value, panelW / 2 + 4, math.max(panelW / 2 + 4, viewport.X - panelW / 2 - 4))
		local y = clamp(panelMotion.y.value, panelH / 2 + 4, math.max(panelH / 2 + 4, viewport.Y - panelH / 2 - 4))
		local intro = clamp(panelMotion.intro.value, 0, 1)
		local lift = clamp(panelMotion.lift.value, 0, 1)
		-- Squash & stretch: fast horizontal drags widen + flatten the window,
		-- fast vertical drags do the opposite, diagonals grow evenly.
		local ax = math.abs(panelMotion.stretchX.value)
		local ay = math.abs(panelMotion.stretchY.value)
		local widthFactor = clamp(1 + (ax - 0.5 * ay) * 0.02, 0.982, 1.024)
		local heightFactor = clamp(1 + (ay - 0.5 * ax) * 0.02, 0.982, 1.024)
		panel.Size = UDim2.fromOffset(panelW * widthFactor, panelH * heightFactor)
		panel.Position = UDim2.fromOffset(x, y + (1 - intro) * 16 + lift * 2)
		panel.Rotation = clamp(panelMotion.tilt.value, -5, 5)
		panelScale.Scale = (0.974 + 0.026 * intro) * (1 + 0.007 * lift)
		assist.syncRests()
	end
	return moving
end

local function updateSpecsAnimation(dt, restDirty)
	if not specsCard.Visible then
		return
	end
	local atRest = stepSpring(specsSpring, dt)
	if not atRest or restDirty then
		applySpecsMotion(false)
	elseif lastSpecsAlpha < 0 then
		applySpecsMotion(true)
	end
	if specsSpring.target == 0 and specsSpring.value <= 0.008 then
		specsSpring.value = 0
		specsSpring.velocity = 0
		applySpecsMotion(true)
		if not (open and specsVisible) then
			specsCard.Visible = false
			screen:SetAttribute("SpecsCardVisible", false)
		end
	end
end

local function updatePanelFade(dt)
	if panelClosing then
		local atRest = stepSpring(panelFade, dt)
		local alpha = clamp(panelFade.value, 0, 1)
		if not atRest then
			applyPanelAlpha(alpha, false)
		end
		if atRest or alpha <= 0.002 then
			panelFade.value = 0
			panelFade.velocity = 0
			applyPanelAlpha(0, true)
		end
		if not open and panelFade.value <= 0.01
			and (not specsCard.Visible or specsSpring.value <= 0.02)
			and assist.isSettled()
			and panelMotion.intro.value <= 0.05 then
			finishPanelClose()
		end
	elseif panel.Visible and (math.abs(panelFade.value - panelFade.target) > 0.0001 or math.abs(panelFade.velocity) > 0.0001) then
		stepSpring(panelFade, dt)
		applyPanelAlpha(clamp(panelFade.value, 0, 1), false)
	end
end

local function updateChipFade(dt)
	if chip.Visible and (math.abs(chipSpring.value - chipSpring.target) > 0.0001 or math.abs(chipSpring.velocity) > 0.0001) then
		stepSpring(chipSpring, dt)
		applyChipAlpha(clamp(chipSpring.value, 0, 1), false)
	end
end

local function stepMotion(dt)
	if not alive or not isCurrent() then
		pcall(function()
			RunService:UnbindFromRenderStep(MOTION_NAME)
		end)
		return
	end
	dt = math.min(dt, 1 / 30)
	local restDirty = updatePanelSprings(dt)
	updateSpecsAnimation(dt, restDirty)
	assist.update(dt, restDirty)
	updatePanelFade(dt)
	updateChipFade(dt)
	assistRuntime.updateAir(dt)
	assistRuntime.updateAirReadouts(os.clock())
	for _, slider in ipairs(sliderRefs) do
		slider.updateMotion(dt)
	end
	updateNumbers(dt)
end

pcall(function()
	RunService:BindToRenderStep(MOTION_NAME, Enum.RenderPriority.Last.Value, stepMotion)
end)

--------------------------------------------------------------------------------
-- Poll loop
--------------------------------------------------------------------------------

local function poll()
	local state = currentState()
	lastState = state
	local pt = state and state.pt or nil
	if pt then
		-- Switching cars: put the previous car back to its stock tune.
		if lastPt and lastPt ~= pt then
			local old = tunes[lastPt]
			if old and lastPt.P == old.tuned then
				lastPt.P = old.original
			end
		end
		lastPt = pt
		applyTune(pt)
	end
	updateStatus(state)
	paintSpecs()
	assistRuntime.updatePoll()
end

paintValues()
updateStatus(nil)
poll()

screen:SetAttribute("Accel", accel)
screen:SetAttribute("Top", top)
screen:SetAttribute("Open", false)
refreshSpecsVisibility()
assist.refresh()

task.spawn(function()
	while alive and isCurrent() do
		task.wait(0.15)
		if not alive then
			break
		end
		pcall(poll)
	end
end)

--------------------------------------------------------------------------------
-- Teardown
--------------------------------------------------------------------------------

local tuner = {}
tuner.state = {
	isOpen = function()
		return open
	end,
	accel = function()
		return accel
	end,
	top = function()
		return top
	end,
}
tuner.setOpen = setOpen
tuner.setAccel = setAccel
tuner.setTop = setTop
tuner.destroy = function()
	if not alive then
		return
	end
	alive = false
	pcall(function()
		RunService:UnbindFromRenderStep(RENDER_NAME)
		RunService:UnbindFromRenderStep(MOTION_NAME)
	end)
	pcall(restoreTunes)
	pcall(assistRuntime.clear)
	open = false
	restoreMouseBehavior()
	UserInputService.MouseDeltaSensitivity = baseSensitivity or 1
	if inputConn then
		pcall(function()
			inputConn:Disconnect()
		end)
	end
	if buttonReleaseConn then
		pcall(function()
			buttonReleaseConn:Disconnect()
		end)
	end
	if viewportConn then
		pcall(function()
			viewportConn:Disconnect()
		end)
	end
	pcall(function()
		screen:Destroy()
	end)
	if env.__CarTuner == tuner then
		env.__CarTuner = nil
	end
end

env.__CarTuner = tuner
