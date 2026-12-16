-- Fly + unlock mouse. Run it again to restart it cleanly.
-- End = fly on/off   Home = unlock mouse on/off   PageUp / PageDown = speed (hold to ramp)
-- You steer with your normal movement keys: look up and press W to go up.
-- The four keys are swallowed here, so the game never reacts to them.

local KEYS = {
	fly = Enum.KeyCode.End,
	mouse = Enum.KeyCode.Home,
	faster = Enum.KeyCode.PageUp,
	slower = Enum.KeyCode.PageDown,
}
local MIN_SPEED, MAX_SPEED, START_SPEED = 16, 500, 50 -- studs per second (16 = normal walking)

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local env = (getgenv and getgenv()) or _G
if env.FlyScriptStop then pcall(env.FlyScriptStop) end

local player = Players.LocalPlayer
local ID = "Fly_" .. HttpService:GenerateGUID(false)
local flying, unlocked, alive = false, false, true
local speed = START_SPEED
local rampDir, rampAt = 0, 0
local conns = {}
local refresh -- assigned after the panel is built
local shownBody = false -- whether the panel last saw a character to fly

local function on(signal, fn)
	local c = signal:Connect(fn)
	table.insert(conns, c)
	return c
end

---------------------------------------------------------------- fly
local body -- { hum, root, objects... } while attached to a character

local function detach()
	local b = body
	body = nil
	if not b then return end
	b.velocity:Destroy()
	b.align:Destroy()
	b.attachment:Destroy()
	if b.root.Parent then
		b.root.AssemblyLinearVelocity = Vector3.zero -- no fling when switching off at speed
		b.root.AssemblyAngularVelocity = Vector3.zero
	end
	if b.hum.Parent and b.hum.Health > 0 then
		b.hum.PlatformStand = false
		b.hum:ChangeState(Enum.HumanoidStateType.Freefall)
	end
end

local function attach()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = hum and hum.RootPart
	if not root or hum.Health <= 0 then return end

	local a = Instance.new("Attachment")
	a.Name = ID
	a.Parent = root

	local lv = Instance.new("LinearVelocity")
	lv.Attachment0 = a
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.ForceLimitsEnabled = false
	lv.VectorVelocity = Vector3.zero
	lv.Parent = root

	local ao = Instance.new("AlignOrientation")
	ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
	ao.Attachment0 = a
	ao.RigidityEnabled = true
	ao.CFrame = root.CFrame.Rotation
	ao.Parent = root

	body = { hum = hum, root = root, attachment = a, velocity = lv, align = ao }
end

local function setFly(state)
	flying = state
	if flying then attach() else detach() end
	refresh()
end

local function down(...)
	for _, key in { ... } do
		if UIS:IsKeyDown(key) then return 1 end
	end
	return 0
end

local function stepFly()
	if not flying then return end
	if body and (not body.root:IsDescendantOf(workspace) or body.hum.Health <= 0 or not body.velocity.Parent) then
		detach()
	end
	if not body then attach() end -- also picks the new character up after a respawn
	if shownBody ~= (body ~= nil) then refresh() end
	local cam = workspace.CurrentCamera
	if not body or not cam then return end

	local dir = Vector3.zero
	if not UIS:GetFocusedTextBox() then
		local K = Enum.KeyCode
		dir = cam.CFrame.LookVector * (down(K.W, K.Up) - down(K.S, K.Down))
			+ cam.CFrame.RightVector * (down(K.D) - down(K.A))
	end
	if dir.Magnitude > 0.01 then dir = dir.Unit end
	body.hum.PlatformStand = true
	body.velocity.VectorVelocity = dir * speed
	body.align.CFrame = cam.CFrame.Rotation
end

---------------------------------------------------------------- mouse
local wantedBehavior, wantedIcon = Enum.MouseBehavior.Default, true
local modal -- invisible button; Roblox frees the mouse while a Modal button is visible

local function setUnlocked(state)
	if state == unlocked then return end
	if state then
		wantedBehavior, wantedIcon = UIS.MouseBehavior, UIS.MouseIconEnabled
	end
	unlocked = state
	modal.Visible = state
	if not state then
		UIS.MouseBehavior = wantedBehavior
		UIS.MouseIconEnabled = wantedIcon
	end
	refresh()
end

local function stepMouse()
	if not unlocked then return end
	-- holding right mouse hands the camera back, so you can still look around
	if UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then return end
	if UIS.MouseBehavior == Enum.MouseBehavior.LockCenter then
		wantedBehavior = Enum.MouseBehavior.LockCenter
	end
	UIS.MouseBehavior = Enum.MouseBehavior.Default
	UIS.MouseIconEnabled = true
end

---------------------------------------------------------------- speed
local function setSpeed(v)
	speed = math.clamp(math.round(v), MIN_SPEED, MAX_SPEED)
	refresh()
end

local function bump(dir)
	local step = math.max(2, speed * 0.12)
	setSpeed(speed + step * dir)
end

---------------------------------------------------------------- panel
local BG, ROW = Color3.fromRGB(18, 18, 22), Color3.fromRGB(34, 34, 41)
local ON, TEXT, DIM = Color3.fromRGB(46, 160, 100), Color3.fromRGB(240, 240, 245), Color3.fromRGB(150, 150, 162)

local function make(class, props)
	local o = Instance.new(class)
	local parent = props.Parent
	props.Parent = nil
	for k, v in props do o[k] = v end
	o.Parent = parent
	return o
end
local function round(o, r)
	make("UICorner", { CornerRadius = UDim.new(0, r), Parent = o })
end

local gui = make("ScreenGui", {
	Name = ID,
	ResetOnSpawn = false,
	DisplayOrder = 999999,
	Parent = (gethui and gethui()) or player:WaitForChild("PlayerGui"),
})
local panel = make("Frame", {
	Size = UDim2.fromOffset(220, 156),
	Position = UDim2.new(0, 16, 0.5, -78),
	BackgroundColor3 = BG,
	BackgroundTransparency = 0.08,
	BorderSizePixel = 0,
	Active = true,
	Parent = gui,
})
round(panel, 10)
make("UIStroke", { Color = Color3.fromRGB(62, 62, 74), Parent = panel })

local function button(text, pos, size, parent)
	local b = make("TextButton", {
		Text = text, Position = pos, Size = size,
		BackgroundColor3 = ROW, BorderSizePixel = 0, AutoButtonColor = true, Selectable = false,
		TextColor3 = TEXT, TextSize = 14, Font = Enum.Font.GothamMedium,
		Parent = parent,
	})
	round(b, 7)
	return b
end
local function label(text, pos, size, color, align)
	return make("TextLabel", {
		Text = text, Position = pos, Size = size, BackgroundTransparency = 1,
		TextColor3 = color, TextSize = 13, Font = Enum.Font.GothamMedium,
		TextXAlignment = align, Parent = panel,
	})
end

label("Fly", UDim2.fromOffset(12, 6), UDim2.fromOffset(120, 22), TEXT, Enum.TextXAlignment.Left)
local close = button("X", UDim2.fromOffset(190, 6), UDim2.fromOffset(22, 22), panel)
local flyBtn = button("", UDim2.fromOffset(10, 34), UDim2.fromOffset(200, 30), panel)
local mouseBtn = button("", UDim2.fromOffset(10, 70), UDim2.fromOffset(200, 30), panel)
label("PgUp / PgDn", UDim2.fromOffset(12, 106), UDim2.fromOffset(100, 20), DIM, Enum.TextXAlignment.Left)
local speedText = label("", UDim2.fromOffset(108, 106), UDim2.fromOffset(100, 20), TEXT, Enum.TextXAlignment.Right)
local bar = make("TextButton", {
	Text = "", AutoButtonColor = false, Selectable = false, BorderSizePixel = 0,
	Position = UDim2.fromOffset(10, 132), Size = UDim2.fromOffset(200, 12),
	BackgroundColor3 = ROW, Parent = panel,
})
round(bar, 6)
local fill = make("Frame", { BackgroundColor3 = ON, BorderSizePixel = 0, Parent = bar })
round(fill, 6)
modal = make("TextButton", {
	Text = "", BackgroundTransparency = 1, Size = UDim2.fromOffset(1, 1), Selectable = false,
	Modal = true, Visible = false, Parent = gui,
})

function refresh()
	if not alive then return end
	shownBody = body ~= nil
	if flying and not body then
		-- dead, spectating, or a game with its own server-run characters (fly can't work there)
		flyBtn.Text = "Fly: no normal character   [End]"
	else
		flyBtn.Text = "Fly: " .. (flying and "ON" or "OFF") .. "   [End]"
	end
	flyBtn.BackgroundColor3 = flying and ON or ROW
	mouseBtn.Text = "Unlock mouse: " .. (unlocked and "ON" or "OFF") .. "   [Home]"
	mouseBtn.BackgroundColor3 = unlocked and ON or ROW
	speedText.Text = "Speed " .. speed
	fill.Size = UDim2.fromScale((speed - MIN_SPEED) / (MAX_SPEED - MIN_SPEED), 1)
end

---------------------------------------------------------------- input
local drag -- "bar", or { mouse start, panel start }
local function slide(x)
	local t = math.clamp((x - bar.AbsolutePosition.X) / bar.AbsoluteSize.X, 0, 1)
	setSpeed(MIN_SPEED + t * (MAX_SPEED - MIN_SPEED))
end
local function isPress(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

on(flyBtn.Activated, function() setFly(not flying) end)
on(mouseBtn.Activated, function() setUnlocked(not unlocked) end)
on(bar.InputBegan, function(input)
	if isPress(input) then drag = "bar" slide(input.Position.X) end
end)
on(panel.InputBegan, function(input)
	if isPress(input) and not drag then drag = { input.Position, panel.Position } end
end)
on(UIS.InputChanged, function(input)
	if not drag then return end
	if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
	if drag == "bar" then
		slide(input.Position.X)
	else
		local d, p = input.Position - drag[1], drag[2]
		panel.Position = UDim2.new(p.X.Scale, p.X.Offset + d.X, p.Y.Scale, p.Y.Offset + d.Y)
	end
end)
on(UIS.InputEnded, function(input)
	if isPress(input) then drag = nil end
end)

local function onKey(_, state, input)
	if UIS:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
	local began, key = state == Enum.UserInputState.Begin, input.KeyCode
	if key == KEYS.fly then
		if began then setFly(not flying) end
	elseif key == KEYS.mouse then
		if began then setUnlocked(not unlocked) end
	else
		local dir = key == KEYS.faster and 1 or -1
		if began then
			bump(dir)
			rampDir, rampAt = dir, os.clock() + 0.3
		elseif rampDir == dir then
			rampDir = 0
		end
	end
	return Enum.ContextActionResult.Sink -- the game never sees the key
end
local function bindKeys()
	CAS:BindActionAtPriority(ID, onKey, false, 100000, KEYS.fly, KEYS.mouse, KEYS.faster, KEYS.slower)
end

---------------------------------------------------------------- run
local function stop()
	if not alive then return end
	if flying then setFly(false) end
	setUnlocked(false)
	alive = false
	RunService:UnbindFromRenderStep(ID)
	CAS:UnbindAction(ID)
	for _, c in conns do c:Disconnect() end
	gui:Destroy()
	if env.FlyScriptStop == stop then env.FlyScriptStop = nil end
end
env.FlyScriptStop = stop
on(close.Activated, stop)

bindKeys()
refresh()
local nextCheck = 0
RunService:BindToRenderStep(ID, Enum.RenderPriority.Last.Value + 1, function()
	local now = os.clock()
	if rampDir ~= 0 and now >= rampAt then
		rampAt = now + 0.07
		bump(rampDir)
	end
	if now >= nextCheck then -- some games clear every key binding; put ours back
		nextCheck = now + 1
		if not CAS:GetAllBoundActionInfo()[ID] then bindKeys() end
	end
	stepMouse()
	stepFly()
end)
