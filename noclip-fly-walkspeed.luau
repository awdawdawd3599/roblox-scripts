--!strict
-- noclip-fly-walkspeed-ui.luau
-- Tailored for 3008 [2.75]: WindUI movement panel with noclip, camera fly, walk speed.
-- Client-side only. Run as an executor script with live-reload.

----- Services -----
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

----- Config -----
local UI_TOGGLE_KEY = Enum.KeyCode.End
local NOCLIP_HOTKEY = Enum.KeyCode.N
local FLY_HOTKEY = Enum.KeyCode.F

local MIN_WALK_SPEED = 8
local MAX_WALK_SPEED = 250
local DEFAULT_WALK_SPEED = 50

local MIN_FLY_SPEED = 10
local MAX_FLY_SPEED = 250
local DEFAULT_FLY_SPEED = 60

local NOCLIP_REFRESH = 0.08
local WALK_REFRESH = 0.2
local SAFE_LANDING_GRACE = 3

local WINDUI_URL = "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"

----- Reload-safe persistent state -----
local genv = getgenv()
local persistent = genv.__3008_movement_state
if type(persistent) ~= "table" then
	persistent = {}
	genv.__3008_movement_state = persistent
end

local cleanupHandlers = persistent.cleanupHandlers
if type(cleanupHandlers) ~= "table" then
	cleanupHandlers = {}
	persistent.cleanupHandlers = cleanupHandlers
end

for index = #cleanupHandlers, 1, -1 do
	local handler = cleanupHandlers[index]
	if type(handler) == "function" then
		pcall(handler)
	end
end
table.clear(cleanupHandlers)

local running = true
local connections: { any } = {}

local function registerCleanup(handler: () -> ())
	table.insert(cleanupHandlers, handler)
end

local function connect(signal: any, handler: (...any) -> ()): any
	local connection = signal:Connect(handler)
	table.insert(connections, connection)
	return connection
end

local function numberOrDefault(value: any, fallback: number): number
	local converted = tonumber(value)
	return converted or fallback
end

----- State -----
local localPlayer = Players.LocalPlayer

local character: Model? = nil
local humanoid: Humanoid? = nil
local rootPart: BasePart? = nil

local noclipEnabled = persistent.noclip == true
local flyEnabled = persistent.fly == true
local safeLanding = persistent.safeLanding ~= false
local walkSpeed = math.clamp(numberOrDefault(persistent.walkSpeed, DEFAULT_WALK_SPEED), MIN_WALK_SPEED, MAX_WALK_SPEED)
local flySpeed = math.clamp(numberOrDefault(persistent.flySpeed, DEFAULT_FLY_SPEED), MIN_FLY_SPEED, MAX_FLY_SPEED)

persistent.noclip = noclipEnabled
persistent.fly = flyEnabled
persistent.safeLanding = safeLanding
persistent.walkSpeed = walkSpeed
persistent.flySpeed = flySpeed

local originalCanCollide: { [BasePart]: boolean } = {}
local flyAttachment: Attachment? = nil
local linearVelocity: LinearVelocity? = nil
local angularVelocity: AngularVelocity? = nil
local heldKeys: { [Enum.KeyCode]: boolean } = {}

local inputFunctions: any = nil
local originalSpeeds: { [string]: number }? = nil
local fallEvent: RemoteEvent? = nil
local fallOriginalMeta: any = nil
local fallSuppressedUntil = 0

local uiContainer: ScreenGui? = nil
local noclipToggle: any = nil
local flyToggle: any = nil
local safeLandingToggle: any = nil
local walkSlider: any = nil
local flySlider: any = nil
local syncingUI = false

local syncUI: () -> () = function() end

----- 3008 speed ownership -----
local function resolveInputFunctions(): any
	local ok, playerScripts = pcall(function()
		return localPlayer:WaitForChild("PlayerScripts", 10)
	end)
	if not ok or not playerScripts then
		return nil
	end

	local source = playerScripts:FindFirstChild("source")
	if not source then
		return nil
	end

	local clientScripts = source:FindFirstChild("client")
	if not clientScripts then
		return nil
	end

	local module = clientScripts:FindFirstChild("InputFunctions")
	if not module or not module:IsA("ModuleScript") then
		return nil
	end

	local required, result = pcall(require, module :: ModuleScript)
	return required and result or nil
end

inputFunctions = resolveInputFunctions()
if inputFunctions and type(inputFunctions.Properties) == "table" then
	local properties = inputFunctions.Properties
	originalSpeeds = {
		RunningSpeed = properties.RunningSpeed,
		WalkingSpeed = properties.WalkingSpeed,
		CrouchingSpeed = properties.CrouchingSpeed,
	}
end

local function restoreOriginalSpeeds()
	if inputFunctions and type(inputFunctions.Properties) == "table" and originalSpeeds then
		local properties = inputFunctions.Properties
		for key, value in pairs(originalSpeeds) do
			properties[key] = value
		end
	end

	if humanoid and humanoid.Parent then
		humanoid.WalkSpeed = originalSpeeds and numberOrDefault(originalSpeeds.WalkingSpeed, 12) or 12
	end
end

local function applyWalkSpeed()
	local target = math.clamp(walkSpeed, MIN_WALK_SPEED, MAX_WALK_SPEED)

	if inputFunctions and type(inputFunctions.Properties) == "table" then
		local properties = inputFunctions.Properties
		properties.RunningSpeed = target
		properties.WalkingSpeed = target
		properties.CrouchingSpeed = target
	end

	if humanoid and humanoid.Parent then
		humanoid.WalkSpeed = target
	end
end

----- 3008 fall-damage suppression -----
local function shouldSuppressFallDamage(): boolean
	if not safeLanding then
		return false
	end
	if flyEnabled or noclipEnabled then
		return true
	end
	return os.clock() < fallSuppressedUntil
end

local function uninstallFallHook()
	if fallEvent and fallOriginalMeta then
		pcall(function()
			hookmetamethod(fallEvent :: RemoteEvent, "__namecall", fallOriginalMeta)
		end)
	end
	fallEvent = nil
	fallOriginalMeta = nil
end

local function installFallHook(event: RemoteEvent)
	uninstallFallHook()

	local original: any = nil
	original = hookmetamethod(event, "__namecall", function(self, ...)
		if getnamecallmethod() == "FireServer" and rawequal(self, event) then
			local arguments = table.pack(...)
			if arguments.n >= 1 and arguments[1] == "FallDamage" and shouldSuppressFallDamage() then
				persistent.fallDamageBlocked = numberOrDefault(persistent.fallDamageBlocked, 0) + 1
				return nil
			end
		end
		return original(self, ...)
	end)

	fallEvent = event
	fallOriginalMeta = original
end

local function bindFallHook(model: Model?)
	uninstallFallHook()
	if not model then
		return
	end

	local system = model:FindFirstChild("System")
	local event = system and system:FindFirstChild("Event")
	if event and event:IsA("RemoteEvent") then
		installFallHook(event)
	end
end

----- Feature core -----
local function destroyFlyConstraints()
	if linearVelocity then
		linearVelocity:Destroy()
		linearVelocity = nil
	end
	if angularVelocity then
		angularVelocity:Destroy()
		angularVelocity = nil
	end
	if flyAttachment then
		flyAttachment:Destroy()
		flyAttachment = nil
	end
end

local function stopFly()
	destroyFlyConstraints()
	if humanoid and humanoid.Parent then
		humanoid.PlatformStand = false
	end
end

local function applyNoclip()
	local model = character
	if not model or not model.Parent then
		return
	end

	for _, instance in model:GetDescendants() do
		if instance:IsA("BasePart") then
			local part = instance :: BasePart
			if originalCanCollide[part] == nil then
				originalCanCollide[part] = part.CanCollide
			end
			if part.CanCollide then
				part.CanCollide = false
			end
		end
	end
end

local function restoreNoclip()
	for part, original in pairs(originalCanCollide) do
		if part.Parent then
			pcall(function()
				part.CanCollide = original
			end)
		end
	end
	table.clear(originalCanCollide)
end

local function startFly(): boolean
	local root = rootPart
	local hum = humanoid
	if not root or not root.Parent or not hum then
		return false
	end

	if not flyAttachment then
		local attachment = Instance.new("Attachment")
		attachment.Name = "FlyAttachment"
		attachment.Parent = root
		flyAttachment = attachment
	end

	if not linearVelocity then
		local linear = Instance.new("LinearVelocity")
		linear.Name = "FlyLinearVelocity"
		linear.Attachment0 = flyAttachment
		linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		linear.RelativeTo = Enum.ActuatorRelativeTo.World
		linear.VectorVelocity = Vector3.zero
		linear.MaxForce = 1e6
		linear.Parent = root
		linearVelocity = linear
	end

	if not angularVelocity then
		local angular = Instance.new("AngularVelocity")
		angular.Name = "FlyAngularVelocity"
		angular.Attachment0 = flyAttachment
		angular.RelativeTo = Enum.ActuatorRelativeTo.World
		angular.AngularVelocity = Vector3.zero
		angular.MaxTorque = 1e6
		angular.Parent = root
		angularVelocity = angular
	end

	hum.PlatformStand = true
	return true
end

local function setNoclip(enabled: boolean)
	if noclipEnabled == enabled then
		return
	end

	noclipEnabled = enabled
	persistent.noclip = enabled

	if enabled then
		applyNoclip()
	else
		restoreNoclip()
		fallSuppressedUntil = os.clock() + SAFE_LANDING_GRACE
	end
	syncUI()
end

local function setFly(enabled: boolean)
	if flyEnabled == enabled then
		return
	end

	flyEnabled = enabled
	persistent.fly = enabled

	if enabled then
		startFly()
	else
		stopFly()
		fallSuppressedUntil = os.clock() + SAFE_LANDING_GRACE
	end
	syncUI()
end

local function setSafeLanding(enabled: boolean)
	safeLanding = enabled
	persistent.safeLanding = enabled
	syncUI()
end

local function setWalkSpeed(value: number)
	walkSpeed = math.clamp(value, MIN_WALK_SPEED, MAX_WALK_SPEED)
	persistent.walkSpeed = walkSpeed
	applyWalkSpeed()
	syncUI()
end

local function setFlySpeed(value: number)
	flySpeed = math.clamp(value, MIN_FLY_SPEED, MAX_FLY_SPEED)
	persistent.flySpeed = flySpeed
	syncUI()
end

local function bindCharacter(newCharacter: Model?)
	if character and character == newCharacter then
		return
	end

	stopFly()
	restoreNoclip()

	character = newCharacter
	humanoid = nil
	rootPart = nil
	table.clear(heldKeys)

	if newCharacter then
		humanoid = newCharacter:FindFirstChildOfClass("Humanoid")
		rootPart = newCharacter:FindFirstChild("HumanoidRootPart") :: BasePart?
	end

	bindFallHook(newCharacter)
	applyWalkSpeed()

	if noclipEnabled then
		applyNoclip()
	end
	if flyEnabled then
		startFly()
	end
end

----- UI -----
local function liftUI()
	local gui = uiContainer
	if not gui or not gui.Parent then
		return
	end
	gui.DisplayOrder = 999
	for _, child in gui:GetDescendants() do
		if child:IsA("ScreenGui") then
			child.DisplayOrder = 999
		end
	end
end

local httpGame = game :: any
local uiOk, WindUI = pcall(function()
	return loadstring(httpGame:HttpGet(WINDUI_URL))()
end)

if uiOk and type(WindUI) == "table" then
	local getHiddenGui = rawget(_G, "gethui") :: (() -> Instance?)?
	local parentGui: Instance = (getHiddenGui and getHiddenGui()) or game:GetService("CoreGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = "Movement3008UI"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 999
	gui.Parent = parentGui
	uiContainer = gui

	pcall(function()
		WindUI:SetParent(gui)
	end)

	local window = WindUI:CreateWindow({
		Title = "3008 Movement",
		Icon = "target",
		Author = "END menu | N noclip | F fly",
		Size = UDim2.fromOffset(340, 330),
		Theme = "Dark",
		Resizable = false,
		HideSearchBar = true,
		ToggleKey = UI_TOGGLE_KEY,
	})

	pcall(function()
		window:SetToggleKey(UI_TOGGLE_KEY)
	end)

	local tab = window:Tab({
		Title = "Movement",
		Icon = "crosshair",
	})

	noclipToggle = tab:Toggle({
		Title = "Noclip",
		Desc = "N key. Walk through walls and furniture.",
		Value = noclipEnabled,
		Callback = function(state: boolean)
			if syncingUI then
				return
			end
			setNoclip(state)
		end,
	})

	flyToggle = tab:Toggle({
		Title = "Fly",
		Desc = "F key. WASD move, Space up, Ctrl down.",
		Value = flyEnabled,
		Callback = function(state: boolean)
			if syncingUI then
				return
			end
			setFly(state)
		end,
	})

	safeLandingToggle = tab:Toggle({
		Title = "Safe landing",
		Desc = "Blocks 3008 FallDamage while flying and on landing.",
		Value = safeLanding,
		Callback = function(state: boolean)
			if syncingUI then
				return
			end
			setSafeLanding(state)
		end,
	})

	walkSlider = tab:Slider({
		Title = "Walk Speed",
		Desc = "Overrides InputFunctions run/walk/crouch speeds.",
		Value = { Min = MIN_WALK_SPEED, Max = MAX_WALK_SPEED, Default = walkSpeed },
		Step = 1,
		Callback = function(value: number)
			if syncingUI then
				return
			end
			setWalkSpeed(value)
		end,
	})

	flySlider = tab:Slider({
		Title = "Fly Speed",
		Desc = "Camera-relative movement speed.",
		Value = { Min = MIN_FLY_SPEED, Max = MAX_FLY_SPEED, Default = flySpeed },
		Step = 1,
		Callback = function(value: number)
			if syncingUI then
				return
			end
			setFlySpeed(value)
		end,
	})

	tab:Button({
		Title = "Reset speeds",
		Desc = "Walk 50 / Fly 60",
		Callback = function()
			setWalkSpeed(DEFAULT_WALK_SPEED)
			setFlySpeed(DEFAULT_FLY_SPEED)
		end,
	})

	tab:Button({
		Title = "Disable all",
		Desc = "Off, then restore 3008 default speeds",
		Callback = function()
			setNoclip(false)
			setFly(false)
			restoreOriginalSpeeds()
			walkSpeed = originalSpeeds and numberOrDefault(originalSpeeds.WalkingSpeed, DEFAULT_WALK_SPEED) or DEFAULT_WALK_SPEED
			persistent.walkSpeed = walkSpeed
			syncUI()
		end,
	})

	syncUI = function()
		syncingUI = true
		pcall(function()
			noclipToggle:Set(noclipEnabled)
		end)
		pcall(function()
			flyToggle:Set(flyEnabled)
		end)
		pcall(function()
			safeLandingToggle:Set(safeLanding)
		end)
		pcall(function()
			walkSlider:Set(walkSpeed)
		end)
		pcall(function()
			flySlider:Set(flySpeed)
		end)
		syncingUI = false
	end

	task.defer(liftUI)
	task.delay(1, liftUI)
else
	warn("[3008 Movement] WindUI failed to load: " .. tostring(WindUI))
end

----- Input -----
connect(UserInputService.InputBegan, function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	heldKeys[input.KeyCode] = true

	if input.KeyCode == NOCLIP_HOTKEY then
		setNoclip(not noclipEnabled)
	elseif input.KeyCode == FLY_HOTKEY then
		setFly(not flyEnabled)
	end
end)

connect(UserInputService.InputEnded, function(input: InputObject, _gameProcessed: boolean)
	heldKeys[input.KeyCode] = false
end)

connect(RunService.RenderStepped, function()
	if not flyEnabled or not linearVelocity or not angularVelocity or not rootPart then
		return
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	if humanoid and humanoid.Parent and not humanoid.PlatformStand then
		humanoid.PlatformStand = true
	end

	local direction = Vector3.zero
	if heldKeys[Enum.KeyCode.W] then
		direction += camera.CFrame.LookVector
	end
	if heldKeys[Enum.KeyCode.S] then
		direction -= camera.CFrame.LookVector
	end
	if heldKeys[Enum.KeyCode.D] then
		direction += camera.CFrame.RightVector
	end
	if heldKeys[Enum.KeyCode.A] then
		direction -= camera.CFrame.RightVector
	end
	if heldKeys[Enum.KeyCode.Space] then
		direction += Vector3.yAxis
	end
	if heldKeys[Enum.KeyCode.LeftControl] or heldKeys[Enum.KeyCode.RightControl] then
		direction -= Vector3.yAxis
	end

	linearVelocity.VectorVelocity = if direction.Magnitude > 0 then direction.Unit * flySpeed else Vector3.zero

	local currentForward = rootPart.CFrame.LookVector
	local targetForward = camera.CFrame.LookVector
	local currentYaw = math.atan2(currentForward.X, -currentForward.Z)
	local targetYaw = math.atan2(targetForward.X, -targetForward.Z)
	local yawDelta = (targetYaw - currentYaw + math.pi) % (math.pi * 2) - math.pi
	angularVelocity.AngularVelocity = Vector3.new(0, yawDelta * 8, 0)
end)

----- Character lifecycle -----
connect(localPlayer.CharacterAdded, function(newCharacter: Model)
	task.defer(bindCharacter, newCharacter)
end)
bindCharacter(localPlayer.Character)

task.spawn(function()
	while running do
		if noclipEnabled then
			applyNoclip()
		end
		task.wait(NOCLIP_REFRESH)
	end
end)

task.spawn(function()
	while running do
		applyWalkSpeed()
		task.wait(WALK_REFRESH)
	end
end)

----- Cleanup -----
local function cleanup()
	running = false

	restoreNoclip()
	stopFly()
	uninstallFallHook()
	restoreOriginalSpeeds()

	for _, connection in connections do
		pcall(function()
			connection:Disconnect()
		end)
	end
	table.clear(connections)

	if uiContainer then
		pcall(function()
			uiContainer:Destroy()
		end)
	end

	print("[3008 Movement] unloaded")
end

registerCleanup(cleanup)
print("[3008 Movement] loaded - END menu, N noclip, F fly, WASD + Space/Ctrl while flying.")
